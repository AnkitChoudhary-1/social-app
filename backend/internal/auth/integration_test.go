package auth

import (
	"context"
	"os"
	"path/filepath"
	"testing"
	"time"

	database "social-app/backend/internal/db"
)

func TestAuthenticationLifecyclePostgres(t *testing.T) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL is not configured")
	}
	t.Setenv("DATABASE_URL", url)
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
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
	svc := &Service{DB: pool}
	signup, err := svc.Signup(ctx, "Person@Example.com", "correct horse battery staple")
	if err != nil {
		t.Fatal(err)
	}
	if signup.VerificationToken == "" {
		t.Fatal("verification token missing")
	}
	if _, err = svc.Login(ctx, "person@example.com", "correct horse battery staple", "test", "127.0.0.1:1"); err == nil {
		t.Fatal("unverified account logged in")
	}
	if err = svc.VerifyEmail(ctx, signup.VerificationToken); err != nil {
		t.Fatal(err)
	}
	login, err := svc.Login(ctx, "person@example.com", "correct horse battery staple", "test", "127.0.0.1:1")
	if err != nil {
		t.Fatal(err)
	}
	if login.AccessToken == login.RefreshToken {
		t.Fatal("access and refresh tokens are identical")
	}
	rotated, err := svc.Refresh(ctx, login.RefreshToken, "test", "127.0.0.1:1")
	if err != nil {
		t.Fatal(err)
	}
	userID, err := svc.UserForAccessToken(ctx, rotated.AccessToken)
	if err != nil {
		t.Fatal(err)
	}
	activeSessions, err := svc.Sessions(ctx, userID)
	if err != nil || len(activeSessions) != 1 {
		t.Fatalf("active sessions = %d, err = %v", len(activeSessions), err)
	}
	if err = svc.RevokeSession(ctx, userID, activeSessions[0].ID); err != nil {
		t.Fatal(err)
	}
	if _, err = svc.Refresh(ctx, login.RefreshToken, "test", "127.0.0.1:1"); err == nil {
		t.Fatal("refresh token replay accepted")
	}
	if _, err = svc.UserForAccessToken(ctx, rotated.AccessToken); err == nil {
		t.Fatal("access token survived refresh replay response")
	}
	sessions, err := svc.Sessions(ctx, userID)
	if err != nil || len(sessions) != 0 {
		t.Fatalf("sessions = %d, err = %v", len(sessions), err)
	}
	resetToken, err := svc.RequestPasswordReset(ctx, "person@example.com")
	if err != nil {
		t.Fatal(err)
	}
	if err = svc.ResetPassword(ctx, resetToken, "another correct password"); err != nil {
		t.Fatal(err)
	}
	if _, err = svc.Login(ctx, "person@example.com", "correct horse battery staple", "test", "127.0.0.1:1"); err == nil {
		t.Fatal("old password accepted")
	}
	if _, err = svc.Login(ctx, "person@example.com", "another correct password", "test", "127.0.0.1:1"); err != nil {
		t.Fatal(err)
	}
}
