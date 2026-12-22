package store

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"errors"
	"strings"
	"time"
	"unicode"

	"github.com/gnarhard/ziren/web/internal/contract"
)

// ReportReasons are what a report may say, as the contract names them.
// "blocked" is sent by the app when someone blocks the pack's singer.
var ReportReasons = []string{"offensive", "harmful", "spam", "copied", "blocked"}

// Report counts a report against a listed pack. It keeps no trace of who sent
// it, so the table can't grow past one row per pack and reason. ErrNotFound
// means Discover doesn't list the pack.
func (s *Store) Report(ctx context.Context, listing, reason string) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	shared, err := sharedPacks(ctx, tx)
	if err != nil {
		return err
	}
	for _, p := range shared {
		if s.listingID(p.user, p.pack.ID) != listing {
			continue
		}
		now := s.Now().Unix()
		if _, err := tx.ExecContext(ctx, `INSERT INTO reports (user_id, pack_id, reason, count, last_at) VALUES (?, ?, ?, 1, ?)
			ON CONFLICT (user_id, pack_id, reason) DO UPDATE SET count = count + 1, last_at = excluded.last_at`,
			p.user, p.pack.ID, reason, now); err != nil {
			return err
		}
		return tx.Commit()
	}
	return ErrNotFound
}

// ReportCount is how many reports gave one reason.
type ReportCount struct {
	Reason string
	Count  int
	Last   time.Time
}

// Moderated is a reported pack as the moderator sees it.
type Moderated struct {
	UserID, PackID string
	Pack           contract.DiscoverPack // no name once the pack is deleted
	Shared         bool
	Hidden         bool // this pack was taken down
	SingerHidden   bool // everything by its singer was
	Reports        []ReportCount
}

// Moderated reads one pack for the moderator, shared or not. ErrNotFound
// means its singer deleted their account.
func (s *Store) Moderated(ctx context.Context, user, pack string) (Moderated, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Moderated{}, err
	}
	defer tx.Rollback()
	return moderated(ctx, tx, user, pack)
}

func moderated(ctx context.Context, tx *sql.Tx, user, pack string) (Moderated, error) {
	m := Moderated{UserID: user, PackID: pack}
	var name sql.NullString
	var body []byte
	err := tx.QueryRowContext(ctx, `SELECT u.display_name, p.body,
			EXISTS (SELECT 1 FROM hidden h WHERE h.user_id = u.id AND h.pack_id = ?2),
			EXISTS (SELECT 1 FROM hidden h WHERE h.user_id = u.id AND h.pack_id = '')
		FROM users u LEFT JOIN records p ON p.user_id = u.id AND p.type = 'pack' AND p.id = ?2 AND p.deleted_at IS NULL
		WHERE u.id = ?1`, user, pack).Scan(&name, &body, &m.Hidden, &m.SingerHidden)
	if errors.Is(err, sql.ErrNoRows) {
		return m, ErrNotFound
	}
	if err != nil {
		return m, err
	}
	if name.String != "" {
		m.Pack.OwnerName = &name.String
	}
	if body != nil {
		var p contract.Pack
		if err := json.Unmarshal(body, &p); err != nil {
			return m, err
		}
		m.Pack.Name, m.Shared = p.Name, p.Shared
		if err := fillPack(ctx, tx, user, pack, &m.Pack); err != nil {
			return m, err
		}
	}
	m.Reports, err = reportCounts(ctx, tx, user, pack)
	return m, err
}

const (
	alertAgain = 24 * time.Hour // how long a pack stays quiet after an alert
	alertBatch = 20
)

// DueAlerts lists reported packs the moderator hasn't been told about, oldest
// first and at most 20. A pack told about comes back only for new reports,
// and not within a day. Call Alerted once the alert is sent.
func (s *Store) DueAlerts(ctx context.Context) ([]Moderated, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	rows, err := tx.QueryContext(ctx, `SELECT r.user_id, r.pack_id FROM reports r
		LEFT JOIN alerts a ON a.user_id = r.user_id AND a.pack_id = r.pack_id
		GROUP BY r.user_id, r.pack_id
		HAVING max(r.last_at) >= coalesce(max(a.sent_at), 0) AND coalesce(max(a.sent_at), 0) <= ?
		ORDER BY min(r.last_at), r.user_id, r.pack_id LIMIT ?`, s.Now().Add(-alertAgain).Unix(), alertBatch)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var due [][2]string
	for rows.Next() {
		var k [2]string
		if err := rows.Scan(&k[0], &k[1]); err != nil {
			return nil, err
		}
		due = append(due, k)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	var out []Moderated
	for _, k := range due {
		m, err := moderated(ctx, tx, k[0], k[1])
		if err != nil {
			return nil, err
		}
		out = append(out, m)
	}
	return out, nil
}

// Alerted remembers that the moderator was told about these packs, as they
// were at the given time.
func (s *Store) Alerted(ctx context.Context, packs []Moderated, at time.Time) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for _, m := range packs {
		// The singer may have deleted their account meanwhile.
		if _, err := tx.ExecContext(ctx, `INSERT INTO alerts (user_id, pack_id, sent_at) SELECT id, ?2, ?3 FROM users WHERE id = ?1
			ON CONFLICT (user_id, pack_id) DO UPDATE SET sent_at = excluded.sent_at`, m.UserID, m.PackID, at.Unix()); err != nil {
			return err
		}
	}
	return tx.Commit()
}

