package store

import (
	"context"
	"database/sql"
	"path/filepath"
	"testing"

	_ "modernc.org/sqlite"
)

// A database made before packs had owners opens, and its projects become packs.
func TestMigrateFromProjects(t *testing.T) {
	ctx := context.Background()
	path := filepath.Join(t.TempDir(), "old.db")
	db, err := sql.Open("sqlite", "file:"+path)
	if err != nil {
		t.Fatal(err)
	}
	for _, q := range []string{
		`CREATE TABLE users (id TEXT PRIMARY KEY, apple_sub TEXT UNIQUE, email TEXT, created_at INTEGER NOT NULL)`,
		`CREATE TABLE records (user_id TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
			type TEXT NOT NULL CHECK (type IN ('project', 'routine', 'exercise', 'settings')),
			id TEXT NOT NULL, seq INTEGER NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, body TEXT NOT NULL,
			PRIMARY KEY (user_id, type, id))`,
		`INSERT INTO users VALUES ('u1', 'sub', NULL, 0)`,
		`INSERT INTO records VALUES ('u1', 'project', '22222222-2222-4222-8222-222222222222', 1, '2026-12-02T08:00:00.000Z', NULL,
			'{"id":"22222222-2222-4222-8222-222222222222","updated_at":"2026-12-02T08:00:00.000Z","name":"Tour","sort":0}')`,
		`INSERT INTO records VALUES ('u1', 'routine', '88888888-8888-4888-8888-888888888888', 2, '2026-12-02T08:00:00.000Z', NULL,
			'{"id":"88888888-8888-4888-8888-888888888888","updated_at":"2026-12-02T08:00:00.000Z","project_id":"22222222-2222-4222-8222-222222222222","name":"Q","kind":"quick","widget_pinned":false,"sort":0,"steps":[]}')`,
	} {
		if _, err := db.Exec(q); err != nil {
			t.Fatal(err)
		}
	}
	db.Close()
	s, err := Open(ctx, path)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	got, err := s.Pull(ctx, "u1", 0)
	if err != nil {
		t.Fatal(err)
	}
	if len(got.Packs) != 1 || len(got.Routines) != 1 || got.Routines[0].PackID == nil || *got.Routines[0].PackID != got.Packs[0].ID {
		t.Fatalf("after migrate: %+v", got.Changes)
	}
	if err := s.SetDisplayName(ctx, "u1", "Sam"); err != nil {
		t.Fatal(err)
	}
	// Opening again is a no-op.
	s.Close()
	if s, err = Open(ctx, path); err != nil {
		t.Fatal(err)
	}
	if n, _ := s.DisplayName(ctx, "u1"); n != "Sam" {
		t.Errorf("display name %q", n)
	}
}
