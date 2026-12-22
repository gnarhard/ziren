// Package r2 makes presigned URLs for a Cloudflare R2 bucket, using the S3
// API's Signature Version 4 query signing. The app uploads and downloads cue
// audio with these URLs directly; audio never passes through the server.
package r2

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"net/http"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"time"
)

// Bucket is one R2 bucket and the API token that may use it.
type Bucket struct {
	AccountID       string
	Name            string
	AccessKeyID     string
	SecretAccessKey string
	// Endpoint overrides https://<account>.r2.cloudflarestorage.com, for tests.
	Endpoint string
	// Region is "auto" for R2, which is the default.
	Region string
	Now    func() time.Time
	Client *http.Client
}

func (b *Bucket) now() time.Time {
	if b.Now != nil {
		return b.Now()
	}
	return time.Now()
}

func (b *Bucket) endpoint() string {
	if b.Endpoint != "" {
		return strings.TrimRight(b.Endpoint, "/")
	}
	return "https://" + b.AccountID + ".r2.cloudflarestorage.com"
}

// Configured reports whether the bucket has what it needs to sign.
func (b *Bucket) Configured() bool {
	return b != nil && b.Name != "" && b.AccessKeyID != "" && b.SecretAccessKey != "" && (b.AccountID != "" || b.Endpoint != "")
}

// Presign returns a URL that allows one method on one key until it expires.
// For PUT, contentType and size are signed too, so the upload must match.
func (b *Bucket) Presign(method, key string, expires time.Duration, contentType string, size int64) (string, error) {
	if expires < time.Second || expires > 7*24*time.Hour {
		return "", fmt.Errorf("expiry must be between 1 second and 7 days")
	}
	path := "/" + escapePath(key)
	if b.Name != "" { // path-style, as R2 wants; empty only in tests
		path = "/" + b.Name + path
	}
	u, err := url.Parse(b.endpoint() + path)
	if err != nil {
		return "", err
	}
	now := b.now().UTC()
	date := now.Format("20060102")
	stamp := now.Format("20060102T150405Z")
	region := b.Region
	if region == "" {
		region = "auto"
	}
	scope := date + "/" + region + "/s3/aws4_request"

	headers := map[string]string{"host": u.Host}
	if method == http.MethodPut {
		headers["content-type"] = contentType
		headers["content-length"] = strconv.FormatInt(size, 10)
	}
	names := make([]string, 0, len(headers))
	for k := range headers {
		names = append(names, k)
	}
	sort.Strings(names)
	signed := strings.Join(names, ";")

	q := url.Values{}
	q.Set("X-Amz-Algorithm", "AWS4-HMAC-SHA256")
	q.Set("X-Amz-Credential", b.AccessKeyID+"/"+scope)
	q.Set("X-Amz-Date", stamp)
	q.Set("X-Amz-Expires", strconv.Itoa(int(expires.Seconds())))
	q.Set("X-Amz-SignedHeaders", signed)

	var canonHeaders strings.Builder
	for _, k := range names {
		canonHeaders.WriteString(k + ":" + strings.TrimSpace(headers[k]) + "\n")
	}
	canonical := strings.Join([]string{
		method,
		u.EscapedPath(),
		canonicalQuery(q),
		canonHeaders.String(),
		signed,
		"UNSIGNED-PAYLOAD",
	}, "\n")
	sum := sha256.Sum256([]byte(canonical))
	toSign := strings.Join([]string{"AWS4-HMAC-SHA256", stamp, scope, hex.EncodeToString(sum[:])}, "\n")

	k := mac([]byte("AWS4"+b.SecretAccessKey), date)
	k = mac(k, region)
	k = mac(k, "s3")
	k = mac(k, "aws4_request")
	q.Set("X-Amz-Signature", hex.EncodeToString(mac(k, toSign)))
	u.RawQuery = canonicalQuery(q)
	return u.String(), nil
}

// Exists asks R2 whether an object is there, with a presigned HEAD.
func (b *Bucket) Exists(ctx context.Context, key string) (bool, error) {
	u, err := b.Presign(http.MethodHead, key, time.Minute, "", 0)
	if err != nil {
		return false, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodHead, u, nil)
	if err != nil {
		return false, err
	}
	c := b.Client
	if c == nil {
		c = &http.Client{Timeout: 10 * time.Second}
	}
	resp, err := c.Do(req)
	if err != nil {
		return false, err
	}
	resp.Body.Close()
	switch resp.StatusCode {
	case http.StatusOK:
		return true, nil
	case http.StatusNotFound:
		return false, nil
	}
	return false, fmt.Errorf("R2 answered %d", resp.StatusCode)
}

// Delete removes an object, with a presigned DELETE. An object that isn't
// there is fine.
func (b *Bucket) Delete(ctx context.Context, key string) error {
	u, err := b.Presign(http.MethodDelete, key, time.Minute, "", 0)
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodDelete, u, nil)
	if err != nil {
		return err
	}
	c := b.Client
	if c == nil {
		c = &http.Client{Timeout: 10 * time.Second}
	}
	resp, err := c.Do(req)
	if err != nil {
		return err
	}
	resp.Body.Close()
	switch resp.StatusCode {
	case http.StatusOK, http.StatusNoContent, http.StatusNotFound:
		return nil
	}
	return fmt.Errorf("R2 answered %d", resp.StatusCode)
}

func mac(key []byte, data string) []byte {
	h := hmac.New(sha256.New, key)
	h.Write([]byte(data))
	return h.Sum(nil)
}

// canonicalQuery encodes a query the way SigV4 wants: sorted, %20 for spaces.
func canonicalQuery(q url.Values) string {
	keys := make([]string, 0, len(q))
	for k := range q {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	var parts []string
	for _, k := range keys {
		for _, v := range q[k] {
			parts = append(parts, awsEscape(k)+"="+awsEscape(v))
		}
	}
	return strings.Join(parts, "&")
}

func awsEscape(s string) string {
	return strings.ReplaceAll(url.QueryEscape(s), "+", "%20")
}

func escapePath(key string) string {
	segs := strings.Split(key, "/")
	for i, s := range segs {
		segs[i] = awsEscape(s)
	}
	return strings.Join(segs, "/")
}
