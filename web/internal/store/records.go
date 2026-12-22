package store

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strconv"

	"github.com/gnarhard/ziren/web/internal/contract"
)

// PageSize is the most records one pull returns.
const PageSize = 500

// ErrNotFound means the singer has no such record, or it is deleted.
var ErrNotFound = errors.New("not found")

// row is one stored record before it is decoded.
type row struct {
	typ, id, updatedAt string
	deletedAt          sql.NullString
	seq                int64
	body               []byte
}

// ParseCursor reads a cursor the app sent back. Empty means from the start.
func ParseCursor(s string) (int64, error) {
	if s == "" {
		return 0, nil
	}
	n, err := strconv.ParseInt(s, 10, 64)
	if err != nil || n < 0 {
		return 0, fmt.Errorf("cursor %q is not one this server gave out", s)
	}
	return n, nil
}

func cursor(n int64) string { return strconv.FormatInt(n, 10) }

// Pull returns the singer's records changed after since, oldest first.
func (s *Store) Pull(ctx context.Context, user string, since int64) (contract.PullResponse, error) {
	// Read the owner's name first: the store has one connection, and the
	// rows below hold it until closed.
	owner, err := s.DisplayName(ctx, user)
	if err != nil && !errors.Is(err, ErrNotFound) {
		return contract.PullResponse{}, err
	}
	rows, err := s.db.QueryContext(ctx, `SELECT type, id, seq, body FROM records WHERE user_id = ? AND seq > ? ORDER BY seq LIMIT ?`, user, since, PageSize+1)
	if err != nil {
		return contract.PullResponse{}, err
	}
	defer rows.Close()
	out := contract.PullResponse{Cursor: cursor(since)}
	n := 0
	for rows.Next() {
		var r row
		if err := rows.Scan(&r.typ, &r.id, &r.seq, &r.body); err != nil {
			return out, err
		}
		if n == PageSize {
			out.HasMore = true
			break
		}
		n++
		if err := appendRow(&out.Changes, r); err != nil {
			return out, fmt.Errorf("%s %s: %w", r.typ, r.id, err)
		}
		out.Cursor = cursor(r.seq)
	}
	if err := rows.Err(); err != nil {
		return out, err
	}
	stampOwners(out.Packs, user, owner)
	if n == 0 {
		// Nothing new: hand back the latest sequence so the next pull is cheap.
		var last sql.NullInt64
		if err := s.db.QueryRowContext(ctx, `SELECT max(seq) FROM records WHERE user_id = ?`, user).Scan(&last); err != nil {
			return out, err
		}
		if last.Int64 > since {
			out.Cursor = cursor(last.Int64)
		}
	}
	return out, nil
}

func appendRow(c *contract.Changes, r row) error {
	switch r.typ {
	case contract.TypePack:
		var v contract.Pack
		if err := json.Unmarshal(r.body, &v); err != nil {
			return err
		}
		c.Packs = append(c.Packs, v)
	case contract.TypeRoutine:
		var v contract.Routine
		if err := json.Unmarshal(r.body, &v); err != nil {
			return err
		}
		c.Routines = append(c.Routines, v)
	case contract.TypeExercise:
		var v contract.Exercise
		if err := json.Unmarshal(r.body, &v); err != nil {
			return err
		}
		c.Exercises = append(c.Exercises, v)
	case contract.TypeSettings:
		var v contract.Settings
		if err := json.Unmarshal(r.body, &v); err != nil {
			return err
		}
		c.Settings = append(c.Settings, v)
	default:
		return fmt.Errorf("unknown type %q", r.typ)
	}
	return nil
}

// stampOwners marks packs as the singer's own. Every pack belongs to the
// singer that holds it, until packs can be shared.
func stampOwners(ps []contract.Pack, user, name string) {
	for i := range ps {
		ps[i].OwnerID = &user
		if name != "" {
			ps[i].OwnerName = &name
		} else {
			ps[i].OwnerName = nil
		}
	}
}

// item is one record to write, already validated or about to be.
type item struct {
	typ      string
	base     contract.Base
	record   any
	validate func() error
}

func items(c contract.Changes) []item {
	var out []item
	for _, v := range c.Packs {
		// The server owns these: never store what the app sent.
		v.OwnerID, v.OwnerName = nil, nil
		out = append(out, item{contract.TypePack, v.Base, v, v.Validate})
	}
	for _, v := range c.Exercises {
		out = append(out, item{contract.TypeExercise, v.Base, v, v.Validate})
	}
	for _, v := range c.Routines {
		out = append(out, item{contract.TypeRoutine, v.Base, v, v.Validate})
	}
	for _, v := range c.Settings {
		out = append(out, item{contract.TypeSettings, v.Base, v, v.Validate})
	}
	return out
}

