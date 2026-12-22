package server

import (
	"encoding/json"
	"html"
	"net/http"
	"regexp"
	"strings"
	"testing"
)

func TestHomePage(t *testing.T) {
	h := newHarness(t)
	var body, robots, sitemap string
	if code := h.do("GET", "/", "", nil, &body); code != 200 || !strings.HasSuffix(body, "</html>") {
		t.Fatalf("home: %d %s", code, body)
	}
	text := html.UnescapeString(body)
	for _, r := range h.seed.Library.Routines {
		if !strings.Contains(text, "<h3>"+r.Name+"</h3>") {
			t.Errorf("home leaves out the routine %s", r.Name)
		}
	}
	// What search engines read must be valid, and say what the page says.
	m := regexp.MustCompile(`(?s)<script type="application/ld\+json">(.*?)</script>`).FindStringSubmatch(body)
	if m == nil {
		t.Fatal("no structured data")
	}
	var data struct {
		Graph []struct {
			Type       string `json:"@type"`
			Name       string
			MainEntity []struct {
				Name           string
				AcceptedAnswer struct{ Text string }
			}
		} `json:"@graph"`
	}
	if err := json.Unmarshal([]byte(m[1]), &data); err != nil || len(data.Graph) != 2 || data.Graph[0].Name != "Ziren" {
		t.Fatalf("structured data: %v %s", err, m[1])
	}
	if len(data.Graph[1].MainEntity) != len(homeFAQs) {
		t.Errorf("%d questions in the structured data", len(data.Graph[1].MainEntity))
	}
	for _, q := range data.Graph[1].MainEntity {
		if !strings.Contains(text, "<h3>"+q.Name+"</h3>\n<p>"+q.AcceptedAnswer.Text+"</p>") {
			t.Errorf("not on the page: %s", q.Name)
		}
	}
	// The hero plays the first exercise as the app does, one figure per key.
	demo, err := newHomeDemo(homeRoutines(h.seed)[0].Steps[0])
	if err != nil {
		t.Fatal(err)
	}
	var song demoSong
	if err := json.Unmarshal([]byte(demo.Song), &song); err != nil || len(song.Keys) != len(demo.Frieze.Figures) {
		t.Fatalf("demo: %v, %d keys, %d figures", err, len(song.Keys), len(demo.Frieze.Figures))
	}
	last := 0
	for _, n := range song.Notes {
		if n.Key < last || n.Key > last+1 || n.X < 0 || n.X > 100 || n.Y < 0 || n.Y > 100 {
			t.Fatalf("a note is off the frieze: %+v", n)
		}
		last = n.Key
	}
	if last != len(song.Keys)-1 {
		t.Errorf("the notes stop at key %d of %d", last+1, len(song.Keys))
	}
	h.do("GET", "/robots.txt", "", nil, &robots)
	h.do("GET", "/sitemap.xml", "", nil, &sitemap)
	if !strings.Contains(robots, "Sitemap: "+h.srv.URL+"/sitemap.xml") || !strings.Contains(robots, "Disallow: /moderation") {
		t.Errorf("robots: %s", robots)
	}
	if strings.Count(sitemap, "<loc>") != 3 {
		t.Errorf("sitemap: %s", sitemap)
	}
	for _, src := range regexp.MustCompile(`(?:src="|href="|url\()(/assets/[^")]+)`).FindAllStringSubmatch(body, -1) {
		res, err := http.Get(h.srv.URL + src[1])
		if err != nil || res.StatusCode != 200 || res.Header.Get("Content-Type") == "" {
			t.Errorf("%s: %v %v", src[1], res, err)
		}
	}
	if code := h.do("GET", "/assets/nope.jpg", "", nil, nil); code != 404 {
		t.Errorf("missing asset: %d", code)
	}
}
