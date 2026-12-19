package store

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"
)

const (
	AccessLife  = time.Hour
	RefreshLife = 90 * 24 * time.Hour
	// refreshGrace is how long a used refresh token still works, so a client
	// that lost the answer can ask again. Later use means someone copied the
	// token, and ends the sign-in.
	refreshGrace = time.Minute

	accessPrefix  = "sna_"
	refreshPrefix = "snr_"

	// AppClient is the client ID of sign-ins from the Ziren app itself.
	AppClient = ""

	connectLife = 10 * time.Minute
)

var (
	ErrBadToken = errors.New("the token is not valid, has expired or was revoked")
	// ErrReused is the ErrBadToken for a refresh token that was used twice.
	ErrReused = fmt.Errorf("%w: a refresh token was used twice", ErrBadToken)
)

func hash(s string) []byte {
	sum := sha256.Sum256([]byte(s))
	return sum[:]
}

// Pair is what a client gets for signing in or refreshing.
type Pair struct{ Access, Refresh string }

// Issue starts a sign-in for a singer and client.
func (s *Store) Issue(ctx context.Context, user, client string) (Pair, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Pair{}, err
	}
	defer tx.Rollback()
	p, err := s.insertPair(ctx, tx, user, rand.Text(), client, 0)
	if err != nil {
		return Pair{}, err
	}
	return p, tx.Commit()
}

func (s *Store) insertPair(ctx context.Context, tx *sql.Tx, user, grant, client string, generation int) (Pair, error) {
	now := s.Now()
	if _, err := tx.ExecContext(ctx, `DELETE FROM tokens WHERE expires_at <= ?`, now.Unix()); err != nil {
		return Pair{}, err
	}
	p := Pair{accessPrefix + rand.Text() + rand.Text(), refreshPrefix + rand.Text() + rand.Text()}
	const insert = `INSERT INTO tokens (hash, kind, user_id, grant_id, client_id, expires_at, generation) VALUES (?, ?, ?, ?, ?, ?, ?)`
	if _, err := tx.ExecContext(ctx, insert, hash(p.Access), "access", user, grant, client, now.Add(AccessLife).Unix(), generation); err != nil {
		return Pair{}, err
	}
	_, err := tx.ExecContext(ctx, insert, hash(p.Refresh), "refresh", user, grant, client, now.Add(RefreshLife).Unix(), generation)
	return p, err
}

// Refresh trades a refresh token for a new pair. Two pairs can come from one
// token within refreshGrace; after that, a reuse ends the whole sign-in.
func (s *Store) Refresh(ctx context.Context, token, client string) (Pair, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Pair{}, err
	}
	defer tx.Rollback()
	var user, grant, owner string
	var expires int64
	var used sql.NullInt64
	var generation int
	err = tx.QueryRowContext(ctx, `SELECT user_id, grant_id, client_id, expires_at, used_at, generation FROM tokens WHERE hash = ? AND kind = 'refresh'`, hash(token)).
		Scan(&user, &grant, &owner, &expires, &used, &generation)
	if errors.Is(err, sql.ErrNoRows) {
		return Pair{}, ErrBadToken
	}
	if err != nil {
		return Pair{}, err
	}
	now := s.Now()
	if owner != client || now.Unix() >= expires {
		return Pair{}, ErrBadToken
	}
	if used.Valid && now.Sub(time.Unix(used.Int64, 0)) > refreshGrace {
		if _, err := tx.ExecContext(ctx, `DELETE FROM tokens WHERE grant_id = ?`, grant); err != nil {
			return Pair{}, err
		}
		return Pair{}, errors.Join(ErrReused, tx.Commit())
	}
	const use = `UPDATE tokens SET used_at = ? WHERE grant_id = ? AND kind = 'refresh' AND generation <= ? AND used_at IS NULL`
	if _, err := tx.ExecContext(ctx, use, now.Unix(), grant, generation); err != nil {
		return Pair{}, err
	}
	p, err := s.insertPair(ctx, tx, user, grant, client, generation+1)
	if err != nil {
		return Pair{}, err
	}
	return p, tx.Commit()
}

