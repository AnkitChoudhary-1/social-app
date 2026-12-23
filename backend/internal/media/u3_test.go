package media

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"
)

func TestNewU3FromEnvNotConfigured(t *testing.T) {
	for _, name := range []string{"S3_ENDPOINT", "AWS_ENDPOINT_URL_S3", "S3_REGION", "AWS_REGION", "S3_BUCKET", "AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY"} {
		t.Setenv(name, "")
	}
	store, ok, err := NewU3FromEnv(context.Background())
	if err != nil || ok || store != nil {
		t.Fatalf("NewU3FromEnv() = %v, %v, %v; want nil, false, nil", store, ok, err)
	}
}

func TestU3PutDeleteAndPresign(t *testing.T) {
	type captured struct {
		method, path, query, contentType, body, auth, amzDate, payloadHash string
	}
	requests := make(chan captured, 3)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		requests <- captured{
			method: r.Method, path: r.URL.EscapedPath(), query: r.URL.RawQuery,
			contentType: r.Header.Get("Content-Type"), body: string(body),
			auth: r.Header.Get("Authorization"), amzDate: r.Header.Get("X-Amz-Date"),
			payloadHash: r.Header.Get("X-Amz-Content-Sha256"),
		}
		if r.Method == http.MethodGet {
			_, _ = w.Write([]byte("image-bytes"))
			return
		}
		w.WriteHeader(http.StatusNoContent)
	}))
	defer server.Close()

	t.Setenv("S3_ENDPOINT", server.URL)
	t.Setenv("AWS_ENDPOINT_URL_S3", "")
	t.Setenv("S3_REGION", "auto")
	t.Setenv("AWS_REGION", "")
	t.Setenv("S3_BUCKET", "media-bucket")
	t.Setenv("AWS_ACCESS_KEY_ID", "GKtestaccesskey")
	t.Setenv("AWS_SECRET_ACCESS_KEY", "test-secret-key")
	store, ok, err := NewU3FromEnv(context.Background())
	if err != nil || !ok {
		t.Fatalf("NewU3FromEnv() = %v, %v", ok, err)
	}
	fixed := time.Date(2026, 12, 22, 11, 0, 0, 0, time.UTC)
	store.now = func() time.Time { return fixed }

	ctx := context.Background()
	payload := []byte("png-data")
	if err := store.Put(ctx, "posts/abc.png", "image/png", payload); err != nil {
		t.Fatalf("Put() error = %v", err)
	}
	put := <-requests
	if put.method != http.MethodPut || put.path != "/media-bucket/posts/abc.png" || put.body != string(payload) {
		t.Fatalf("unexpected PUT request: %+v", put)
	}
	if put.contentType != "image/png" || put.payloadHash != sha256Hex(payload) {
		t.Fatalf("unexpected PUT headers: %+v", put)
	}
	if !strings.HasPrefix(put.auth, "AWS4-HMAC-SHA256 Credential=GKtestaccesskey/20261222/auto/s3/aws4_request, SignedHeaders=content-type;host;user-agent;x-amz-content-sha256;x-amz-date, Signature=") {
		t.Fatalf("unexpected PUT authorization: %q", put.auth)
	}
	if put.amzDate != "20261222T110000Z" {
		t.Fatalf("amz date = %q", put.amzDate)
	}

	if err := store.Delete(ctx, "posts/abc.png"); err != nil {
		t.Fatalf("Delete() error = %v", err)
	}
	del := <-requests
	if del.method != http.MethodDelete || del.path != "/media-bucket/posts/abc.png" || del.body != "" {
		t.Fatalf("unexpected DELETE request: %+v", del)
	}
	if del.payloadHash != sha256Hex(nil) {
		t.Fatalf("delete payload hash = %q", del.payloadHash)
	}

	signed, err := store.URL("posts/abc.png")
	if err != nil {
		t.Fatalf("URL() error = %v", err)
	}
	// A second call later in the same UTC hour must produce the exact same URL
	// for client/HTTP caching.
	store.now = func() time.Time { return fixed.Add(42 * time.Minute) }
	signedSameHour, err := store.URL("posts/abc.png")
	if err != nil || signedSameHour != signed {
		t.Fatalf("URL() within same hour = %q, %v; want %q", signedSameHour, err, signed)
	}
	store.now = func() time.Time { return fixed }
	parsed, err := url.Parse(signed)
	if err != nil {
		t.Fatalf("parse URL: %v", err)
	}
	if parsed.Scheme != "http" || parsed.Path != "/media-bucket/posts/abc.png" {
		t.Fatalf("unexpected signed URL: %s", signed)
	}
	query := parsed.Query()
	for key, want := range map[string]string{
		"X-Amz-Algorithm":      "AWS4-HMAC-SHA256",
		"X-Amz-Content-Sha256": "UNSIGNED-PAYLOAD",
		"X-Amz-Credential":     "GKtestaccesskey/20261222/auto/s3/aws4_request",
		"X-Amz-Date":           "20261222T110000Z",
		"X-Amz-Expires":        "86400",
		"X-Amz-SignedHeaders":  "host",
	} {
		if got := query.Get(key); got != want {
			t.Fatalf("query %s = %q, want %q", key, got, want)
		}
	}
	if len(query.Get("X-Amz-Signature")) != 64 {
		t.Fatalf("unexpected signature: %q", query.Get("X-Amz-Signature"))
	}
	if strings.Contains(signed, "X-Amz-Checksum-Mode") || strings.Contains(signed, "x-id=") {
		t.Fatalf("presigned URL contains unsupported U3 parameters: %s", signed)
	}

	resp, err := http.Get(signed)
	if err != nil {
		t.Fatalf("GET signed URL: %v", err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK || string(body) != "image-bytes" {
		t.Fatalf("signed GET = %d %q", resp.StatusCode, body)
	}
	<-requests

	streamed, err := store.Open(ctx, "posts/abc.png")
	if err != nil {
		t.Fatalf("Open() error = %v", err)
	}
	streamedBody, err := io.ReadAll(streamed)
	streamed.Close()
	if err != nil || string(streamedBody) != "image-bytes" {
		t.Fatalf("Open() body = %q, %v", streamedBody, err)
	}
	direct := <-requests
	if direct.method != http.MethodGet || direct.path != "/media-bucket/posts/abc.png" ||
		direct.query != "" || !strings.Contains(direct.auth, "SignedHeaders=host;user-agent;x-amz-content-sha256;x-amz-date") {
		t.Fatalf("unexpected streamed GET request: %+v", direct)
	}
}

func TestU3OpenRejectsStorageErrors(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusNotFound)
	}))
	defer server.Close()
	endpoint, err := url.Parse(server.URL)
	if err != nil {
		t.Fatal(err)
	}
	store := &U3{
		endpoint: endpoint, bucket: "media-bucket", region: "auto",
		accessKey: "GKtestaccesskey", secretKey: "test-secret-key", client: server.Client(),
		now: func() time.Time { return time.Date(2026, 12, 22, 11, 0, 0, 0, time.UTC) },
	}
	body, err := store.Open(context.Background(), "posts/missing.png")
	if body != nil || err == nil || !strings.Contains(err.Error(), "404") {
		t.Fatalf("Open() = %v, %v; want a 404 error", body, err)
	}
}

func TestU3ObjectURIValidation(t *testing.T) {
	u := &U3{basePath: "", bucket: "bucket"}
	for _, key := range []string{"", "/leading.png", "posts//empty.png", "posts/../escape.png", "posts/./dot.png"} {
		if _, err := u.objectURI(key); err == nil {
			t.Fatalf("objectURI(%q) expected error", key)
		}
	}
	got, err := u.objectURI("posts/a b+c.png")
	if err != nil || got != "/bucket/posts/a%20b%2Bc.png" {
		t.Fatalf("objectURI() = %q, %v", got, err)
	}
}
