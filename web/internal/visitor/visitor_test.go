package visitor

import (
	"net/http/httptest"
	"testing"
)

func TestIP(t *testing.T) {
	both := []string{"CF-Connecting-IP", "Fly-Client-IP"}
	for name, c := range map[string]struct {
		use     []string
		cf, fly string
		want    string
	}{
		"through Cloudflare":                     {both, "203.0.113.7", "172.64.1.2", "203.0.113.7"},
		"through Cloudflare, IPv6":               {both, "2001:db8::7", "2606:4700::1", "2001:db8::7"},
		"straight to Fly, with a made-up header": {both, "203.0.113.7", "198.51.100.9", "198.51.100.9"},
		"straight to Fly":                        {both, "", "198.51.100.9", "198.51.100.9"},
		"Cloudflare sent nonsense":               {both, "x", "172.64.1.2", "172.64.1.2"},
		"no proxy, both made up":                 {nil, "203.0.113.7", "172.64.1.2", "192.0.2.1"},
		"only Fly trusted":                       {[]string{"Fly-Client-IP"}, "203.0.113.7", "172.64.1.2", "172.64.1.2"},
		"Cloudflare trusted, but it isn't there": {[]string{"CF-Connecting-IP"}, "203.0.113.7", "172.64.1.2", "192.0.2.1"},
	} {
		r := httptest.NewRequest("GET", "/", nil) // from 192.0.2.1
		if c.cf != "" {
			r.Header.Set("CF-Connecting-IP", c.cf)
		}
		if c.fly != "" {
			r.Header.Set("Fly-Client-IP", c.fly)
		}
		if got := IP(r, c.use); got != c.want {
			t.Errorf("%s: %s, want %s", name, got, c.want)
		}
	}
}
