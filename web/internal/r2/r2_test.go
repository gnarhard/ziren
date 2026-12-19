package r2

import (
	"net/http"
	"net/url"
	"strings"
	"testing"
	"time"
)

// The example from AWS's "Authenticating Requests: Using Query Parameters".
func TestPresignMatchesAWSExample(t *testing.T) {
	b := &Bucket{
		AccessKeyID:     "AKIAIOSFODNN7EXAMPLE",
		SecretAccessKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
		Endpoint:        "https://examplebucket.s3.amazonaws.com",
		Region:          "us-east-1",
		Now:             func() time.Time { return time.Date(2013, 5, 24, 0, 0, 0, 0, time.UTC) },
	}
	got, err := b.Presign(http.MethodGet, "test.txt", 24*time.Hour, "", 0)
	if err != nil {
		t.Fatal(err)
	}
	u, _ := url.Parse(got)
	if sig := u.Query().Get("X-Amz-Signature"); sig != "aeeed9bbccd4d02ee5c0109b86d86835f995330da4c265957d157751f604d404" {
		t.Errorf("signature %s\nurl %s", sig, got)
	}
}

func TestPresignPutSignsTypeAndLength(t *testing.T) {
	b := &Bucket{AccountID: "acct", Name: "siren-audio", AccessKeyID: "k", SecretAccessKey: "s"}
	got, err := b.Presign(http.MethodPut, "users/u/blobs/abc.m4a", 15*time.Minute, "audio/mp4", 1234)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(got, "https://acct.r2.cloudflarestorage.com/siren-audio/users/u/blobs/abc.m4a?") {
		t.Errorf("url %s", got)
	}
	u, _ := url.Parse(got)
	if h := u.Query().Get("X-Amz-SignedHeaders"); h != "content-length;content-type;host" {
		t.Errorf("signed headers %q", h)
	}
	if !strings.Contains(u.Query().Get("X-Amz-Credential"), "/auto/s3/aws4_request") {
		t.Errorf("credential %q", u.Query().Get("X-Amz-Credential"))
	}
}