// Push stores the app's changes. A record replaces the stored one if its
// updated_at is the same or newer; older ones are refused as stale with the
// stored copy, and invalid ones are refused with the reason.
func (s *Store) Push(ctx context.Context, user string, c contract.Changes) (contract.PushResponse, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return contract.PushResponse{}, err
	}
	defer tx.Rollback()
	seq, err := lastSeq(ctx, tx)
	if err != nil {
		return contract.PushResponse{}, err
	}
	resp := contract.PushResponse{Rejected: []contract.Rejected{}}
	for _, it := range items(c) {
		if err := it.validate(); err != nil {
			resp.Rejected = append(resp.Rejected, contract.Rejected{Type: it.typ, ID: it.base.ID, Reason: "invalid", Message: err.Error()})
			continue
		}
		var storedAt string
		var current []byte
		err := tx.QueryRowContext(ctx, `SELECT updated_at, body FROM records WHERE user_id = ? AND type = ? AND id = ?`, user, it.typ, it.base.ID).Scan(&storedAt, &current)
		switch {
		case errors.Is(err, sql.ErrNoRows):
		case err != nil:
			return resp, err
		case it.base.UpdatedAt.String() < storedAt:
			if it.typ == contract.TypePack {
				if current, err = s.stampedPack(ctx, tx, user, current); err != nil {
					return resp, err
				}
			}
			resp.Rejected = append(resp.Rejected, contract.Rejected{Type: it.typ, ID: it.base.ID, Reason: "stale",
				Message: "the server has a newer copy", Current: current})
			continue
		}
		seq++
		if err := write(ctx, tx, user, it, seq); err != nil {
			return resp, err
		}
		resp.Accepted++
	}
	return resp, tx.Commit()
}

// stampedPack is a stored pack's body with its owner filled in.
func (s *Store) stampedPack(ctx context.Context, tx *sql.Tx, user string, body []byte) ([]byte, error) {
	var p contract.Pack
	if err := json.Unmarshal(body, &p); err != nil {
		return nil, err
	}
	var name sql.NullString
	if err := tx.QueryRowContext(ctx, `SELECT display_name FROM users WHERE id = ?`, user).Scan(&name); err != nil && !errors.Is(err, sql.ErrNoRows) {
		return nil, err
	}
	ps := []contract.Pack{p}
	stampOwners(ps, user, name.String)
	return json.Marshal(ps[0])
}

func lastSeq(ctx context.Context, tx *sql.Tx) (int64, error) {
	var n int64
	err := tx.QueryRowContext(ctx, `SELECT max(coalesce((SELECT max(seq) FROM records), 0),
		coalesce((SELECT value FROM meta WHERE name = 'seq'), 0))`).Scan(&n)
	return n, err
}

// keepSeq saves the change sequence before rows are erased. Without it the
// numbers of erased rows would be used again, and a phone whose cursor is
// already past them would never pull those changes.
func keepSeq(ctx context.Context, tx *sql.Tx) error {
	n, err := lastSeq(ctx, tx)
	if err != nil {
		return err
	}
	_, err = tx.ExecContext(ctx, `INSERT INTO meta VALUES ('seq', ?) ON CONFLICT (name) DO UPDATE SET value = excluded.value`, n)
	return err
}

func write(ctx context.Context, tx *sql.Tx, user string, it item, seq int64) error {
	body, err := json.Marshal(it.record)
	if err != nil {
		return err
	}
	var deleted any
	if it.base.DeletedAt != nil {
		deleted = it.base.DeletedAt.String()
	}
	_, err = tx.ExecContext(ctx, `INSERT INTO records (user_id, type, id, seq, updated_at, deleted_at, body) VALUES (?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT (user_id, type, id) DO UPDATE SET seq = excluded.seq, updated_at = excluded.updated_at, deleted_at = excluded.deleted_at, body = excluded.body`,
		user, it.typ, it.base.ID, seq, it.base.UpdatedAt.String(), deleted, body)
	return err
}

