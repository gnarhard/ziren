package store

import "context"

// SaveAppleToken keeps the singer's latest Apple refresh token. Its only use
// is to end the Sign in with Apple link when they delete their account.
func (s *Store) SaveAppleToken(ctx context.Context, user, token string) error {
	_, err := s.db.ExecContext(ctx, `INSERT INTO apple_tokens (user_id, token) VALUES (?, ?)
		ON CONFLICT (user_id) DO UPDATE SET token = excluded.token`, user, token)
	return err
}

// DoomedAppleTokens lists the Apple tokens of deleted accounts that Apple has
// not confirmed as revoked.
func (s *Store) DoomedAppleTokens(ctx context.Context) ([]string, error) {
	rows, err := s.db.QueryContext(ctx, `SELECT token FROM doomed_apple_tokens ORDER BY since`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var t string
		if err := rows.Scan(&t); err != nil {
			return nil, err
		}
		out = append(out, t)
	}
	return out, rows.Err()
}

// ForgetDoomedAppleToken drops a token once Apple has revoked it.
func (s *Store) ForgetDoomedAppleToken(ctx context.Context, token string) error {
	_, err := s.db.ExecContext(ctx, `DELETE FROM doomed_apple_tokens WHERE token = ?`, token)
	return err
}
