package store

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"database/sql"
	"errors"
	"fmt"
	"math/big"
	"net/mail"
	"net/netip"
	"strings"
	"time"

	"github.com/google/uuid"
)

// Signing in by email. The phone asks for an email and gets a secret back;
// the inbox gets a six-digit code. Both are needed to sign in, so a code or a
// link is no use on any phone but the one that asked.

const (
	// EmailCodeLife is how long a code works.
	EmailCodeLife = 10 * time.Minute
	// EmailsPerDay is the most sign-in emails sent in 24 hours, to everyone
	// together. Resend's free plan stops at 100 for the whole gnarhard
	// account, and the owner's alerts must still go out.
	EmailsPerDay = 80

	emailTries      = 5
	addressPerHour  = 5
	addressPerDay   = 10
	internetPerHour = 20
	internetPerDay  = 40
	emailKept       = 24 * time.Hour // the limits count back this far
)

var (
	ErrTooMany     = errors.New("too many sign-in emails for now")
	ErrMailFull    = errors.New("no more sign-in emails today")
	ErrBadCode     = errors.New("that is not the code")
	ErrCodeExpired = errors.New("the code is old, used, or was tried too often")
)

// NormalizeEmail tidies an address someone typed and says whether it could be one.
func NormalizeEmail(s string) (string, bool) {
	s = strings.ToLower(strings.TrimSpace(s))
	a, err := mail.ParseAddress(s)
	if err != nil || a.Address != s || len(s) > 254 || strings.ContainsAny(s, " \t\r\n\"<>") {
		return "", false
	}
	_, domain, _ := strings.Cut(s, "@")
	if !strings.Contains(domain, ".") {
		return "", false
	}
	return s, true
}

// network is what the per-internet-address limits count by: the address, or
// for IPv6 its first half, since one home has the whole other half to itself.
func network(ip string) string {
	a, err := netip.ParseAddr(ip)
	if err != nil {
		return ip
	}
	a = a.Unmap()
	if a.Is4() {
		return a.String()
	}
	p, _ := a.WithZone("").Prefix(64)
	return p.String()
}

// NewEmailRequest makes a code for an address (from NormalizeEmail) and the
// secret that must come back with it. A fixed code is used as it is and
// counts as no mail, since none is sent.
func (s *Store) NewEmailRequest(ctx context.Context, email, ip, fixed string) (request, code string, err error) {
	if code = fixed; code == "" {
		n, err := rand.Int(rand.Reader, big.NewInt(1_000_000))
		if err != nil {
			return "", "", err
		}
		code = fmt.Sprintf("%06d", n)
	}
	now := s.Now()
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return "", "", err
	}
	defer tx.Rollback()
	if err := dropOldEmailRequests(ctx, tx, now); err != nil {
		return "", "", err
	}
	from := network(ip)
	for _, l := range []struct {
		where string
		arg   any
		in    time.Duration
		most  int
		err   error
	}{
		{"email = ?", email, time.Hour, addressPerHour, ErrTooMany},
		{"email = ?", email, emailKept, addressPerDay, ErrTooMany},
		{"ip = ?", from, time.Hour, internetPerHour, ErrTooMany},
		{"ip = ?", from, emailKept, internetPerDay, ErrTooMany},
		{"mailed = ?", 1, emailKept, EmailsPerDay, ErrMailFull},
	} {
		if fixed != "" && l.err == ErrMailFull {
			continue
		}
		var n int
		if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM email_requests WHERE `+l.where+` AND created_at > ?`, l.arg, now.Add(-l.in).Unix()).Scan(&n); err != nil {
			return "", "", err
		}
		if n >= l.most {
			return "", "", l.err
		}
	}
	request = rand.Text()
	// The code is hashed with the secret, which isn't kept, so a copy of the
	// database gives nobody a code.
	if _, err := tx.ExecContext(ctx, `INSERT INTO email_requests (hash, code, email, ip, mailed, created_at) VALUES (?, ?, ?, ?, ?, ?)`,
		hash(request), hash(request+code), email, from, fixed == "", now.Unix()); err != nil {
		return "", "", err
	}
	return request, code, tx.Commit()
}

// DropEmailRequest forgets a request whose email didn't go.
func (s *Store) DropEmailRequest(ctx context.Context, request string) error {
	_, err := s.db.ExecContext(ctx, `DELETE FROM email_requests WHERE hash = ?`, hash(request))
	return err
}

// TakeEmailCode uses up a code and says whose it is, making the singer the
// first time. ErrBadCode means they can try again; ErrCodeExpired means they
// need a new email.
func (s *Store) TakeEmailCode(ctx context.Context, request, code string) (string, error) {
	now := s.Now()
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return "", err
	}
	defer tx.Rollback()
	var want []byte
	var email string
	var tries int
	err = tx.QueryRowContext(ctx, `SELECT code, email, tries FROM email_requests WHERE hash = ? AND used_at IS NULL AND created_at > ?`,
		hash(request), now.Add(-EmailCodeLife).Unix()).Scan(&want, &email, &tries)
	if errors.Is(err, sql.ErrNoRows) || err == nil && tries >= emailTries {
		return "", ErrCodeExpired
	}
	if err != nil {
		return "", err
	}
	if subtle.ConstantTimeCompare(want, hash(request+code)) != 1 {
		if _, err := tx.ExecContext(ctx, `UPDATE email_requests SET tries = tries + 1 WHERE hash = ?`, hash(request)); err != nil {
			return "", err
		}
		if err := tx.Commit(); err != nil {
			return "", err
		}
		if tries+1 >= emailTries {
			return "", ErrCodeExpired
		}
		return "", ErrBadCode
	}
	if _, err := tx.ExecContext(ctx, `UPDATE email_requests SET used_at = ? WHERE hash = ?`, now.Unix(), hash(request)); err != nil {
		return "", err
	}
	if _, err := tx.ExecContext(ctx, `INSERT INTO users (id, sign_in_email, created_at) VALUES (?, ?, ?) ON CONFLICT (sign_in_email) DO NOTHING`,
		uuid.NewString(), email, now.Unix()); err != nil {
		return "", err
	}
	var user string
	if err := tx.QueryRowContext(ctx, `SELECT id FROM users WHERE sign_in_email = ?`, email).Scan(&user); err != nil {
		return "", err
	}
	return user, tx.Commit()
}

// SignInEmail is the address the singer signs in with, or "" for an Apple account.
func (s *Store) SignInEmail(ctx context.Context, user string) (string, error) {
	var e sql.NullString
	err := s.db.QueryRowContext(ctx, `SELECT sign_in_email FROM users WHERE id = ?`, user).Scan(&e)
	if errors.Is(err, sql.ErrNoRows) {
		return "", ErrNotFound
	}
	return e.String, err
}

func dropOldEmailRequests(ctx context.Context, tx *sql.Tx, now time.Time) error {
	_, err := tx.ExecContext(ctx, `DELETE FROM email_requests WHERE created_at <= ?`, now.Add(-emailKept).Unix())
	return err
}

// forgetEmailRequests takes a singer's address off the emails they asked for,
// and ends any code still waiting. The rows stay to be counted by the limits.
func forgetEmailRequests(ctx context.Context, tx *sql.Tx, user string, now time.Time) error {
	_, err := tx.ExecContext(ctx, `UPDATE email_requests SET email = '', used_at = coalesce(used_at, ?)
		WHERE email = (SELECT sign_in_email FROM users WHERE id = ?)`, now.Unix(), user)
	return err
}
