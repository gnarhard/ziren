package server

import (
	"bytes"
	"crypto/sha256"
	"embed"
	"encoding/json"
	"fmt"
	"html/template"
	"math"
	"net/http"
	"path"
	"slices"
	"strings"

	"github.com/gnarhard/ziren/web/internal/contract"
)

// appStoreURL is the app's App Store page. Empty until the app is out; then
// set it to https://apps.apple.com/app/id6849450765.
const appStoreURL = ""

const homeSummary = "Ziren is a free, hands-free vocal warm up app for iPhone. It says what to sing, plays the piano, and moves up and down your range from start to finish."

var assetTypes = map[string]string{".jpg": "image/jpeg", ".png": "image/png", ".svg": "image/svg+xml",
	".woff2": "font/woff2", ".js": "text/javascript; charset=utf-8"}

//go:embed assets
var assets embed.FS

//go:embed home.html
var homeHTML string

type homeRoutine struct {
	Name, Description string
	Minutes           int
	Steps             []contract.Exercise
	Frieze            frieze
}

// homeDemo is the exercise the hero plays.
type homeDemo struct {
	Name   string
	Frieze frieze
	Song   string // demoSong as JSON, for home.js
}

type demoSong struct {
	Cue   string     `json:"cue"`
	Tempo float64    `json:"tempo"`
	Beats float64    `json:"beats"`
	Keys  []string   `json:"keys"`
	Notes []demoNote `json:"notes"`
}

// demoNote is one sound, and where it sits on the frieze in percent.
type demoNote struct {
	Start   float64 `json:"start"`
	Beats   float64 `json:"beats"`
	MIDI    int     `json:"midi"`
	Key     int     `json:"key"`
	Prelude bool    `json:"prelude,omitempty"`
	X       float64 `json:"x"`
	Y       float64 `json:"y"`
}

type homeFAQ struct{ Q, A string }

// The answers people and AI assistants look for. Keep them true and able to
// stand on their own, because they get quoted without the page around them.
var homeFAQs = []homeFAQ{
	{"What is Ziren?", homeSummary + " Singers use it to warm up before a gig, a rehearsal, or a lesson, and to train their voice."},
	{"What makes Ziren different from other vocal warm up apps?", "Ziren plays a whole routine without a touch: one exercise leads into the next, with a spoken cue before each. You can change every routine, build exercises note by note, record your own cues, and ask Claude to make a routine for you. Ziren does not score your singing or show your pitch while you sing."},
	{"Can I warm up my voice in the car?", "Yes. Start a routine before you drive, or say “Hey Siri, warm up with Ziren”. It plays to the end by itself, and it needs no signal once the routine is on your phone."},
	{"How long does a vocal warm up take?", "Ziren comes with routines of about 5, 10, and 20 minutes, and you can build one of any length."},
	{"What can I sing when my voice is tired?", "Ziren has a five-minute routine called Tired voice: hums, lip rolls, and easy slides in the middle of the range, with no belting and no high notes. If singing hurts, stop and see a doctor or a voice specialist."},
	{"Does Ziren fit my vocal range?", "Yes. Set your lowest and highest note, or sing them, and Ziren finds them. You can also set where each exercise starts and ends."},
	{"Can AI make a vocal warm up for me?", "Yes. Connect Claude in Ziren's settings, and ask, for example, for a 10-minute warm up before a rock gig. Claude builds the routine inside your range, and it shows up on your phone."},
	{"Does Ziren work offline?", "Yes. Once a routine is on your phone, it plays with no signal."},
	{"Is Ziren free?", "Yes. Ziren is free and has no ads. You don't need an account. Signing in, with Apple or your email, backs up your routines and keeps your devices in step."},
	{"Which phones does Ziren work on?", "iPhones with iOS 18 or later. There is no Android version."},
}

var homePage = template.Must(template.Must(sitePages.Clone()).Parse(homeHTML))

func homeRoutines(seed contract.Seed) []homeRoutine {
	exercises := map[string]contract.Exercise{}
	for _, e := range seed.Library.Exercises {
		exercises[e.ID] = e
	}
	var out []homeRoutine
	for _, r := range seed.Library.Routines {
		h := homeRoutine{Name: r.Name}
		if r.Description != nil {
			h.Description = *r.Description
		}
		if r.TargetMinutes != nil {
			h.Minutes = int(math.Round(*r.TargetMinutes/5)) * 5
		}
		var figures []figure
		for _, s := range r.Steps {
			e, ok := exercises[s.ExerciseID]
			if !ok || e.Pattern == nil {
				continue
			}
			h.Steps = append(h.Steps, e)
			figures = append(figures, figure{pattern: *e.Pattern, siren: e.Category == "siren"})
		}
		h.Frieze, _ = drawFrieze("The shapes of the exercises in "+r.Name, figures)
		out = append(out, h)
	}
	return out
}

