// Package siren is Siren's server as a library: the app's sync API, the
// OAuth server and the MCP server Claude builds routines through, as one
// http.Handler. cmd/siren runs it on its own; another Go server can mount it
// on a hostname of its own.
package siren

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"github.com/gnarhard/siren/contract"
	"github.com/gnarhard/siren/web/internal/auth"
	seedfiles "github.com/gnarhard/siren/web/internal/contract"
	"github.com/gnarhard/siren/web/internal/r2"
	"github.com/gnarhard/siren/web/internal/server"
	"github.com/gnarhard/siren/web/internal/store"
)

// Options configure a Server. BaseURL and DatabasePath are required.
type Options struct {
	// BaseURL is the public origin, such as https://siren.gnarhard.com. It
	// is also the OAuth issuer, so it must match what Claude connects to.
	BaseURL string
	// DatabasePath is the SQLite file. Siren owns it; share it with nothing.
	DatabasePath string
	// AppleAudiences are the bundle IDs Sign in with Apple tokens may be
	// for. Empty means com.gnarhard.siren.
	AppleAudiences []string
	// R2 holds recorded cues. Without credentials, uploads answer 503 and
	// everything else works.
	R2AccountID, R2Bucket, R2AccessKeyID, R2SecretAccessKey, R2Endpoint string
	// IPHeaders name the headers that carry the visitor's address, set by
	// the proxies in front, first match wins. Empty means Fly-Client-IP.
	IPHeaders []string
	// DevLogin adds POST /api/v1/auth/dev, which signs anyone in as a test
	// singer. Never in production.
	DevLogin bool
	Log      *slog.Logger
}

// Server is an open Siren server.
type Server struct {
	handler http.Handler
	db      *store.Store
	stop    context.CancelFunc
	done    chan struct{}
}

// Open opens the database and starts the daily purge of records deleted
// more than 30 days ago. Close stops both.
func Open(ctx context.Context, o Options) (*Server, error) {
	if o.BaseURL == "" || o.DatabasePath == "" {
		return nil, errors.New("siren: BaseURL and DatabasePath are required")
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
		bucket.Name = "siren-audio"
	}
	if !bucket.Configured() {
		log.Warn("siren: R2 is not set up, so recorded cues will not sync")
	}
	if o.DevLogin {
		log.Warn("siren: dev login is on, so anyone can sign in as the test singer")
	}
	audiences := o.AppleAudiences
	if len(audiences) == 0 {
		audiences = []string{"com.gnarhard.siren"}
	}
	h := server.New(server.Config{
		BaseURL:   strings.TrimRight(o.BaseURL, "/"),
		Store:     db,
		Apple:     auth.NewApple(audiences...),
		Bucket:    bucket,
		Seed:      seed,
		Log:       log,
		DevLogin:  o.DevLogin,
		IPHeaders: o.IPHeaders,
	})
	pctx, stop := context.WithCancel(context.WithoutCancel(ctx))
	s := &Server{handler: h, db: db, stop: stop, done: make(chan struct{})}
	go s.purge(pctx, log)
	return s, nil
}

// Handler serves every Siren route. Mount it at the root of its own
// hostname: the OAuth metadata lives under /.well-known.
func (s *Server) Handler() http.Handler { return s.handler }

// Close stops the purge and closes the database. Shut the HTTP server down
// first.
func (s *Server) Close() error {
	s.stop()
	<-s.done
	return s.db.Close()
}

func (s *Server) purge(ctx context.Context, log *slog.Logger) {
	defer close(s.done)
	t := time.NewTicker(24 * time.Hour)
	defer t.Stop()
	for {
		if n, err := s.db.PurgeDeleted(ctx); err != nil && ctx.Err() == nil {
			log.Error("siren: purge", "err", err)
		} else if n > 0 {
			log.Info("siren: purged deleted records", "count", n)
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}
