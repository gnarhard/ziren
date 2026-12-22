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
// file name.
func (s *Store) Discover(ctx context.Context) ([]contract.DiscoverPack, error) {
	// One read transaction, so a pack and its routines are from the same moment.
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	type shared struct {
		user, id string
		pack     contract.DiscoverPack
	}
	var found []shared
	// Packs with no live routine have nothing to show, and don't use up the limit.
	rows, err := tx.QueryContext(ctx, `SELECT p.user_id, p.body, u.display_name FROM records p JOIN users u ON u.id = p.user_id
		WHERE p.type = 'pack' AND p.deleted_at IS NULL AND json_extract(p.body, '$.shared') = 1
		AND EXISTS (SELECT 1 FROM records r WHERE r.user_id = p.user_id AND r.type = 'routine' AND r.deleted_at IS NULL
			AND json_extract(r.body, '$.pack_id') = p.id)
		ORDER BY p.updated_at DESC, p.user_id, p.id LIMIT ?`, DiscoverLimit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var user string
		var body []byte
		var name sql.NullString
		if err := rows.Scan(&user, &body, &name); err != nil {
			return nil, err
		}
		var p contract.Pack
		if err := json.Unmarshal(body, &p); err != nil {
			return nil, err
		}
		d := contract.DiscoverPack{ID: s.listingID(user, p.ID), Name: p.Name, Color: p.Color, UpdatedAt: p.UpdatedAt,
			Routines: []contract.Routine{}, Exercises: []contract.Exercise{}}
		if name.String != "" {
			d.OwnerName = &name.String
		}
		found = append(found, shared{user, p.ID, d})
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	out := make([]contract.DiscoverPack, 0, len(found))
	for _, f := range found {
		if err := fillPack(ctx, tx, f.user, f.id, &f.pack); err != nil {
			return nil, err
		}
		out = append(out, f.pack)
	}
	return out, nil
}

// listingID names a shared pack in public. Seed packs have the same record ID
// for every singer, and the user ID stays private.
func (s *Store) listingID(user, pack string) string {
	mac := hmac.New(sha256.New, s.key)
	mac.Write([]byte("discover\x00" + user + "\x00" + pack))
	return hex.EncodeToString(mac.Sum(nil)[:16])
}

func fillPack(ctx context.Context, tx *sql.Tx, user, pack string, d *contract.DiscoverPack) error {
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
