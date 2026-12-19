// Command siren is Siren's server: the app's sync API and the MCP server
// Claude builds routines through.
package main

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"github.com/gnarhard/siren/web/internal/auth"
	"github.com/gnarhard/siren/web/internal/contract"
	"github.com/gnarhard/siren/web/internal/r2"
	"github.com/gnarhard/siren/web/internal/server"
	"github.com/gnarhard/siren/web/internal/store"
)

func env(name, fallback string) string {
	if v := os.Getenv(name); v != "" {
		return v
	}
	return fallback
}

func main() {
	log := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	if err := run(log); err != nil {
		log.Error("stopped", "err", err)
		os.Exit(1)
	}
}

func run(log *slog.Logger) error {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	seed, err := contract.LoadSeed(env("CONTRACT_DIR", "../contract"))
	if err != nil {
		return err
	}
	db, err := store.Open(ctx, env("DATABASE_PATH", "siren.db"))
	if err != nil {
		return err
	}
	defer db.Close()

	bucket := &r2.Bucket{
		AccountID:       os.Getenv("R2_ACCOUNT_ID"),
		Name:            env("R2_BUCKET", "siren-audio"),
		AccessKeyID:     os.Getenv("R2_ACCESS_KEY_ID"),
		SecretAccessKey: os.Getenv("R2_SECRET_ACCESS_KEY"),
		Endpoint:        os.Getenv("R2_ENDPOINT"),
	}
	if !bucket.Configured() {
		log.Warn("R2 is not set up: recorded cues will not sync")
	}
	dev := os.Getenv("SIREN_DEV_LOGIN") == "1"
	if dev {
		log.Warn("dev login is on: anyone can sign in as the test singer")
	}
	port := env("PORT", "8080")
	base := env("BASE_URL", "http://localhost:"+port)

	go purge(ctx, db, log)

	srv := &http.Server{
		Addr: ":" + port,
		Handler: server.New(server.Config{
			BaseURL:  base,
			Store:    db,
			Apple:    auth.NewApple(strings.Split(env("APPLE_AUDIENCES", "com.gnarhard.siren"), ",")...),
			Bucket:   bucket,
			Seed:     seed,
			Log:      log,
			DevLogin: dev,
		}),
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       30 * time.Second,
		WriteTimeout:      60 * time.Second,
		IdleTimeout:       2 * time.Minute,
	}
	errs := make(chan error, 1)
	go func() { errs <- srv.ListenAndServe() }()
	log.Info("listening", "addr", srv.Addr, "base", base)
	select {
	case err := <-errs:
		return err
	case <-ctx.Done():
	}
	shutdown, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := srv.Shutdown(shutdown); err != nil && !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}

// purge drops records deleted more than 30 days ago, once a day.
func purge(ctx context.Context, db *store.Store, log *slog.Logger) {
	t := time.NewTicker(24 * time.Hour)
	defer t.Stop()
	for {
		if n, err := db.PurgeDeleted(ctx); err != nil {
			log.Error("purge", "err", err)
		} else if n > 0 {
			log.Info("purged deleted records", "count", n)
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}
