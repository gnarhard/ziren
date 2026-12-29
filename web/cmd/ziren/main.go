// Command ziren runs Ziren's server on its own, for development. In
// production it runs inside the gnarhard server, which mounts package
// github.com/gnarhard/ziren/web/ziren on ziren.gnarhard.com.
package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"github.com/gnarhard/ziren/web/ziren"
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

	port := env("PORT", "8080")
	base := env("BASE_URL", "http://localhost:"+port)
	var audiences []string
	if v := os.Getenv("APPLE_AUDIENCES"); v != "" {
		audiences = strings.Split(v, ",")
	}
	dev := os.Getenv("ZIREN_DEV_LOGIN") == "1"
	var sendMail func(ctx context.Context, to, subject, text, html string) error
	if dev {
		sendMail = func(_ context.Context, to, subject, text, _ string) error {
			fmt.Printf("\n--- email to %s: %s\n%s---\n\n", to, subject, text)
			return nil
		}
	}
	s, err := ziren.Open(ctx, ziren.Options{
		BaseURL:           base,
		DatabasePath:      env("DATABASE_PATH", "ziren.db"),
		AppleAudiences:    audiences,
		AppleTeamID:       os.Getenv("APPLE_TEAM_ID"),
		AppleKeyID:        os.Getenv("APPLE_KEY_ID"),
		ApplePrivateKey:   os.Getenv("APPLE_PRIVATE_KEY"),
		R2AccountID:       os.Getenv("R2_ACCOUNT_ID"),
		R2Bucket:          os.Getenv("R2_BUCKET"),
		R2AccessKeyID:     os.Getenv("R2_ACCESS_KEY_ID"),
		R2SecretAccessKey: os.Getenv("R2_SECRET_ACCESS_KEY"),
		R2Endpoint:        os.Getenv("R2_ENDPOINT"),
		SupportEmail:      os.Getenv("SUPPORT_EMAIL"),
		Mail:              sendMail,
		DevLogin:          dev,
		Log:               log,
	})
	if err != nil {
		return err
	}
	defer s.Close()

	srv := &http.Server{
		Addr:              ":" + port,
		Handler:           s.Handler(),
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
