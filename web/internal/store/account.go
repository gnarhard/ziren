package store

import (
	"context"
	"time"
)

// DeleteUser erases a singer: their records, sign-ins (the app's and
// Claude's), connect codes and file index all go with the users row. key says
// where each of their files lives in R2; those are listed for DoomedFiles in
// the same transaction, and their Apple token for DoomedAppleTokens.
func (s *Store) DeleteUser(ctx context.Context, user string, key func(sha, contentType string) string) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	rows, err := tx.QueryContext(ctx, `SELECT sha256, content_type FROM blobs WHERE user_id = ?`, user)
	if err != nil {
		return err
	}
	defer rows.Close()
	var keys []string
	for rows.Next() {
		var sha, contentType string
		if err := rows.Scan(&sha, &contentType); err != nil {
			return err
		}
		keys = append(keys, key(sha, contentType))
	}
	if err := rows.Err(); err != nil {
		return err
	}
	for _, k := range keys {
		if _, err := tx.ExecContext(ctx, `INSERT OR IGNORE INTO doomed_files VALUES (?, ?)`, k, s.Now().Unix()); err != nil {
			return err
		}
	}
	if _, err := tx.ExecContext(ctx, `INSERT OR IGNORE INTO doomed_apple_tokens SELECT token, ? FROM apple_tokens WHERE user_id = ?`, s.Now().Unix(), user); err != nil {
		return err
	}
	if err := keepSeq(ctx, tx); err != nil {
		return err
	}
	if err := forgetEmailRequests(ctx, tx, user, s.Now()); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM users WHERE id = ?`, user); err != nil {
		return err
	}
	return tx.Commit()
}

// DoomedFile is a file in R2 whose singer deleted their account.
type DoomedFile struct {
	Key   string
	Since time.Time
}

// DoomedFiles lists the files of deleted accounts that may still be in R2.
func (s *Store) DoomedFiles(ctx context.Context) ([]DoomedFile, error) {
	rows, err := s.db.QueryContext(ctx, `SELECT key, since FROM doomed_files ORDER BY since`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []DoomedFile
	for rows.Next() {
		var f DoomedFile
		var since int64
		if err := rows.Scan(&f.Key, &since); err != nil {
			return nil, err
		}
		f.Since = time.Unix(since, 0)
		out = append(out, f)
	}
	return out, rows.Err()
}

// ForgetDoomedFile drops a file from the list once it is gone from R2.
func (s *Store) ForgetDoomedFile(ctx context.Context, key string) error {
	_, err := s.db.ExecContext(ctx, `DELETE FROM doomed_files WHERE key = ?`, key)
	return err
}
