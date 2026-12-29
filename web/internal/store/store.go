// Package store keeps everything the server knows in one SQLite database:
// singers, their synced records, sign-ins and audio blob bookkeeping.
//
// Every query that touches a singer's data takes their user ID. Only Discover
// and its moderation read across singers, and only the packs they chose to
// share.
package store

import (
	"context"
	"crypto/rand"
	"database/sql"
	"errors"
	"fmt"
	"time"

	"github.com/google/uuid"
	_ "modernc.org/sqlite"
)

const schema = `
CREATE TABLE IF NOT EXISTS meta (name TEXT PRIMARY KEY, value BLOB NOT NULL);

CREATE TABLE IF NOT EXISTS users (
	id         TEXT PRIMARY KEY,
	apple_sub  TEXT UNIQUE,
	email      TEXT,
	display_name TEXT,
	created_at INTEGER NOT NULL,
	-- The address of a singer who signs in by email. email above is only
	-- what Apple may have said, and never signs anyone in.
	sign_in_email TEXT
);

-- Sign-in emails asked for in the last day or two: to check the code, and to
-- count for the limits. Only hashes of the secret and the code.
CREATE TABLE IF NOT EXISTS email_requests (
	hash       BLOB PRIMARY KEY,
	code       BLOB NOT NULL,
	email      TEXT NOT NULL,
	inbox      TEXT NOT NULL,
	ip         TEXT NOT NULL,
	mailed     INTEGER NOT NULL,
	tries      INTEGER NOT NULL DEFAULT 0,
	used_at    INTEGER,
	created_at INTEGER NOT NULL
);

-- One row per synced record. body is the record's JSON exactly as the
-- contract shapes it; the other columns are copies for querying.
CREATE TABLE IF NOT EXISTS records (
	user_id    TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
	type       TEXT NOT NULL CHECK (type IN ('pack', 'routine', 'exercise', 'settings')),
	id         TEXT NOT NULL,
	seq        INTEGER NOT NULL,
	updated_at TEXT NOT NULL,
	deleted_at TEXT,
	body       TEXT NOT NULL,
	PRIMARY KEY (user_id, type, id)
);
CREATE INDEX IF NOT EXISTS records_seq ON records (user_id, seq);

-- Sign-ins, for the app (client_id '') and for MCP clients. Only hashes.
CREATE TABLE IF NOT EXISTS tokens (
	hash       BLOB PRIMARY KEY,
	kind       TEXT NOT NULL CHECK (kind IN ('access', 'refresh')),
	user_id    TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
	grant_id   TEXT NOT NULL,
	client_id  TEXT NOT NULL,
	expires_at INTEGER NOT NULL,
	used_at    INTEGER,
	generation INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS tokens_grant ON tokens (grant_id);

-- Six-character codes the app shows so a singer can connect Claude.
CREATE TABLE IF NOT EXISTS connect_codes (
	hash       BLOB PRIMARY KEY,
	user_id    TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
	expires_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS blobs (
	user_id      TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
	sha256       TEXT NOT NULL,
	size         INTEGER NOT NULL,
	content_type TEXT NOT NULL,
	created_at   INTEGER NOT NULL,
	PRIMARY KEY (user_id, sha256)
);

-- Files in R2 whose singer deleted their account, until they are gone.
CREATE TABLE IF NOT EXISTS doomed_files (
	key   TEXT PRIMARY KEY,
	since INTEGER NOT NULL
);

-- Apple refresh tokens, kept only to revoke them when the singer deletes
-- their account. They are useless without the server's Apple key. The doomed
-- ones belong to deleted accounts and wait for Apple to confirm.
CREATE TABLE IF NOT EXISTS apple_tokens (
	user_id TEXT PRIMARY KEY REFERENCES users (id) ON DELETE CASCADE,
	token   TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS doomed_apple_tokens (
	token TEXT PRIMARY KEY,
	since INTEGER NOT NULL
);

-- Reports of shared packs, counted by reason. user_id is the pack's owner;
-- who reported it is never stored.
CREATE TABLE IF NOT EXISTS reports (
	user_id TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
	pack_id TEXT NOT NULL,
	reason  TEXT NOT NULL,
	count   INTEGER NOT NULL,
	last_at INTEGER NOT NULL,
	PRIMARY KEY (user_id, pack_id, reason)
);

-- Packs a moderator took out of Discover. pack_id '' is all the singer's.
CREATE TABLE IF NOT EXISTS hidden (
	user_id TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
	pack_id TEXT NOT NULL,
	PRIMARY KEY (user_id, pack_id)
);

-- When the moderator was last told that a pack was reported.
CREATE TABLE IF NOT EXISTS alerts (
	user_id TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
	pack_id TEXT NOT NULL,
	sent_at INTEGER NOT NULL,
	PRIMARY KEY (user_id, pack_id)
);`

// Store is the database.
type Store struct {
	db  *sql.DB
	key []byte // signs OAuth client IDs
	Now func() time.Time
}

// Open opens or creates the database at path (":memory:" for tests).
func Open(ctx context.Context, path string) (*Store, error) {
	dsn := "file:" + path + "?_pragma=busy_timeout(5000)&_pragma=journal_mode(WAL)&_pragma=synchronous(FULL)&_pragma=foreign_keys(1)&_txlock=immediate"
	if path == ":memory:" {
		dsn = "file::memory:?_pragma=foreign_keys(1)&_txlock=immediate"
	}
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, err
	}
	// One writer keeps the change sequence simple and SQLite happy.
	db.SetMaxOpenConns(1)
	s := &Store{db: db, Now: time.Now}
	if _, err := db.ExecContext(ctx, schema); err != nil {
		db.Close()
		return nil, fmt.Errorf("schema: %w", err)
	}
	if err := migrate(ctx, db); err != nil {
		db.Close()
		return nil, fmt.Errorf("migrate: %w", err)
	}
	fresh := make([]byte, 32)
	rand.Read(fresh)
	if _, err := db.ExecContext(ctx, `INSERT OR IGNORE INTO meta VALUES ('key', ?)`, fresh); err != nil {
		db.Close()
		return nil, err
	}
	if err := db.QueryRowContext(ctx, `SELECT value FROM meta WHERE name = 'key'`).Scan(&s.key); err != nil {
		db.Close()
		return nil, err
	}
	return s, nil
}

