package store

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"strings"

	"github.com/gnarhard/ziren/web/internal/contract"
)

// DiscoverLimit is the most packs Discover lists.
const DiscoverLimit = 100

// Discover lists the packs singers share, newest first, with the routines in
// them and the exercises those play. It takes no user: everyone gets the same
// list. What it returns is public, so it carries no user ID, file hash or
// file name. Packs a moderator took down or the word filter caught are left out.
func (s *Store) Discover(ctx context.Context) ([]contract.DiscoverPack, error) {
	// One read transaction, so a pack and its routines are from the same moment.
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	shared, err := sharedPacks(ctx, tx)
	if err != nil {
		return nil, err
	}
	out := []contract.DiscoverPack{}
	for _, p := range shared {
		d := contract.DiscoverPack{ID: s.listingID(p.user, p.pack.ID), OwnerKey: s.publicID("owner", p.user),
			Name: p.pack.Name, Color: p.pack.Color, UpdatedAt: p.pack.UpdatedAt}
		if p.owner != "" {
			d.OwnerName = &p.owner
		}
		if err := fillPack(ctx, tx, p.user, p.pack.ID, &d); err != nil {
			return nil, err
		}
		if !fit(d) {
			continue
		}
		if out = append(out, d); len(out) == DiscoverLimit {
			break
		}
	}
	return out, nil
}

type sharedPack struct {
	user, owner string
	pack        contract.Pack
}

// sharedPacks lists every shared pack that has a live routine and wasn't
// taken down, newest first.
func sharedPacks(ctx context.Context, tx *sql.Tx) ([]sharedPack, error) {
	rows, err := tx.QueryContext(ctx, `SELECT p.user_id, p.body, u.display_name FROM records p JOIN users u ON u.id = p.user_id
		WHERE p.type = 'pack' AND p.deleted_at IS NULL AND json_extract(p.body, '$.shared') = 1
		AND EXISTS (SELECT 1 FROM records r WHERE r.user_id = p.user_id AND r.type = 'routine' AND r.deleted_at IS NULL
			AND json_extract(r.body, '$.pack_id') = p.id)
		AND NOT EXISTS (SELECT 1 FROM hidden h WHERE h.user_id = p.user_id AND h.pack_id IN ('', p.id))
		ORDER BY p.updated_at DESC, p.user_id, p.id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []sharedPack
	for rows.Next() {
		var p sharedPack
		var body []byte
		var name sql.NullString
		if err := rows.Scan(&p.user, &body, &name); err != nil {
			return nil, err
		}
		if err := json.Unmarshal(body, &p.pack); err != nil {
			return nil, err
		}
		p.owner = name.String
		out = append(out, p)
	}
	return out, rows.Err()
}

// listingID names a shared pack in public. Seed packs have the same record ID
// for every singer, and the user ID stays private.
func (s *Store) listingID(user, pack string) string { return s.publicID("discover", user, pack) }

// publicID stands in for private IDs in public. It can't be traced back
// without the server's key.
func (s *Store) publicID(kind string, ids ...string) string {
	mac := hmac.New(sha256.New, s.key)
	mac.Write([]byte(kind + "\x00" + strings.Join(ids, "\x00")))
	return hex.EncodeToString(mac.Sum(nil)[:16])
}

func fillPack(ctx context.Context, tx *sql.Tx, user, pack string, d *contract.DiscoverPack) error {
	d.Routines, d.Exercises = []contract.Routine{}, []contract.Exercise{}
	routines, err := bodies(ctx, tx, `SELECT body FROM records WHERE user_id = ? AND type = 'routine' AND deleted_at IS NULL
		AND json_extract(body, '$.pack_id') = ? ORDER BY json_extract(body, '$.sort'), json_extract(body, '$.name'), id`, user, pack)
	if err != nil {
		return err
	}
	for _, b := range routines {
		var r contract.Routine
		if err := json.Unmarshal(b, &r); err != nil {
			return err
		}
		r.PackID, r.WidgetPinned, r.Origin = nil, false, ""
		d.Routines = append(d.Routines, r)
	}
	exercises, err := bodies(ctx, tx, `SELECT body FROM records WHERE user_id = ?1 AND type = 'exercise' AND deleted_at IS NULL
		AND id IN (SELECT json_extract(s.value, '$.exercise_id') FROM records r, json_each(r.body, '$.steps') s
			WHERE r.user_id = ?1 AND r.type = 'routine' AND r.deleted_at IS NULL AND json_extract(r.body, '$.pack_id') = ?2)
		ORDER BY id`, user, pack)
	if err != nil {
		return err
	}
	for _, b := range exercises {
		var e contract.Exercise
		if err := json.Unmarshal(b, &e); err != nil {
			return err
		}
		e.Origin, e.Tags = "", nil
		e.Cue.AudioSHA256, e.Cue.AudioMS = nil, nil
		if e.Media != nil {
			e.Media.SHA256, e.Media.Name = strings.Repeat("0", 64), nil
		}
		d.Exercises = append(d.Exercises, e)
	}
	return nil
}

func bodies(ctx context.Context, tx *sql.Tx, q string, args ...any) ([][]byte, error) {
	rows, err := tx.QueryContext(ctx, q, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out [][]byte
	for rows.Next() {
		var b []byte
		if err := rows.Scan(&b); err != nil {
			return nil, err
		}
		out = append(out, b)
	}
	return out, rows.Err()
}
