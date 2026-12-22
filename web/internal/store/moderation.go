package store

import (
	"context"
	"database/sql"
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

// Moderated is a pack that was reported or taken down or, when PackID is "",
// a singer whose packs are all kept out of Discover.
type Moderated struct {
	UserID, PackID string
	Pack           contract.DiscoverPack // as Discover shows it, with only the owner's name for a singer
	Shared, Hidden bool
	Reports        []ReportCount
}

// Moderation lists what a moderator can act on, latest report first. It reads
// across singers, so only the moderation page may call it.
func (s *Store) Moderation(ctx context.Context) ([]Moderated, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	rows, err := tx.QueryContext(ctx, `SELECT k.user_id, k.pack_id, u.display_name, p.body,
			EXISTS (SELECT 1 FROM hidden h WHERE h.user_id = k.user_id AND h.pack_id = k.pack_id)
		FROM (SELECT user_id, pack_id, max(last_at) AS at FROM reports GROUP BY user_id, pack_id
			UNION ALL SELECT user_id, pack_id, 0 FROM hidden h WHERE NOT EXISTS
				(SELECT 1 FROM reports r WHERE r.user_id = h.user_id AND r.pack_id = h.pack_id)) k
		JOIN users u ON u.id = k.user_id
		LEFT JOIN records p ON p.user_id = k.user_id AND p.type = 'pack' AND p.id = k.pack_id AND p.deleted_at IS NULL
		ORDER BY k.at DESC, k.user_id, k.pack_id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Moderated
	for rows.Next() {
		var m Moderated
		var name sql.NullString
		var body []byte
		if err := rows.Scan(&m.UserID, &m.PackID, &name, &body, &m.Hidden); err != nil {
			return nil, err
		}
		if body != nil {
			var p contract.Pack
			if err := json.Unmarshal(body, &p); err != nil {
				return nil, err
			}
			m.Pack.Name, m.Shared = p.Name, p.Shared
		}
		if name.String != "" {
			m.Pack.OwnerName = &name.String
		}
		out = append(out, m)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	for i := range out {
		m := &out[i]
		if m.PackID == "" {
			continue
		}
		if err := fillPack(ctx, tx, m.UserID, m.PackID, &m.Pack); err != nil {
			return nil, err
		}
		if m.Reports, err = reportCounts(ctx, tx, m.UserID, m.PackID); err != nil {
			return nil, err
		}
	}
	return out, nil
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

// AllowInDiscover settles a pack's reports and undoes HideFromDiscover.
func (s *Store) AllowInDiscover(ctx context.Context, user, pack string) error {
	_, err := s.db.ExecContext(ctx, `DELETE FROM hidden WHERE user_id = ? AND pack_id = ?`, user, pack)
	_, err2 := s.db.ExecContext(ctx, `DELETE FROM reports WHERE user_id = ? AND pack_id = ?`, user, pack)
	return errors.Join(err, err2)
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
