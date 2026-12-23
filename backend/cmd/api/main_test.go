package main

import (
	"bytes"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestVersionInfo(t *testing.T) {
	oldVersion, oldCommit := version, commit
	t.Cleanup(func() { version, commit = oldVersion, oldCommit })
	version, commit = "v1.2.3", "abc123"
	rec := httptest.NewRecorder()
	(&server{}).versionInfo(rec, httptest.NewRequest(http.MethodGet, "/version", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d", rec.Code)
	}
	body := rec.Body.String()
	for _, want := range []string{`"name":"social-app-api"`, `"version":"v1.2.3"`, `"commit":"abc123"`} {
		if !strings.Contains(body, want) {
			t.Fatalf("version body %q missing %q", body, want)
		}
	}
}

func TestSecurityHeaders(t *testing.T) {
	handler := securityHeaders(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}))
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/healthz", nil))
	headers := map[string]string{
		"X-Content-Type-Options":    "nosniff",
		"X-Frame-Options":           "DENY",
		"Referrer-Policy":           "no-referrer",
		"Cache-Control":             "no-store",
		"Strict-Transport-Security": "max-age=31536000; includeSubDomains",
		"Permissions-Policy":        "camera=(), microphone=(), geolocation=()",
	}
	for name, want := range headers {
		if got := rec.Header().Get(name); got != want {
			t.Fatalf("%s = %q, want %q", name, got, want)
		}
	}
}

func TestRequestLogUsesRoutePatternAndRedactsSecrets(t *testing.T) {
	var logs bytes.Buffer
	logger := slog.New(slog.NewJSONHandler(&logs, nil))
	mux := http.NewServeMux()
	mux.HandleFunc("GET /p/{token}", func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("ok"))
	})
	handler := requestLog(mux, logger)
	req := httptest.NewRequest(http.MethodGet, "/p/share-token-secret?query=secret", nil)
	req.Header.Set("Authorization", "Bearer access-token-secret")
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)

	if rec.Code != http.StatusOK || rec.Body.String() != "ok" {
		t.Fatalf("response = %d %q", rec.Code, rec.Body.String())
	}
	if rec.Header().Get("X-Request-Id") == "" {
		t.Fatal("missing X-Request-Id response header")
	}
	output := logs.String()
	for _, forbidden := range []string{"share-token-secret", "query=secret", "access-token-secret"} {
		if strings.Contains(output, forbidden) {
			t.Fatalf("request log leaked %q: %s", forbidden, output)
		}
	}
	for _, want := range []string{`"method":"GET"`, `"route":"GET /p/{token}"`, `"status":200`, `"request_id":`} {
		if !strings.Contains(output, want) {
			t.Fatalf("request log %q missing %q", output, want)
		}
	}
}

func TestRequestLogDoesNotLogUnmatchedPath(t *testing.T) {
	var logs bytes.Buffer
	logger := slog.New(slog.NewJSONHandler(&logs, nil))
	handler := requestLog(http.NotFoundHandler(), logger)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/unknown/secret-path-value", nil))
	if rec.Code != http.StatusNotFound {
		t.Fatalf("status = %d", rec.Code)
	}
	if output := logs.String(); strings.Contains(output, "secret-path-value") || !strings.Contains(output, `"route":"unmatched"`) {
		t.Fatalf("unexpected request log: %s", output)
	}
}

func TestDecodeJSONBodyRejectsTrailingData(t *testing.T) {
	cases := []struct {
		name string
		body string
		ok   bool
	}{
		{name: "single value", body: `{"value":"ok"}`, ok: true},
		{name: "trailing object", body: `{"value":"ok"}{"extra":true}`, ok: false},
		{name: "trailing whitespace", body: "{\"value\":\"ok\"} \n", ok: true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			var target struct {
				Value string `json:"value"`
			}
			req := httptest.NewRequest(http.MethodPost, "/", strings.NewReader(tc.body))
			req.Header.Set("Content-Type", "application/json")
			rec := httptest.NewRecorder()
			if got := decodeJSONBody(rec, req, &target); got != tc.ok {
				t.Fatalf("decodeJSONBody() = %v, want %v (body %q)", got, tc.ok, rec.Body.String())
			}
		})
	}
}

func TestRateBucketHashesIdentifiers(t *testing.T) {
	emailA := rateBucket("login-account", " Person@Example.com ")
	emailB := rateBucket("login-account", "person@example.com")
	if emailA != emailB {
		t.Fatal("equivalent emails produced different buckets")
	}
	if strings.Contains(emailA, "person") || strings.Contains(emailA, "example.com") {
		t.Fatalf("bucket leaks identifier: %s", emailA)
	}
	ipA := rateBucket("login-ip", "203.0.113.9:4321")
	ipB := rateBucket("login-ip", "[2001:db8::1]:4321")
	if ipA == ipB || strings.Contains(ipA, "203.0.113.9") || strings.Contains(ipB, "2001:db8") {
		t.Fatalf("unexpected IP buckets: %s %s", ipA, ipB)
	}
}