// migrate brings a database made by an older server up to the current
// schema.
func migrate(ctx context.Context, db *sql.DB) error {
	if err := migratePacks(ctx, db); err != nil {
		return err
	}
	var has int
	if err := db.QueryRowContext(ctx, `SELECT count(*) FROM pragma_table_info('users') WHERE name = 'sign_in_email'`).Scan(&has); err != nil {
		return err
	}
	if has == 0 {
		if _, err := db.ExecContext(ctx, `ALTER TABLE users ADD COLUMN sign_in_email TEXT`); err != nil {
			return err
		}
	}
	_, err := db.ExecContext(ctx, `CREATE UNIQUE INDEX IF NOT EXISTS users_sign_in_email ON users (sign_in_email)`)
	return err
}

// migratePacks renames the project record to pack and adds
// users.display_name.
func migratePacks(ctx context.Context, db *sql.DB) error {
	var has int
	if err := db.QueryRowContext(ctx, `SELECT count(*) FROM pragma_table_info('users') WHERE name = 'display_name'`).Scan(&has); err != nil {
		return err
	}
	if has == 1 {
		return nil
	}
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for _, q := range []string{
		`ALTER TABLE users ADD COLUMN display_name TEXT`,
		`CREATE TABLE records_v2 (
			user_id    TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
			type       TEXT NOT NULL CHECK (type IN ('pack', 'routine', 'exercise', 'settings')),
			id         TEXT NOT NULL,
			seq        INTEGER NOT NULL,
			updated_at TEXT NOT NULL,
			deleted_at TEXT,
			body       TEXT NOT NULL,
			PRIMARY KEY (user_id, type, id)
		)`,
		`INSERT INTO records_v2 SELECT user_id, CASE type WHEN 'project' THEN 'pack' ELSE type END, id, seq, updated_at, deleted_at,
			replace(body, '"project_id"', '"pack_id"') FROM records`,
		`DROP TABLE records`,
		`ALTER TABLE records_v2 RENAME TO records`,
		`CREATE INDEX IF NOT EXISTS records_seq ON records (user_id, seq)`,
	} {
		if _, err := tx.ExecContext(ctx, q); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func (s *Store) Close() error { return s.db.Close() }

// Key is the server's secret for signing things it hands out, such as
// OAuth client IDs. It is made once and kept in the database.
func (s *Store) Key() []byte { return s.key }

// Ping checks the database answers.
func (s *Store) Ping(ctx context.Context) error { return s.db.PingContext(ctx) }

// UserForApple finds or creates the singer with this Sign in with Apple ID.
func (s *Store) UserForApple(ctx context.Context, sub, email string) (string, error) {
	if sub == "" {
		return "", errors.New("empty Apple user ID")
	}
	id := uuid.NewString()
	_, err := s.db.ExecContext(ctx, `INSERT INTO users (id, apple_sub, email, created_at) VALUES (?, ?, nullif(?, ''), ?)
		ON CONFLICT (apple_sub) DO UPDATE SET email = coalesce(excluded.email, users.email)`, id, sub, email, s.Now().Unix())
	if err != nil {
		return "", err
	}
	err = s.db.QueryRowContext(ctx, `SELECT id FROM users WHERE apple_sub = ?`, sub).Scan(&id)
	return id, err
}

// MaxDisplayName is the longest name a singer can give themselves.
const MaxDisplayName = 40

// DisplayName is the name the singer gave themselves, or "" if none.
func (s *Store) DisplayName(ctx context.Context, user string) (string, error) {
	var n sql.NullString
	err := s.db.QueryRowContext(ctx, `SELECT display_name FROM users WHERE id = ?`, user).Scan(&n)
	if errors.Is(err, sql.ErrNoRows) {
		return "", ErrNotFound
	}
	return n.String, err
}

// SetDisplayName saves the singer's name. The caller trims and checks it.
func (s *Store) SetDisplayName(ctx context.Context, user, name string) error {
	_, err := s.db.ExecContext(ctx, `UPDATE users SET display_name = ? WHERE id = ?`, name, user)
	return err
}

// UserExists reports whether a singer with this ID exists.
func (s *Store) UserExists(ctx context.Context, id string) (bool, error) {
	var n int
	err := s.db.QueryRowContext(ctx, `SELECT count(*) FROM users WHERE id = ?`, id).Scan(&n)
	return n == 1, err
}

// PurgeDeleted removes records deleted more than 30 days ago, and sign-in
// emails asked for more than a day ago.
func (s *Store) PurgeDeleted(ctx context.Context) (int64, error) {
	cutoff := s.Now().Add(-30 * 24 * time.Hour).UTC().Format("2006-01-02T15:04:05.000Z")
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return 0, err
	}
	defer tx.Rollback()
	if err := keepSeq(ctx, tx); err != nil {
		return 0, err
	}
	res, err := tx.ExecContext(ctx, `DELETE FROM records WHERE deleted_at IS NOT NULL AND deleted_at < ?`, cutoff)
	if err != nil {
		return 0, err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return 0, err
	}
	if err := dropOldEmailRequests(ctx, tx, s.Now()); err != nil {
		return 0, err
	}
	return n, tx.Commit()
}
