// Package visitor works out which internet address a request came from, for
// limits that a visitor must not be able to dodge or turn on someone else.
package visitor

import (
	"net"
	"net/http"
	"net/netip"
	"strings"
)

const (
	cloudflare = "CF-Connecting-IP"
	fly        = "Fly-Client-IP"
)

// Cloudflare's own addresses, from https://www.cloudflare.com/ips. If it adds
// one we don't have, its visitors share that address's limits: too strict,
// never too loose.
var cloudflareNets = func() (nets []netip.Prefix) {
	for _, s := range strings.Fields(`
		173.245.48.0/20 103.21.244.0/22 103.22.200.0/22 103.31.4.0/22 141.101.64.0/18
		108.162.192.0/18 190.93.240.0/20 188.114.96.0/20 197.234.240.0/22 198.41.128.0/17
		162.158.0.0/15 104.16.0.0/13 104.24.0.0/14 172.64.0.0/13 131.0.72.0/22
		2400:cb00::/32 2606:4700::/32 2803:f800::/32 2405:b500::/32 2405:8100::/32
		2a06:98c0::/29 2c0f:f248::/32`) {
		nets = append(nets, netip.MustParsePrefix(s))
	}
	return nets
}()

// IP is the visitor's address, from the first of the named headers that can
// be believed, or else from the connection. The headers are the ones the
// proxies in front set. Fly writes its own over whatever the visitor sent.
// But Fly also answers without Cloudflare, and then anyone can write
// CF-Connecting-IP, so that one counts only on a request from Cloudflare.
func IP(r *http.Request, headers []string) string {
	peer, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		peer = r.RemoteAddr
	}
	for _, h := range headers {
		if v := strings.TrimSpace(r.Header.Get(h)); v != "" && strings.EqualFold(h, fly) {
			peer = v
		}
	}
	for _, h := range headers {
		v := strings.TrimSpace(r.Header.Get(h))
		if v == "" {
			continue
		}
		if strings.EqualFold(h, cloudflare) {
			if _, err := netip.ParseAddr(v); err != nil || !fromCloudflare(peer) {
				continue
			}
		}
		return v
	}
	return peer
}

func fromCloudflare(peer string) bool {
	a, err := netip.ParseAddr(peer)
	if err != nil {
		return false
	}
	a = a.Unmap()
	for _, n := range cloudflareNets {
		if n.Contains(a) {
			return true
		}
	}
	return false
}
