package server

import (
	"bytes"
	"crypto/sha256"
	"encoding/base64"
	"fmt"
	"html/template"
	"net/http"
)

// The link in a sign-in email. An iPhone with Ziren opens it in the app and
// never loads this page. Anywhere else, the page shows the code, which comes
// after "#" in the address, so the server never sees it. Loading the page
// uses nothing up: mail scanners open links too.

const signInScript = `const code = location.hash.slice(1);
if (/^\d{6}$/.test(code)) {
  document.getElementById("code").textContent = code;
  document.getElementById("open").href = "ziren://signin/" + code;
  document.getElementById("found").hidden = false;
  document.getElementById("missing").hidden = true;
}`

var signInPage = template.Must(template.Must(sitePages.Clone()).New("signin").Parse(`{{template "top" "Sign in to Ziren"}}
<style>
#open { display: inline-block; margin: 1rem 0; padding: .875rem 1.75rem; border-radius: .875rem; background: #1A1612; color: #F4EAD8; font-weight: 700; text-decoration: none }
#code { font-size: 2.25rem; font-weight: 700; letter-spacing: .25rem }
</style>
<h1>Sign in to Ziren</h1>
<div id="found" hidden>
<p>On the iPhone where you asked for the email:</p>
<p><a id="open">Open Ziren</a></p>
<p>Or type this code in Ziren, under Settings, Account:</p>
<p id="code"></p>
</div>
<p id="missing">Type the six-digit code from the email in Ziren, under Settings, Account.</p>
<script>{{.}}</script>
</html>`))

// appID is the app that opens our sign-in links: team, then bundle ID.
const appID = "434U4RYP38.com.gnarhard.ziren"

func signInRoutes(mux *http.ServeMux) {
	var page bytes.Buffer
	if err := signInPage.ExecuteTemplate(&page, "signin", template.JS(signInScript)); err != nil {
		panic(fmt.Sprintf("sign-in page: %v", err)) // a broken template; the tests catch it
	}
	sum := sha256.Sum256([]byte(signInScript))
	csp := "default-src 'none'; font-src 'self'; style-src 'unsafe-inline'; script-src 'sha256-" + base64.StdEncoding.EncodeToString(sum[:]) +
		"'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
	mux.HandleFunc("GET /signin", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("Cache-Control", "no-store, no-transform")
		w.Header().Set("X-Robots-Tag", "noindex")
		w.Header().Set("Content-Security-Policy", csp)
		w.Write(page.Bytes())
	})
	// Apple reads this when the app is installed. Only /signin opens the app.
	links := []byte(`{"applinks":{"details":[{"appIDs":["` + appID + `"],"components":[{"/":"/signin"}]}]}}` + "\n")
	mux.HandleFunc("GET /.well-known/apple-app-site-association", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "public, max-age=3600")
		w.Write(links)
	})
}
