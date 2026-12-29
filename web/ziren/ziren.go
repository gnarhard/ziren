// Package ziren is Ziren's server as a library: the app's sync API, the
// OAuth server and the MCP server Claude builds routines through, as one
// http.Handler. cmd/ziren runs it on its own; another Go server can mount it
// on a hostname of its own.
package ziren

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/gnarhard/ziren/contract"
	"github.com/gnarhard/ziren/web/internal/api"
	"github.com/gnarhard/ziren/web/internal/auth"
	seedfiles "github.com/gnarhard/ziren/web/internal/contract"
	"github.com/gnarhard/ziren/web/internal/r2"
	"github.com/gnarhard/ziren/web/internal/server"
	"github.com/gnarhard/ziren/web/internal/store"
)

// Options configure a Server. BaseURL and DatabasePath are required.
type Options struct {
	// BaseURL is the public origin, such as https://ziren.gnarhard.com. It
	// is also the OAuth issuer, so it must match what Claude connects to.
	BaseURL string
	// DatabasePath is the SQLite file. Ziren owns it; share it with nothing.
	DatabasePath string
	// AppleAudiences are the bundle IDs Sign in with Apple tokens may be
	// for. Empty means com.gnarhard.ziren.
	AppleAudiences []string
	// AppleTeamID, AppleKeyID and ApplePrivateKey (the text of the .p8 file)
	// are a Sign in with Apple key for the first audience. With it, deleting
	// an account also ends its link with Apple. Without it, only that step is
	// skipped.
	AppleTeamID, AppleKeyID, ApplePrivateKey string
	// R2 holds recorded cues. Without credentials, uploads answer 503 and
	// everything else works.
	R2AccountID, R2Bucket, R2AccessKeyID, R2SecretAccessKey, R2Endpoint string
	// IPHeaders name the headers that carry the visitor's address, set by
	// the proxies in front, first match wins. CF-Connecting-IP counts only on
	// requests from Cloudflare's own addresses. Empty means Fly-Client-IP.
	IPHeaders []string
	// SupportEmail is the contact address on /privacy and /support, the pages
	// the App Store listing links to. Empty points to the App Store page.
	SupportEmail string
	// Alert sends the owner a plain-text message when shared packs are
	// reported. It has links that act on the packs, so send it only to the
	// owner and don't log it. If it fails, it is called again later. Nil
	// means nobody hears about reports.
	Alert func(ctx context.Context, subject, text string) error
	// Mail sends a singer the email they sign in with, as plain text with an
	// HTML version beside it. It holds a code, so don't log it. Nil means
	// singers can only sign in with Apple.
	Mail func(ctx context.Context, to, subject, text, html string) error
	// ReviewEmail and ReviewCode are App Review's account: that address signs
	// in with that code, and no email is sent. Keep both secret. Empty turns
	// it off.
	ReviewEmail, ReviewCode string
	// DevLogin adds POST /api/v1/auth/dev, which signs anyone in as a test
	// singer. Never in production.
	DevLogin bool
	Log      *slog.Logger
}

// Server is an open Ziren server.
type Server struct {
	handler http.Handler
	db      *store.Store
	stop    context.CancelFunc
	done    chan struct{}
}

// Open opens the database and starts the daily purge of records deleted
// more than 30 days ago and of what deleted accounts leave behind (files, and
// Apple tokens to revoke), and the alerts about reported packs. Close stops them.
func Open(ctx context.Context, o Options) (*Server, error) {
	if o.BaseURL == "" || o.DatabasePath == "" {
		return nil, errors.New("ziren: BaseURL and DatabasePath are required")
	}
	log := o.Log
	if log == nil {
		log = slog.Default()
	}
	seed, err := seedfiles.LoadSeedFS(contract.Files)
	if err != nil {
		return nil, err
	}
	db, err := store.Open(ctx, o.DatabasePath)
	if err != nil {
		return nil, err
	}
	bucket := &r2.Bucket{
		AccountID:       o.R2AccountID,
		Name:            o.R2Bucket,
		AccessKeyID:     o.R2AccessKeyID,
		SecretAccessKey: o.R2SecretAccessKey,
		Endpoint:        o.R2Endpoint,
	}
	if bucket.Name == "" {
		bucket.Name = "ziren-audio"
	}
	if !bucket.Configured() {
		log.Warn("ziren: R2 is not set up, so recorded cues will not sync")
	}
	if o.Alert == nil {
		log.Warn("ziren: no Alert, so nobody hears about reported packs")
	}
	if o.Mail == nil {
		log.Warn("ziren: no Mail, so nobody can sign in by email")
	}
	if o.DevLogin {
		log.Warn("ziren: dev login is on, so anyone can sign in as the test singer")
	}
	audiences := o.AppleAudiences
	if len(audiences) == 0 {
		audiences = []string{"com.gnarhard.ziren"}
	}
	var grants api.AppleGrants
	if o.ApplePrivateKey == "" {
		log.Warn("ziren: no Apple key, so deleting an account does not tell Apple")
	} else if g, err := auth.NewAppleGrants(audiences[0], o.AppleTeamID, o.AppleKeyID, o.ApplePrivateKey); err != nil {
		log.Error("ziren: the Apple key does not work, so deleting an account does not tell Apple", "err", err)
	} else {
		grants = g
	}
	h := server.New(server.Config{
		BaseURL:      strings.TrimRight(o.BaseURL, "/"),
		Store:        db,
		Apple:        auth.NewApple(audiences...),
		Grants:       grants,
		Bucket:       bucket,
		Seed:         seed,
		Log:          log,
		DevLogin:     o.DevLogin,
		IPHeaders:    o.IPHeaders,
		SupportEmail: o.SupportEmail,
		Mail:         o.Mail,
		ReviewEmail:  o.ReviewEmail,
		ReviewCode:   o.ReviewCode,
		Alert:        o.Alert,
	})
	pctx, stop := context.WithCancel(context.WithoutCancel(ctx))
	s := &Server{handler: h, db: db, stop: stop, done: make(chan struct{})}
	var jobs sync.WaitGroup
	jobs.Go(func() { s.purge(pctx, bucket, grants, log) })
	if o.Alert != nil {
		jobs.Go(func() {
			server.SendAlerts(pctx, db, strings.TrimRight(o.BaseURL, "/"), o.Alert, log)
		})
	}
	go func() {
		jobs.Wait()
		close(s.done)
	}()
	return s, nil
}

// Handler serves every Ziren route. Mount it at the root of its own
// hostname: the OAuth metadata lives under /.well-known.
func (s *Server) Handler() http.Handler { return s.handler }

// Close stops the background work and closes the database. Shut the HTTP
// server down first.
func (s *Server) Close() error {
	s.stop()
	<-s.done
	return s.db.Close()
}

func (s *Server) purge(ctx context.Context, bucket *r2.Bucket, grants api.AppleGrants, log *slog.Logger) {
	t := time.NewTicker(24 * time.Hour)
	defer t.Stop()
	for {
		if n, err := s.db.PurgeDeleted(ctx); err != nil && ctx.Err() == nil {
			log.Error("ziren: purge", "err", err)
		} else if n > 0 {
			log.Info("ziren: purged deleted records", "count", n)
		}
		api.SweepApple(ctx, s.db, grants, log)
		api.SweepFiles(ctx, s.db, bucket, log)
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}