// newHomeDemo draws and lays out an exercise exactly as the app plays it.
func newHomeDemo(e contract.Exercise) (*homeDemo, error) {
	x, err := e.Pattern.Expand()
	if err != nil {
		return nil, err
	}
	low := slices.Min(x.Keys)
	song := demoSong{Cue: e.Cue.Text, Tempo: e.Pattern.TempoBPM, Beats: x.TotalBeats}
	var figures []figure
	for _, k := range x.Keys {
		song.Keys = append(song.Keys, contract.NoteName(k))
		figures = append(figures, figure{pattern: *e.Pattern, lift: k - low, siren: e.Category == "siren"})
	}
	drawing, y := drawFrieze(fmt.Sprintf("%s: one shape for each of its %d keys, from %s up to %s and back",
		e.Name, len(x.Keys), contract.NoteName(low), contract.NoteName(slices.Max(x.Keys))), figures)

	pass := 0.0
	if e.Pattern.Prelude != "" && e.Pattern.Prelude != "none" {
		pass = e.Pattern.PreludeBeats
	}
	for _, n := range e.Pattern.Notes {
		pass += n.Beats
	}
	for _, ev := range x.Events {
		at := ev.Start - float64(e.Pattern.CountIn)
		if ev.Kind != "note" || at < 0 {
			continue
		}
		key := int(at/(pass+e.Pattern.RestBeats) + 1e-6)
		pitch := ev.MIDI
		if ev.Prelude {
			pitch = x.Keys[key] // the frieze shows the prelude flat on the root
		}
		through := (at - float64(key)*(pass+e.Pattern.RestBeats) + ev.Beats/2) / pass
		song.Notes = append(song.Notes, demoNote{ev.Start, ev.Beats, ev.MIDI, key, ev.Prelude,
			math.Round((float64(key)+through)/float64(len(x.Keys))*1e4) / 100, math.Round(y(float64(pitch-low))*100) / 100})
	}
	b, err := json.Marshal(song)
	return &homeDemo{e.Name, drawing, string(b)}, err
}

// homeData is the page's schema.org description, for search engines.
func homeData(base string) map[string]any {
	var faqs []any
	for _, f := range homeFAQs {
		faqs = append(faqs, map[string]any{"@type": "Question", "name": f.Q,
			"acceptedAnswer": map[string]any{"@type": "Answer", "text": f.A}})
	}
	app := map[string]any{
		"@type": "MobileApplication", "@id": base + "/#app", "name": "Ziren", "url": base + "/",
		"description": homeSummary, "image": base + "/assets/share.jpg",
		"applicationCategory": "MusicApplication", "operatingSystem": "iOS 18 or later",
		"offers": map[string]any{"@type": "Offer", "price": "0", "priceCurrency": "USD"},
		"author": map[string]any{"@type": "Person", "name": "Grayson Erhard"},
		"featureList": []string{"Hands-free vocal warm up routines", "Spoken cues and piano for every exercise",
			"Fits your vocal range", "Pattern editor for your own singing exercises", "Works offline",
			"Starts from Siri, a widget, or the Lock Screen", "Routines made by Claude"},
	}
	if appStoreURL != "" {
		app["installUrl"], app["sameAs"] = appStoreURL, appStoreURL
	}
	return map[string]any{"@context": "https://schema.org", "@graph": []any{app,
		map[string]any{"@type": "FAQPage", "@id": base + "/#questions", "mainEntity": faqs}}}
}

// homeRoutes adds the public home page and what search engines ask for.
func homeRoutes(mux *http.ServeMux, base string, seed contract.Seed) {
	routines := homeRoutines(seed)
	most := 0
	for _, r := range routines {
		most = max(most, len(r.Steps))
	}
	var demo *homeDemo
	if most > 0 && len(routines[0].Steps) > 0 {
		var err error
		if demo, err = newHomeDemo(routines[0].Steps[0]); err != nil {
			panic(fmt.Sprintf("home page demo: %v", err)) // a broken starter library; the tests catch it
		}
	}
	script, err := assets.ReadFile("assets/home.js")
	if err != nil {
		panic(err) // embedded above
	}
	var page bytes.Buffer
	err = homePage.ExecuteTemplate(&page, "home", map[string]any{
		"Base": base, "Summary": homeSummary, "Store": appStoreURL,
		"Data": homeData(base), "Routines": routines, "Most": most, "Demo": demo, "FAQs": homeFAQs,
		"Version": fmt.Sprintf("%x", sha256.Sum256(script))[:8], // so a phone never runs last hour's script
	})
	if err != nil {
		panic(fmt.Sprintf("home page: %v", err)) // a broken template; the tests catch it
	}
	serve := func(contentType string, body []byte) http.HandlerFunc {
		return func(w http.ResponseWriter, _ *http.Request) {
			w.Header().Set("Content-Type", contentType)
			w.Header().Set("Cache-Control", "public, max-age=3600, no-transform")
			w.Header().Set("Content-Security-Policy", "default-src 'none'; img-src 'self'; font-src 'self'; script-src 'self'; style-src 'unsafe-inline'; frame-ancestors 'none'")
			w.Write(body)
		}
	}
	mux.HandleFunc("GET /{$}", serve("text/html; charset=utf-8", page.Bytes()))
	mux.HandleFunc("GET /robots.txt", serve("text/plain; charset=utf-8", []byte(
		"User-agent: *\nAllow: /\nDisallow: /api/\nDisallow: /mcp\nDisallow: /oauth/\nDisallow: /moderation\nDisallow: /signin\n\nSitemap: "+base+"/sitemap.xml\n")))
	var urls strings.Builder
	for _, p := range []string{"/", "/support", "/privacy"} {
		urls.WriteString("<url><loc>" + template.HTMLEscapeString(base+p) + "</loc></url>")
	}
	mux.HandleFunc("GET /sitemap.xml", serve("application/xml; charset=utf-8", []byte(
		`<?xml version="1.0" encoding="UTF-8"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">`+urls.String()+"</urlset>\n")))
	mux.HandleFunc("GET /assets/{file}", func(w http.ResponseWriter, r *http.Request) {
		b, err := assets.ReadFile("assets/" + r.PathValue("file"))
		if err != nil {
			http.NotFound(w, r)
			return
		}
		serve(assetTypes[path.Ext(r.PathValue("file"))], b)(w, r)
	})
}