// Access checks an access token and says whose it is.
func (s *Store) Access(ctx context.Context, token string) (user, client string, until time.Time, err error) {
	var expires int64
	err = s.db.QueryRowContext(ctx, `SELECT user_id, client_id, expires_at FROM tokens WHERE hash = ? AND kind = 'access' AND expires_at > ?`, hash(token), s.Now().Unix()).
		Scan(&user, &client, &expires)
	if errors.Is(err, sql.ErrNoRows) {
		return "", "", time.Time{}, ErrBadToken
	}
	return user, client, time.Unix(expires, 0), err
}

// Revoke ends the sign-in a token belongs to.
func (s *Store) Revoke(ctx context.Context, token string) error {
	_, err := s.db.ExecContext(ctx, `DELETE FROM tokens WHERE grant_id = (SELECT grant_id FROM tokens WHERE hash = ?)`, hash(token))
	return err
}

// RevokeClients ends every Claude sign-in a singer has (not the app's).
func (s *Store) RevokeClients(ctx context.Context, user string) error {
	_, err := s.db.ExecContext(ctx, `DELETE FROM tokens WHERE user_id = ? AND client_id <> ''`, user)
	return err
}

// codeAlphabet leaves out letters and digits that look alike.
const codeAlphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

// NormalizeCode uppercases a typed code and drops spaces and dashes.
func NormalizeCode(code string) string {
	return strings.Map(func(r rune) rune {
		if r == ' ' || r == '-' {
			return -1
		}
		if r >= 'a' && r <= 'z' {
			return r - 'a' + 'A'
		}
		return r
	}, code)
}

// NewConnectCode makes a one-use code that ties a Claude sign-in to the
// singer, valid for 10 minutes. It replaces the singer's earlier codes.
func (s *Store) NewConnectCode(ctx context.Context, user string) (string, time.Time, error) {
	b := make([]byte, 6)
	rand.Read(b)
	for i := range b {
		b[i] = codeAlphabet[int(b[i])%len(codeAlphabet)]
	}
	code := string(b)
	expires := s.Now().Add(connectLife)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return "", time.Time{}, err
	}
	defer tx.Rollback()
	if _, err := tx.ExecContext(ctx, `DELETE FROM connect_codes WHERE user_id = ? OR expires_at <= ?`, user, s.Now().Unix()); err != nil {
		return "", time.Time{}, err
	}
	if _, err := tx.ExecContext(ctx, `INSERT INTO connect_codes VALUES (?, ?, ?)`, hash(code), user, expires.Unix()); err != nil {
		return "", time.Time{}, err
	}
	return code, expires, tx.Commit()
}

// TakeConnectCode uses up a code and says whose it was.
func (s *Store) TakeConnectCode(ctx context.Context, code string) (string, error) {
	var user string
	err := s.db.QueryRowContext(ctx, `DELETE FROM connect_codes WHERE hash = ? AND expires_at > ? RETURNING user_id`, hash(NormalizeCode(code)), s.Now().Unix()).Scan(&user)
	if errors.Is(err, sql.ErrNoRows) {
		return "", ErrBadToken
	}
	return user, err
}

// AddBlob records that a singer uploaded (or is uploading) an audio file.
func (s *Store) AddBlob(ctx context.Context, user, sha, contentType string, size int64) error {
	_, err := s.db.ExecContext(ctx, `INSERT OR IGNORE INTO blobs VALUES (?, ?, ?, ?, ?)`, user, sha, size, contentType, s.Now().Unix())
	return err
}

// BlobType is the content type the singer's file was uploaded with, and
// whether they have it at all.
func (s *Store) BlobType(ctx context.Context, user, sha string) (string, bool, error) {
	var ct string
	err := s.db.QueryRowContext(ctx, `SELECT content_type FROM blobs WHERE user_id = ? AND sha256 = ?`, user, sha).Scan(&ct)
	if errors.Is(err, sql.ErrNoRows) {
		return "", false, nil
	}
	return ct, err == nil, err
}

// HasBlob reports whether the singer has this audio file.
func (s *Store) HasBlob(ctx context.Context, user, sha string) (bool, error) {
	var n int
	err := s.db.QueryRowContext(ctx, `SELECT count(*) FROM blobs WHERE user_id = ? AND sha256 = ?`, user, sha).Scan(&n)
	return n == 1, err
}
