package main

import (
	"context"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"social-app/backend/internal/auth"
	database "social-app/backend/internal/db"
)

func TestAuthRateLimitsPostgres(t *testing.T) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL is not configured")
	}
	t.Setenv("DATABASE_URL", url)
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	pool, err := database.Open(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	lockConn, err := pool.Acquire(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer lockConn.Release()
	if _, err = lockConn.Exec(ctx, `SELECT pg_advisory_lock(812345678)`); err != nil {
		t.Fatal(err)
	}
	defer lockConn.Exec(context.Background(), `SELECT pg_advisory_unlock(812345678)`)
	if err = database.Migrate(ctx, pool, filepath.Join("..", "..", "migrations")); err != nil {
		t.Fatal(err)
	}
	if _, err = pool.Exec(ctx, `TRUNCATE auth_rate_limits, auth_access_tokens, auth_sessions, auth_challenges, users CASCADE`); err != nil {
		t.Fatal(err)
	}
	authSvc := &auth.Service{DB: pool}
	signup, err := authSvc.Signup(ctx, "person@example.com", "correct horse battery staple")
	if err != nil {
		t.Fatal(err)
	}
	if err = authSvc.VerifyEmail(ctx, signup.VerificationToken); err != nil {
		t.Fatal(err)
	}
	s := &server{
		auth:       authSvc,
		trustProxy: true,
		logger:     slog.New(slog.NewJSONHandler(io.Discard, nil)),
		mailer:     auth.Mailer{Host: "127.0.0.1", Port: "1", From: "Social App <no-reply@example.com>"},
	}
	call := func(handler http.HandlerFunc, path, body, ip string) int {
		req := httptest.NewRequest(http.MethodPost, path, strings.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("X-Forwarded-For", ip)
		req.RemoteAddr = "127.0.0.1:12345"
		rec := httptest.NewRecorder()
		handler(rec, req)
		return rec.Code
	}

	// Login is limited per account even when attempts rotate source IPs.
	for i := 1; i <= 10; i++ {
		code := call(s.login, "/v1/auth/login", `{"email":"person@example.com","password":"wrong password value"}`, fmt.Sprintf("198.51.100.%d", i))
		if code != http.StatusUnauthorized {
			t.Fatalf("login account attempt %d = %d, want 401", i, code)
		}
	}
	if code := call(s.login, "/v1/auth/login", `{"email":"person@example.com","password":"wrong password value"}`, "198.51.100.200"); code != http.StatusTooManyRequests {
		t.Fatalf("login account limit = %d, want 429", code)
	}

	// Login is also limited per source IP across different account identifiers.
	for i := 1; i <= 20; i++ {
		body := fmt.Sprintf(`{"email":"missing%d@example.com","password":"wrong password value"}`, i)
		code := call(s.login, "/v1/auth/login", body, "203.0.113.50")
		if code != http.StatusUnauthorized {
			t.Fatalf("login IP attempt %d = %d, want 401", i, code)
		}
	}
	if code := call(s.login, "/v1/auth/login", `{"email":"missing-final@example.com","password":"wrong password value"}`, "203.0.113.50"); code != http.StatusTooManyRequests {
		t.Fatalf("login IP limit = %d, want 429", code)
	}

	// Signup is limited per source IP regardless of the email submitted.
	for i := 0; i < 5; i++ {
		body := fmt.Sprintf(`{"email":"new%d@example.com","password":"short"}`, i)
		if code := call(s.signup, "/v1/auth/signup", body, "203.0.113.60"); code != http.StatusAccepted {
			t.Fatalf("signup IP attempt %d = %d, want 202", i+1, code)
		}
	}
	if code := call(s.signup, "/v1/auth/signup", `{"email":"new-final@example.com","password":"short"}`, "203.0.113.60"); code != http.StatusTooManyRequests {
		t.Fatalf("signup IP limit = %d, want 429", code)
	}

	// Password-reset requests are limited per email across source IPs.
	for i := 1; i <= 3; i++ {
		code := call(s.resetRequest, "/v1/auth/password-reset/request", `{"email":"target@example.com"}`, fmt.Sprintf("192.0.2.%d", i))
		if code != http.StatusAccepted {
			t.Fatalf("reset account attempt %d = %d, want 202", i, code)
		}
	}
	if code := call(s.resetRequest, "/v1/auth/password-reset/request", `{"email":"target@example.com"}`, "192.0.2.200"); code != http.StatusTooManyRequests {
		t.Fatalf("reset account limit = %d, want 429", code)
	}

	// Refresh tokens are limited independently of source IP.
	refreshToken := strings.Repeat("r", 64)
	for i := 1; i <= 20; i++ {
		body := fmt.Sprintf(`{"refresh_token":"%s"}`, refreshToken)
		code := call(s.refresh, "/v1/auth/refresh", body, fmt.Sprintf("10.10.0.%d", i))
		if code != http.StatusUnauthorized {
			t.Fatalf("refresh token attempt %d = %d, want 401", i, code)
		}
	}
	if code := call(s.refresh, "/v1/auth/refresh", fmt.Sprintf(`{"refresh_token":"%s"}`, refreshToken), "10.10.0.200"); code != http.StatusTooManyRequests {
		t.Fatalf("refresh token limit = %d, want 429", code)
	}

	rows, err := pool.Query(ctx, `SELECT bucket FROM auth_rate_limits`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	for rows.Next() {
		var bucket string
		if err = rows.Scan(&bucket); err != nil {
			t.Fatal(err)
		}
		for _, secret := range []string{"person@example.com", "target@example.com", "missing1@example.com", "203.0.113.50", "198.51.100.1", refreshToken} {
			if strings.Contains(bucket, secret) {
				t.Fatalf("rate-limit bucket leaks raw identifier: %s", bucket)
			}
		}
		if !strings.Contains(bucket, ":") || len(bucket) < 20 {
			t.Fatalf("unexpected rate-limit bucket shape: %s", bucket)
		}
	}
	if err = rows.Err(); err != nil {
		t.Fatal(err)
	}
}