// Put writes records for the server itself: the MCP tools, which stamp
// updated_at with the current time first, and seeding new accounts.
func (s *Store) Put(ctx context.Context, user string, c contract.Changes) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	seq, err := lastSeq(ctx, tx)
	if err != nil {
		return err
	}
	for _, it := range items(c) {
		if err := it.validate(); err != nil {
			return fmt.Errorf("%s: %w", it.typ, err)
		}
		seq++
		if err := write(ctx, tx, user, it, seq); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func (s *Store) list(ctx context.Context, user, typ string, withDeleted bool) ([]row, error) {
	q := `SELECT type, id, seq, body FROM records WHERE user_id = ? AND type = ?`
	if !withDeleted {
		q += ` AND deleted_at IS NULL`
	}
	rows, err := s.db.QueryContext(ctx, q+` ORDER BY id`, user, typ)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []row
	for rows.Next() {
		var r row
		if err := rows.Scan(&r.typ, &r.id, &r.seq, &r.body); err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func decodeAll[T any](rows []row) ([]T, error) {
	out := make([]T, 0, len(rows))
	for _, r := range rows {
		var v T
		if err := json.Unmarshal(r.body, &v); err != nil {
			return nil, fmt.Errorf("%s %s: %w", r.typ, r.id, err)
		}
		out = append(out, v)
	}
	return out, nil
}

// Packs lists the singer's live packs.
func (s *Store) Packs(ctx context.Context, user string) ([]contract.Pack, error) {
	rows, err := s.list(ctx, user, contract.TypePack, false)
	if err != nil {
		return nil, err
	}
	ps, err := decodeAll[contract.Pack](rows)
	if err != nil {
		return nil, err
	}
	owner, err := s.DisplayName(ctx, user)
	if err != nil && !errors.Is(err, ErrNotFound) {
		return nil, err
	}
	stampOwners(ps, user, owner)
	return ps, nil
}

// Routines lists the singer's live routines.
func (s *Store) Routines(ctx context.Context, user string) ([]contract.Routine, error) {
	rows, err := s.list(ctx, user, contract.TypeRoutine, false)
	if err != nil {
		return nil, err
	}
	return decodeAll[contract.Routine](rows)
}

// Exercises lists the singer's exercises, deleted ones too if asked.
func (s *Store) Exercises(ctx context.Context, user string, withDeleted bool) ([]contract.Exercise, error) {
	rows, err := s.list(ctx, user, contract.TypeExercise, withDeleted)
	if err != nil {
		return nil, err
	}
	return decodeAll[contract.Exercise](rows)
}

func (s *Store) one(ctx context.Context, user, typ, id string, v any) error {
	var body []byte
	err := s.db.QueryRowContext(ctx, `SELECT body FROM records WHERE user_id = ? AND type = ? AND id = ? AND deleted_at IS NULL`, user, typ, id).Scan(&body)
	if errors.Is(err, sql.ErrNoRows) {
		return ErrNotFound
	}
	if err != nil {
		return err
	}
	return json.Unmarshal(body, v)
}

// DeletedRoutine finds a routine that was deleted and not yet purged.
func (s *Store) DeletedRoutine(ctx context.Context, user, id string) (contract.Routine, error) {
	var v contract.Routine
	var body []byte
	err := s.db.QueryRowContext(ctx, `SELECT body FROM records WHERE user_id = ? AND type = ? AND id = ? AND deleted_at IS NOT NULL`, user, contract.TypeRoutine, id).Scan(&body)
	if errors.Is(err, sql.ErrNoRows) {
		return v, ErrNotFound
	}
	if err != nil {
		return v, err
	}
	return v, json.Unmarshal(body, &v)
}

func (s *Store) Routine(ctx context.Context, user, id string) (contract.Routine, error) {
	var v contract.Routine
	return v, s.one(ctx, user, contract.TypeRoutine, id, &v)
}

func (s *Store) Exercise(ctx context.Context, user, id string) (contract.Exercise, error) {
	var v contract.Exercise
	return v, s.one(ctx, user, contract.TypeExercise, id, &v)
}

func (s *Store) Pack(ctx context.Context, user, id string) (contract.Pack, error) {
	var v contract.Pack
	return v, s.one(ctx, user, contract.TypePack, id, &v)
}

// Settings returns the singer's settings, or the defaults if they saved none.
func (s *Store) Settings(ctx context.Context, user string) (contract.Settings, error) {
	var v contract.Settings
	err := s.one(ctx, user, contract.TypeSettings, contract.SettingsID, &v)
	if errors.Is(err, ErrNotFound) {
		return contract.DefaultSettings(), nil
	}
	return v, err
}

// SeedIfEmpty gives a singer with no records the starting library, with the
// same IDs and times the app seeds itself with, so the two copies match.
func (s *Store) SeedIfEmpty(ctx context.Context, user string, lib contract.Library) (bool, error) {
	var n int
	if err := s.db.QueryRowContext(ctx, `SELECT count(*) FROM records WHERE user_id = ?`, user).Scan(&n); err != nil {
		return false, err
	}
	if n > 0 {
		return false, nil
	}
	return true, s.Put(ctx, user, contract.Changes{Packs: lib.Packs, Routines: lib.Routines, Exercises: lib.Exercises})
}
