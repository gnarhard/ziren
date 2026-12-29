// Package server puts the API, the OAuth server and the MCP server on one
// mux, with the limits and headers every response gets.
package server

import (
	"context"
	"log/slog"
	"net/http"
	"runtime/debug"
	"time"

	"github.com/gnarhard/ziren/web/internal/api"
	"github.com/gnarhard/ziren/web/internal/contract"
	"github.com/gnarhard/ziren/web/internal/mcpserver"
	"github.com/gnarhard/ziren/web/internal/r2"
	"github.com/gnarhard/ziren/web/internal/store"
)

// Config is everything the server needs.
type Config struct {
	BaseURL  string // public origin, such as https://ziren.gnarhard.com
	Store    *store.Store
	Apple    api.Verifier
	Grants   api.AppleGrants // nil: deleting an account doesn't tell Apple
	Bucket   *r2.Bucket
	Seed     contract.Seed
	Log      *slog.Logger
	DevLogin bool
	// IPHeaders name the headers that carry the visitor's address, first
	// match wins. Empty means Fly-Client-IP.
	IPHeaders []string
	// SupportEmail is the contact on /privacy and /support. Empty points to
	// the App Store page instead.
	SupportEmail string
	// Mail sends sign-in emails. Without it, email sign-in answers 503.
	Mail api.Mailer
	// ReviewEmail signs in with ReviewCode instead of an email.
	ReviewEmail, ReviewCode string
	// Alert reaches the owner. May be nil.
	Alert func(ctx context.Context, subject, text string) error
}

// New returns the whole HTTP handler.
func New(c Config) http.Handler {
	mux := http.NewServeMux()
	oauth := mcpserver.NewOAuth(c.BaseURL, c.Store, c.Log)
	if len(c.IPHeaders) > 0 {
		oauth.IPHeaders = c.IPHeaders
	}
	oauth.Routes(mux)
	email := &api.EmailSignIn{Base: c.BaseURL, Mail: c.Mail, ReviewEmail: c.ReviewEmail, ReviewCode: c.ReviewCode, IP: oauth.ClientIP, Alert: c.Alert}
	(&api.API{Store: c.Store, Apple: c.Apple, Grants: c.Grants, Bucket: c.Bucket, Seed: c.Seed, Log: c.Log, Email: email, DevLogin: c.DevLogin}).Routes(mux)
	signInRoutes(mux)
	mcp := (&mcpserver.Server{Store: c.Store, Seed: c.Seed, Log: c.Log}).Handler()
	mux.Handle("/mcp", oauth.Protect(mcp))
	homeRoutes(mux, c.BaseURL, c.Seed)
	mux.HandleFunc("GET /privacy", sitePage("privacy", c.SupportEmail))
	mux.HandleFunc("GET /support", sitePage("support", c.SupportEmail))
	mux.HandleFunc("GET /moderation", moderationForm(c.Store, c.Log))
	mux.HandleFunc("POST /moderation", moderate(c.Store, c.Log))
	mux.HandleFunc("/", func(w http.ResponseWriter, _ *http.Request) {
		api.Error(w, http.StatusNotFound, "not_found", "There is nothing here.")
	})
	return logged(c.Log, secure(mux))
}

func secure(h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Referrer-Policy", "no-referrer")
		w.Header().Set("Strict-Transport-Security", "max-age=31536000")
		h.ServeHTTP(w, r)
	})
}

type recorder struct {
	http.ResponseWriter
	status int
}

func (r *recorder) WriteHeader(s int) { r.status = s; r.ResponseWriter.WriteHeader(s) }
func (r *recorder) Flush() {
	if f, ok := r.ResponseWriter.(http.Flusher); ok {
		f.Flush()
	}
}
func (r *recorder) Unwrap() http.ResponseWriter { return r.ResponseWriter }

func logged(log *slog.Logger, h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		rec := &recorder{ResponseWriter: w, status: http.StatusOK}
		defer func() {
			if p := recover(); p != nil {
				log.Error("panic", "path", r.URL.Path, "panic", p, "stack", string(debug.Stack()))
				api.Error(rec, http.StatusInternalServerError, "server_error", "Something went wrong on the server.")
			}
			if r.URL.Path != "/healthz" {
				log.Info("http", "method", r.Method, "path", r.URL.Path, "status", rec.status, "ms", time.Since(start).Milliseconds())
			}
		}()
		h.ServeHTTP(rec, r)
	})
}
