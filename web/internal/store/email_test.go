package store

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"path/filepath"
	"testing"
	"time"
)

func emailStore(t *testing.T) (*Store, *time.Time) {
	t.Helper()
	s, err := Open(context.Background(), ":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.Close() })
	now := time.Date(2026, 12, 29, 12, 0, 0, 0, time.UTC)
	s.Now = func() time.Time { return now }
	return s, &now
}

// ask makes a request that must work.
func ask(t *testing.T, s *Store, email, ip string) (request, code string) {
	t.Helper()
	request, code, err := s.NewEmailRequest(context.Background(), email, ip, "")
	if err != nil {
		t.Fatalf("ask for %s: %v", email, err)
	}
	return request, code
}

// other is a code that isn't this one.
func other(code string) string {
	if code == "000000" {
		return "000001"
	}
	return "000000"
}

func TestNormalizeEmail(t *testing.T) {
	for in, want := range map[string]string{
		" Mara@Example.COM ":      "mara@example.com",
		"mara+demo@example.com":   "mara+demo@example.com",
		"mara":                    "",
		"mara@localhost":          "",
		"Mara <mara@example.com>": "",
		"a@b.com, c@d.com":        "",
		"a@b.com\r\nBcc: c@d.com": "",
		"":                        "",
	} {
		got, ok := NormalizeEmail(in)
		if got != want || ok != (want != "") {
			t.Errorf("%q: %q %v", in, got, ok)
		}
	}
}

func TestEmailSignIn(t *testing.T) {
	ctx := context.Background()
	s, _ := emailStore(t)
	apple, err := s.UserForApple(ctx, "sub", "mara@example.com")
	if err != nil {
		t.Fatal(err)
	}
	request, code := ask(t, s, "mara@example.com", "1.1.1.1")
	if len(code) != 6 || request == "" {
		t.Fatalf("request %q code %q", request, code)
	}
	first, err := s.TakeEmailCode(ctx, request, code)
	if err != nil {
		t.Fatal(err)
	}
	if first == apple {
		t.Error("the address Apple gave signs in to the Apple account")
	}
	if got, _ := s.SignInEmail(ctx, first); got != "mara@example.com" {
		t.Errorf("sign-in address %q", got)
	}
	if got, _ := s.SignInEmail(ctx, apple); got != "" {
		t.Errorf("the Apple account has the sign-in address %q", got)
	}
	if _, err := s.TakeEmailCode(ctx, request, code); !errors.Is(err, ErrCodeExpired) {
		t.Errorf("used twice: %v", err)
	}
	request, code = ask(t, s, "mara@example.com", "1.1.1.1")
	if again, err := s.TakeEmailCode(ctx, request, code); err != nil || again != first {
		t.Errorf("signing in again: %q %v, want %q", again, err, first)
	}
}

func TestEmailCodeTries(t *testing.T) {
	ctx := context.Background()
	s, now := emailStore(t)
	request, code := ask(t, s, "a@example.com", "1.1.1.1")
	for i := range 4 {
		if _, err := s.TakeEmailCode(ctx, request, other(code)); !errors.Is(err, ErrBadCode) {
			t.Fatalf("wrong try %d: %v", i+1, err)
		}
	}
	if _, err := s.TakeEmailCode(ctx, request, code); err != nil {
		t.Errorf("right on the fifth try: %v", err)
	}

	request, code = ask(t, s, "b@example.com", "1.1.1.1")
	for range 4 {
		s.TakeEmailCode(ctx, request, other(code))
	}
	if _, err := s.TakeEmailCode(ctx, request, other(code)); !errors.Is(err, ErrCodeExpired) {
		t.Errorf("fifth wrong try: %v", err)
	}
	if _, err := s.TakeEmailCode(ctx, request, code); !errors.Is(err, ErrCodeExpired) {
		t.Errorf("right after five wrong tries: %v", err)
	}

	request, code = ask(t, s, "c@example.com", "1.1.1.1")
	mine, _ := ask(t, s, "c@example.com", "2.2.2.2")
	if _, err := s.TakeEmailCode(ctx, mine, code); err == nil {
		t.Error("a code works with another phone's request")
	}
	*now = now.Add(EmailCodeLife)
	if _, err := s.TakeEmailCode(ctx, request, code); !errors.Is(err, ErrCodeExpired) {
		t.Errorf("after ten minutes: %v", err)
	}
	if _, err := s.TakeEmailCode(ctx, "made-up", code); !errors.Is(err, ErrCodeExpired) {
		t.Errorf("a request nobody made: %v", err)
	}
}

func TestEmailLimits(t *testing.T) {
	ctx := context.Background()
	try := func(s *Store, email, ip string) error {
		_, _, err := s.NewEmailRequest(ctx, email, ip, "")
		return err
	}

	t.Run("one inbox", func(t *testing.T) {
		s, now := emailStore(t)
		// A stranger alone can't use up what someone may get.
		for i, a := range []string{"jo.doe@gmail.com", "jodoe@gmail.com", "jodoe+1@gmail.com", "jodoe+2@googlemail.com", "j.o.doe+x@gmail.com"} {
			if err := try(s, a, "6.6.6.6"); err != nil {
				t.Fatalf("email %d: %v", i, err)
			}
		}
		if err := try(s, "jodoe+3@gmail.com", "6.6.6.6"); !errors.Is(err, ErrTooMany) {
			t.Errorf("sixth from one place: %v", err)
		}
		for i := range 5 {
			if err := try(s, "jodoe@gmail.com", "1.1.1.1"); err != nil {
				t.Fatalf("their own email %d: %v", i, err)
			}
		}
		if err := try(s, "jodoe@gmail.com", "9.9.9.9"); !errors.Is(err, ErrTooMany) {
			t.Errorf("eleventh in a day: %v", err)
		}
		if err := try(s, "jo.doe@example.com", "9.9.9.9"); err != nil {
			t.Errorf("someone else: %v", err)
		}
		*now = now.Add(24 * time.Hour)
		if err := try(s, "jodoe@gmail.com", "6.6.6.6"); err != nil {
			t.Errorf("the next day: %v", err)
		}
	})

	t.Run("mail that fails", func(t *testing.T) {
		s, _ := emailStore(t)
		for i := range 20 {
			request, code := ask(t, s, "a@example.com", "1.1.1.1")
			if err := s.DropEmailRequest(ctx, request); err != nil {
				t.Fatal(err)
			}
			if _, err := s.TakeEmailCode(ctx, request, code); !errors.Is(err, ErrCodeExpired) {
				t.Fatalf("code %d still works: %v", i, err)
			}
		}
		if err := try(s, "a@example.com", "1.1.1.1"); !errors.Is(err, ErrTooMany) {
			t.Errorf("after 20 failures from one place: %v", err)
		}
		if err := try(s, "a@example.com", "2.2.2.2"); err != nil {
			t.Errorf("the same person elsewhere: %v", err)
		}
	})

	t.Run("App Review", func(t *testing.T) {
		s, _ := emailStore(t)
		for i := range 15 { // several reviewers, one office
			if _, _, err := s.NewEmailRequest(ctx, "review@example.com", "1.1.1.1", "424242"); err != nil {
				t.Fatalf("review %d: %v", i, err)
			}
		}
	})

	t.Run("one internet address", func(t *testing.T) {
		s, now := emailStore(t)
		n := 0
		for range 2 {
			for range 20 {
				n++
				// One home's IPv6 addresses share their first half.
				if err := try(s, fmt.Sprintf("s%d@example.com", n), fmt.Sprintf("2001:db8:1:2::%x", n)); err != nil {
					t.Fatalf("email %d: %v", n, err)
				}
			}
			if err := try(s, "more@example.com", "2001:db8:1:2:ffff::1"); !errors.Is(err, ErrTooMany) {
				t.Errorf("after %d: %v", n, err)
			}
			*now = now.Add(time.Hour)
		}
		if err := try(s, "more@example.com", "2001:db8:1:2::1"); !errors.Is(err, ErrTooMany) {
			t.Errorf("41st in a day: %v", err)
		}
		if err := try(s, "more@example.com", "2001:db8:1:3::1"); err != nil {
			t.Errorf("another home: %v", err)
		}
	})

	t.Run("everyone", func(t *testing.T) {
		s, _ := emailStore(t)
		var last string
		for i := range EmailsPerDay {
			last, _ = ask(t, s, fmt.Sprintf("s%d@example.com", i), fmt.Sprintf("1.1.1.%d", i))
		}
		if err := try(s, "more@example.com", "2.2.2.2"); !errors.Is(err, ErrMailFull) {
			t.Errorf("past the day's total: %v", err)
		}
		// The reviewer's code is never mailed.
		if _, code, err := s.NewEmailRequest(ctx, "review@example.com", "2.2.2.2", "424242"); err != nil || code != "424242" {
			t.Errorf("fixed code: %q %v", code, err)
		}
		// Mail that didn't go doesn't count.
		if err := s.DropEmailRequest(ctx, last); err != nil {
			t.Fatal(err)
		}
		if err := try(s, "more@example.com", "2.2.2.2"); err != nil {
			t.Errorf("after one was dropped: %v", err)
		}
	})
}

func TestDeleteEndsWaitingCodes(t *testing.T) {
	ctx := context.Background()
	s, now := emailStore(t)
	request, code := ask(t, s, "a@example.com", "1.1.1.1")
	first, err := s.TakeEmailCode(ctx, request, code)
	if err != nil {
		t.Fatal(err)
	}
	waiting, code := ask(t, s, "a@example.com", "1.1.1.1")
	if err := s.DeleteUser(ctx, first, func(sha, _ string) string { return sha }); err != nil {
		t.Fatal(err)
	}
	if _, err := s.TakeEmailCode(ctx, waiting, code); !errors.Is(err, ErrCodeExpired) {
		t.Errorf("a code from before the account was deleted: %v", err)
	}
	var left int
	if err := s.db.QueryRowContext(ctx, `SELECT count(*) FROM email_requests WHERE email = 'a@example.com'`).Scan(&left); err != nil || left != 0 {
		t.Errorf("%d requests still have the address: %v", left, err)
	}
	request, code = ask(t, s, "a@example.com", "1.1.1.1")
	if again, err := s.TakeEmailCode(ctx, request, code); err != nil || again == first {
		t.Errorf("signing in after deleting: %q %v", again, err)
	}
	*now = now.Add(25 * time.Hour)
	if _, err := s.PurgeDeleted(ctx); err != nil {
		t.Fatal(err)
	}
	if err := s.db.QueryRowContext(ctx, `SELECT count(*) FROM email_requests`).Scan(&left); err != nil || left != 0 {
		t.Errorf("%d requests after a day: %v", left, err)
	}
}

// The database the live server has today opens, keeps its singers, and takes email.
func TestMigrateAddsSignInEmail(t *testing.T) {
	ctx := context.Background()
	path := filepath.Join(t.TempDir(), "v2.db")
	db, err := sql.Open("sqlite", "file:"+path)
	if err != nil {
		t.Fatal(err)
	}
	for _, q := range []string{
		`CREATE TABLE users (id TEXT PRIMARY KEY, apple_sub TEXT UNIQUE, email TEXT, display_name TEXT, created_at INTEGER NOT NULL)`,
		`INSERT INTO users VALUES ('u1', 'sub', 'a@example.com', 'Sam', 0)`,
	} {
		if _, err := db.Exec(q); err != nil {
			t.Fatal(err)
		}
	}
	db.Close()
	for range 2 { // the second time there is nothing to do
		s, err := Open(ctx, path)
		if err != nil {
			t.Fatal(err)
		}
		if u, err := s.UserForApple(ctx, "sub", ""); err != nil || u != "u1" {
			t.Errorf("the singer from before: %q %v", u, err)
		}
		request, code := ask(t, s, "a@example.com", "1.1.1.1")
		if u, err := s.TakeEmailCode(ctx, request, code); err != nil || u == "u1" {
			t.Errorf("email sign-in: %q %v", u, err)
		}
		if _, err := s.db.Exec(`INSERT INTO users (id, sign_in_email, created_at) VALUES ('u2', 'a@example.com', 0)`); err == nil {
			t.Error("two accounts can have one sign-in address")
		}
		s.Close()
	}
}