// ModerationToken lets whoever holds it act on one pack: it is the secret in
// the link the moderator is sent. Never log it.
func (s *Store) ModerationToken(user, pack string) string {
	return base64.RawURLEncoding.EncodeToString(append(s.moderationMAC(user, pack), user+"\x00"+pack...))
}

// OpenModerationToken returns what a token is for, if this server made it.
func (s *Store) OpenModerationToken(token string) (user, pack string, ok bool) {
	raw, err := base64.RawURLEncoding.DecodeString(token)
	if err != nil || len(raw) < sha256.Size {
		return "", "", false
	}
	user, pack, ok = strings.Cut(string(raw[sha256.Size:]), "\x00")
	return user, pack, ok && hmac.Equal(raw[:sha256.Size], s.moderationMAC(user, pack))
}

func (s *Store) moderationMAC(user, pack string) []byte {
	mac := hmac.New(sha256.New, s.key)
	mac.Write([]byte("moderation\x00" + user + "\x00" + pack))
	return mac.Sum(nil)
}

func reportCounts(ctx context.Context, tx *sql.Tx, user, pack string) ([]ReportCount, error) {
	rows, err := tx.QueryContext(ctx, `SELECT reason, count, last_at FROM reports WHERE user_id = ? AND pack_id = ? ORDER BY count DESC, reason`, user, pack)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []ReportCount
	for rows.Next() {
		var c ReportCount
		var at int64
		if err := rows.Scan(&c.Reason, &c.Count, &at); err != nil {
			return nil, err
		}
		c.Last = time.Unix(at, 0).UTC()
		out = append(out, c)
	}
	return out, rows.Err()
}

// HideFromDiscover takes a pack out of Discover and settles its reports. With
// pack "" it does so for everything the singer shares, now and later. The
// singer's own library is untouched.
func (s *Store) HideFromDiscover(ctx context.Context, user, pack string) error {
	if ok, err := s.UserExists(ctx, user); err != nil {
		return err
	} else if !ok {
		return ErrNotFound
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	_, err = tx.ExecContext(ctx, `INSERT OR IGNORE INTO hidden (user_id, pack_id) VALUES (?, ?)`, user, pack)
	_, err2 := tx.ExecContext(ctx, `DELETE FROM reports WHERE user_id = ?1 AND (?2 = '' OR pack_id = ?2)`, user, pack)
	if err := errors.Join(err, err2); err != nil {
		return err
	}
	return tx.Commit()
}

// AllowInDiscover settles a pack's reports and undoes HideFromDiscover, for
// the pack and for its singer.
func (s *Store) AllowInDiscover(ctx context.Context, user, pack string) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	_, err = tx.ExecContext(ctx, `DELETE FROM hidden WHERE user_id = ? AND pack_id IN ('', ?)`, user, pack)
	_, err2 := tx.ExecContext(ctx, `DELETE FROM reports WHERE user_id = ? AND pack_id = ?`, user, pack)
	if err := errors.Join(err, err2); err != nil {
		return err
	}
	return tx.Commit()
}

// unfit are words that keep a pack out of Discover: slurs and the crudest
// sexual words. It is a first pass; reports catch the rest. Only whole words
// count, so ordinary words that contain one are fine.
var unfit = map[string]bool{
	"nigger": true, "nigga": true, "faggot": true, "fag": true, "tranny": true, "kike": true, "chink": true,
	"spic": true, "wetback": true, "gook": true, "retard": true, "paki": true, "raghead": true,
	"cunt": true, "fuck": true, "fucker": true, "fucking": true, "motherfucker": true, "cocksucker": true,
	"blowjob": true, "porn": true, "porno": true, "rape": true, "rapist": true, "pedo": true, "whore": true, "slut": true,
}

// fit reports whether everything a pack says in public passes the word filter.
func fit(p contract.DiscoverPack) bool {
	said := []string{p.Name}
	if p.OwnerName != nil {
		said = append(said, *p.OwnerName)
	}
	for _, r := range p.Routines {
		said = append(said, r.Name)
		if r.Description != nil {
			said = append(said, *r.Description)
		}
	}
	for _, e := range p.Exercises {
		said = append(said, e.Name, e.Cue.Text)
		if e.Instructions != nil {
			said = append(said, e.Instructions.Text)
		}
	}
	for _, t := range said {
		for _, w := range strings.FieldsFunc(strings.ToLower(t), func(r rune) bool { return !unicode.IsLetter(r) }) {
			if unfit[w] || unfit[strings.TrimSuffix(w, "s")] {
				return false
			}
		}
	}
	return true
}
