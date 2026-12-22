package server

import (
	"crypto/sha256"
	"crypto/subtle"
	"errors"
	"html/template"
	"log/slog"
	"net/http"

	"github.com/gnarhard/ziren/web/internal/store"
)

var moderationPage = template.Must(template.Must(sitePages.Clone()).New("moderation").Parse(`{{template "top" "Ziren moderation"}}
<h1>Moderation</h1>
{{range .}}<h2>{{if .PackID}}{{or .Pack.Name "Deleted pack"}}{{else}}Everything by this singer{{end}}</h2>
<p>By {{with .Pack.OwnerName}}{{.}}{{else}}a singer with no name{{end}}.
{{if .Hidden}}<b>Kept out of Discover.</b>{{else if and .PackID (not .Shared)}}Not shared any more.{{end}}
{{range .Reports}}<br>{{.Count}} × {{.Reason}}, last {{.Last.Format "Jan 2, 15:04"}} UTC{{end}}</p>
{{if .PackID}}<details><summary>What it says</summary><ul>
{{range .Pack.Routines}}<li><b>{{.Name}}</b>{{with .Description}}: {{.}}{{end}}</li>{{end}}
{{range .Pack.Exercises}}<li>{{.Name}}. Cue: “{{.Cue.Text}}”{{with .Instructions}} Text: {{.Text}}{{end}}</li>{{end}}
</ul></details>{{end}}
<form method="post">
<input type="hidden" name="user" value="{{.UserID}}"><input type="hidden" name="pack" value="{{.PackID}}">
{{if .Hidden}}<button name="do" value="allow">Allow in Discover again</button>
{{else}}<button name="do" value="allow">Keep it, clear reports</button>
<button name="do" value="hide">Take down</button>{{end}}
{{if .PackID}}<button name="do" value="hide-singer">Take down everything by this singer</button>{{end}}
</form>
{{else}}<p>Nothing is reported or taken down.</p>{{end}}
</html>`))

// moderation is the page where the owner acts on reported packs. The browser
// asks for the key as a password; any user name works.
func moderation(s *store.Store, key string, log *slog.Logger) http.Handler {
	want := sha256.Sum256([]byte(key))
	page := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, pass, _ := r.BasicAuth()
		got := sha256.Sum256([]byte(pass))
		if subtle.ConstantTimeCompare(got[:], want[:]) != 1 {
			w.Header().Set("WWW-Authenticate", `Basic realm="Ziren moderation", charset="UTF-8"`)
			http.Error(w, "Enter the moderation key as the password.", http.StatusUnauthorized)
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'")
		switch r.Method {
		case http.MethodGet, http.MethodHead:
			list, err := s.Moderation(r.Context())
			if err != nil {
				log.Error("moderation: list", "err", err)
				http.Error(w, "The list didn't load. Try again.", http.StatusInternalServerError)
				return
			}
			w.Header().Set("Content-Type", "text/html; charset=utf-8")
			if err := moderationPage.Execute(w, list); err != nil {
				log.Error("moderation: page", "err", err)
			}
		case http.MethodPost:
			r.Body = http.MaxBytesReader(w, r.Body, 4096)
			user, pack, do := r.PostFormValue("user"), r.PostFormValue("pack"), r.PostFormValue("do")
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
			// ErrNotFound: the singer deleted their account meanwhile.
			if err != nil && !errors.Is(err, store.ErrNotFound) {
				log.Error("moderation: "+do, "err", err)
				http.Error(w, "That didn't work. Go back and try again.", http.StatusInternalServerError)
				return
			}
			log.Info("moderation", "do", do)
			http.Redirect(w, r, "/moderation", http.StatusSeeOther)
		default:
			w.Header().Set("Allow", "GET, HEAD, POST")
			http.Error(w, "Not allowed.", http.StatusMethodNotAllowed)
		}
	})
	// The browser sends the key by itself once typed, so refuse posts that
	// come from other sites.
	return http.NewCrossOriginProtection().Handler(page)
}
