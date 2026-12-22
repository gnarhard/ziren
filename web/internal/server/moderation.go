package server

import (
	"context"
	"errors"
	"fmt"
	"html/template"
	"log/slog"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/gnarhard/ziren/web/internal/store"
)

// Reported packs reach the owner as a message with a private link per pack.
// The link only opens a page; its buttons act, so a mail scanner that opens
// links changes nothing.

var moderationPage = template.Must(template.Must(sitePages.Clone()).New("moderation").Parse(`{{template "top" "Ziren moderation"}}
<h1>{{or .Pack.Name "Deleted pack"}}</h1>
<p>By {{with .Pack.OwnerName}}{{.}}{{else}}a singer with no name{{end}}.</p>
<p><b>{{if .SingerHidden}}Everything by this singer is kept out of Discover.{{else if .Hidden}}This pack is kept out of Discover.{{else if .Shared}}This pack is allowed in Discover.{{else}}This pack isn't shared any more.{{end}}</b></p>
{{with .Reports}}<ul>{{range .}}<li>{{.Count}} × {{.Reason}}, last {{.Last.Format "Jan 2, 15:04"}} UTC</li>{{end}}</ul>{{else}}<p>No open reports.</p>{{end}}
<form method="post">
<input type="hidden" name="t" value="{{.Token}}">
{{if or .Hidden .SingerHidden}}<p><button name="do" value="allow">Allow in Discover again</button></p>
{{else}}<p><button name="do" value="hide">Take this pack down</button></p>
{{if .Reports}}<p><button name="do" value="allow">Keep it and clear the reports</button></p>{{end}}{{end}}
{{if not .SingerHidden}}<p><button name="do" value="hide-singer">Take down everything by this singer</button></p>{{end}}
</form>
<h2>What it says</h2>
<ul>
{{range .Pack.Routines}}<li><b>{{.Name}}</b>{{with .Description}}: {{.}}{{end}}</li>{{end}}
{{range .Pack.Exercises}}<li>{{.Name}}. Cue: “{{.Cue.Text}}”{{with .Instructions}} Text: {{.Text}}{{end}}</li>{{end}}
</ul>
</html>`))

const badLink = "This link doesn't work. Use the one in the email, or the singer has deleted their account."

func moderationForm(s *store.Store, log *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Robots-Tag", "noindex")
		w.Header().Set("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'")
		token := r.URL.Query().Get("t")
		user, pack, ok := s.OpenModerationToken(token)
		if !ok {
			http.Error(w, badLink, http.StatusNotFound)
			return
		}
		m, err := s.Moderated(r.Context(), user, pack)
		if errors.Is(err, store.ErrNotFound) {
			http.Error(w, badLink, http.StatusNotFound)
			return
		}
		if err != nil {
			log.Error("moderation: read", "err", err)
			http.Error(w, "The pack didn't load. Try again.", http.StatusInternalServerError)
			return
		}
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		moderationPage.Execute(w, struct {
			store.Moderated
			Token string
		}{m, token})
	}
}

func moderate(s *store.Store, log *slog.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		r.Body = http.MaxBytesReader(w, r.Body, 4096)
		token, do := r.PostFormValue("t"), r.PostFormValue("do")
		user, pack, ok := s.OpenModerationToken(token)
		if !ok {
			http.Error(w, badLink, http.StatusNotFound)
			return
		}
		var err error
		switch do {
		case "allow":
			err = s.AllowInDiscover(r.Context(), user, pack)
		case "hide":
			err = s.HideFromDiscover(r.Context(), user, pack)
		case "hide-singer":
			err = s.HideFromDiscover(r.Context(), user, "")
		default:
			http.Error(w, "Unknown action.", http.StatusBadRequest)
			return
		}
		if err != nil && !errors.Is(err, store.ErrNotFound) {
			log.Error("moderation: act", "do", do, "err", err)
			http.Error(w, "That didn't work. Go back and try again.", http.StatusInternalServerError)
			return
		}
		log.Info("moderation", "do", do)
		http.Redirect(w, r, moderationPath(token), http.StatusSeeOther)
	}
}

func moderationPath(token string) string { return "/moderation?t=" + url.QueryEscape(token) }

const (
	alertCheck = time.Minute
	alertGap   = 15 * time.Minute
)

// SendAlerts tells the owner about reported packs until ctx ends: within a
// minute of the first report, then at most every 15 minutes, so a flood of
// reports is a few messages. What can't be sent is tried again.
func SendAlerts(ctx context.Context, s *store.Store, baseURL string, send func(ctx context.Context, subject, text string) error, log *slog.Logger) {
	t := time.NewTicker(alertCheck)
	defer t.Stop()
	var last time.Time
	for {
		if last.IsZero() || time.Since(last) >= alertGap {
			tried, err := sendAlert(ctx, s, baseURL, send)
			if err != nil && ctx.Err() == nil {
				log.Error("the alert about reported packs wasn't sent; trying again", "err", err)
			}
			if tried {
				last = time.Now()
			}
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

// sendAlert sends one message about every pack that is due, and reports
// whether there was one.
func sendAlert(ctx context.Context, s *store.Store, baseURL string, send func(ctx context.Context, subject, text string) error) (bool, error) {
	at := s.Now()
	due, err := s.DueAlerts(ctx)
	if err != nil || len(due) == 0 {
		return false, err
	}
	subject := "Ziren: a shared pack was reported"
	if len(due) > 1 {
		subject = fmt.Sprintf("Ziren: %d shared packs were reported", len(due))
	}
	sctx, cancel := context.WithTimeout(ctx, time.Minute)
	defer cancel()
	if err := send(sctx, subject, alertText(s, baseURL, due)); err != nil {
		return true, err
	}
	return true, s.Alerted(ctx, due, at)
}

func alertText(s *store.Store, baseURL string, due []store.Moderated) string {
	var b strings.Builder
	for _, m := range due {
		name, by := m.Pack.Name, "a singer with no name"
		if name == "" {
			name = "Deleted pack"
		}
		if m.Pack.OwnerName != nil {
			by = *m.Pack.OwnerName
		}
		fmt.Fprintf(&b, "%s, by %s\n", name, by)
		for _, r := range m.Reports {
			fmt.Fprintf(&b, "Reported as %s: %d\n", r.Reason, r.Count)
		}
		fmt.Fprintf(&b, "\nKeep it or take it down:\n%s%s\n\nWhat it says:\n", baseURL, moderationPath(s.ModerationToken(m.UserID, m.PackID)))
		for _, r := range m.Pack.Routines {
			fmt.Fprintf(&b, "- %s", r.Name)
			if r.Description != nil {
				fmt.Fprintf(&b, ": %s", *r.Description)
			}
			b.WriteString("\n")
		}
		for _, e := range m.Pack.Exercises {
			fmt.Fprintf(&b, "- %s. Cue: %s", e.Name, e.Cue.Text)
			if e.Instructions != nil {
				fmt.Fprintf(&b, " Text: %s", e.Instructions.Text)
			}
			b.WriteString("\n")
		}
		b.WriteString("\n\n")
	}
	b.WriteString("The words above were written by the pack's singer. Don't forward this email: anyone with a link can use it.\n")
	return b.String()
}
