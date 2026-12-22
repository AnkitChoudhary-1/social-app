package auth

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"net"
	"strings"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

type Service struct{ DB *pgxpool.Pool }

const (
	accessLifetime  = 10 * time.Minute
	refreshLifetime = 30 * 24 * time.Hour
)

type SignupResult struct {
	UserID            string
	VerificationToken string
}
type LoginResult struct {
	AccessToken, RefreshToken         string
	AccessExpiresAt, RefreshExpiresAt time.Time
}

type SessionInfo struct {
	ID         string     `json:"id"`
	UserAgent  string     `json:"user_agent"`
	CreatedAt  time.Time  `json:"created_at"`
	LastUsedAt *time.Time `json:"last_used_at,omitempty"`
	ExpiresAt  time.Time  `json:"expires_at"`
}

// Signup creates an unverified user and a single-use verification challenge.
// The caller must deliver the challenge through a configured email provider;
// this method returns the token only to that trusted delivery layer.
func (s *Service) Signup(ctx context.Context, email, password string) (SignupResult, error) {
	email, err := NormalizeEmail(email)
	if err != nil {
		return SignupResult{}, err
	}
	if err = ValidatePassword(password); err != nil {
		return SignupResult{}, err
	}
	hash, err := HashPassword(password)
	if err != nil {
		return SignupResult{}, err
	}
	challenge, err := NewOpaqueToken(32)
	if err != nil {
		return SignupResult{}, err
	}
	var result SignupResult
	tx, err := s.DB.Begin(ctx)
	if err != nil {
		return result, err
	}
	defer tx.Rollback(ctx)
	if err = tx.QueryRow(ctx, `INSERT INTO users(email,password_hash) VALUES($1,$2) RETURNING id`, email, hash).Scan(&result.UserID); err != nil {
		// Keep the public HTTP response generic. The handler may log a typed
		// duplicate internally without revealing whether an account exists.
		return result, err
	}
	if _, err = tx.Exec(ctx, `INSERT INTO auth_challenges(user_id,email,kind,token_hash,expires_at) VALUES($1,$2,'verify_email',$3,now()+interval '24 hours')`, result.UserID, email, TokenHash(challenge)); err != nil {
		return result, err
	}
	if err = tx.Commit(ctx); err != nil {
		return result, err
	}
	result.VerificationToken = challenge
	return result, nil
}

// Allow consumes one request from a fixed database bucket. Buckets should be
// hashes of IP/email values, never raw identifiers. This works across API
// processes and does not require an in-memory rate limiter or Redis.
func (s *Service) Allow(ctx context.Context, bucket string, maximum int, window time.Duration) (bool, error) {
	if maximum < 1 || window <= 0 {
		return false, fmt.Errorf("invalid rate limit")
	}
	var allowed bool
	seconds := int(window / time.Second)
	err := s.DB.QueryRow(ctx, `
INSERT INTO auth_rate_limits(bucket, attempts, window_started_at) VALUES($1, 1, now())
ON CONFLICT(bucket) DO UPDATE SET
  attempts = CASE WHEN now() >= auth_rate_limits.window_started_at + make_interval(secs => $3)
                  THEN 1 ELSE auth_rate_limits.attempts + 1 END,
  window_started_at = CASE WHEN now() >= auth_rate_limits.window_started_at + make_interval(secs => $3)
                           THEN now() ELSE auth_rate_limits.window_started_at END
RETURNING attempts <= $2`, bucket, maximum, seconds).Scan(&allowed)
	return allowed, err
}

func (s *Service) VerifyEmail(ctx context.Context, rawToken string) error {
	if len(rawToken) < 40 {
		return fmt.Errorf("invalid verification token")
	}
	tx, err := s.DB.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)
	var userID string
	err = tx.QueryRow(ctx, `UPDATE auth_challenges SET consumed_at=now() WHERE token_hash=$1 AND kind='verify_email' AND consumed_at IS NULL AND expires_at>now() RETURNING user_id`, TokenHash(rawToken)).Scan(&userID)
	if err != nil {
		return fmt.Errorf("invalid verification token")
	}
	if _, err = tx.Exec(ctx, `UPDATE users SET email_verified_at=now(),updated_at=now() WHERE id=$1`, userID); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

func (s *Service) RequestPasswordReset(ctx context.Context, email string) (string, error) {
	email, err := NormalizeEmail(email)
	if err != nil {
		return "", nil
	}
	var userID string
	if err = s.DB.QueryRow(ctx, `SELECT id FROM users WHERE email=$1 AND status='active'`, email).Scan(&userID); err != nil {
		// Unknown addresses intentionally have the same successful public result.
		return "", nil
	}
	token, err := NewOpaqueToken(32)
	if err != nil {
		return "", err
	}
	_, err = s.DB.Exec(ctx, `UPDATE auth_challenges SET consumed_at=now() WHERE email=$1 AND kind='password_reset' AND consumed_at IS NULL`, email)
	if err != nil {
		return "", err
	}
	_, err = s.DB.Exec(ctx, `INSERT INTO auth_challenges(user_id,email,kind,token_hash,expires_at) VALUES($1,$2,'password_reset',$3,now()+interval '30 minutes')`, userID, email, TokenHash(token))
	return token, err
}

func (s *Service) ResetPassword(ctx context.Context, rawToken, password string) error {
	if len(rawToken) < 40 {
		return fmt.Errorf("invalid reset token")
	}
	if err := ValidatePassword(password); err != nil {
		return err
	}
	hash, err := HashPassword(password)
	if err != nil {
		return err
	}
	tx, err := s.DB.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)
	var userID string
	err = tx.QueryRow(ctx, `UPDATE auth_challenges SET consumed_at=now() WHERE token_hash=$1 AND kind='password_reset' AND consumed_at IS NULL AND expires_at>now() RETURNING user_id`, TokenHash(rawToken)).Scan(&userID)
	if err != nil {
		return fmt.Errorf("invalid reset token")
	}
	if _, err = tx.Exec(ctx, `UPDATE users SET password_hash=$1,updated_at=now() WHERE id=$2 AND status='active'`, hash, userID); err != nil {
		return err
	}
	if _, err = tx.Exec(ctx, `UPDATE auth_sessions SET revoked_at=COALESCE(revoked_at,now()) WHERE user_id=$1`, userID); err != nil {
		return err
	}
	if _, err = tx.Exec(ctx, `UPDATE auth_access_tokens SET revoked_at=COALESCE(revoked_at,now()) WHERE user_id=$1`, userID); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

func (s *Service) Login(ctx context.Context, email, password, userAgent, remoteAddr string) (LoginResult, error) {
	email, err := NormalizeEmail(email)
	if err != nil {
		return LoginResult{}, fmt.Errorf("invalid credentials")
	}
	var id, encoded, status string
	var verified *time.Time
	err = s.DB.QueryRow(ctx, `SELECT id,password_hash,status,email_verified_at FROM users WHERE email=$1`, email).Scan(&id, &encoded, &status, &verified)
	if err != nil {
		return LoginResult{}, fmt.Errorf("invalid credentials")
	}
	ok, err := VerifyPassword(password, encoded)
	if err != nil || !ok || status != "active" || verified == nil {
		return LoginResult{}, fmt.Errorf("invalid credentials")
	}
	refresh, err := NewOpaqueToken(48)
	if err != nil {
		return LoginResult{}, err
	}
	access, err := NewOpaqueToken(32)
	if err != nil {
		return LoginResult{}, err
	}
	now := time.Now().UTC()
	accessExpiry := now.Add(accessLifetime)
	refreshExpiry := now.Add(refreshLifetime)
	var sessionID string
	err = s.DB.QueryRow(ctx, `INSERT INTO auth_sessions(user_id,refresh_token_hash,user_agent,ip_hash,expires_at) VALUES($1,$2,$3,$4,$5) RETURNING id`, id, TokenHash(refresh), trim(userAgent, 512), hashIP(remoteAddr), refreshExpiry).Scan(&sessionID)
	if err != nil {
		return LoginResult{}, err
	}
	_, err = s.DB.Exec(ctx, `INSERT INTO auth_access_tokens(token_hash,user_id,session_id,expires_at) VALUES($1,$2,$3,$4)`, TokenHash(access), id, sessionID, accessExpiry)
	if err != nil {
		return LoginResult{}, err
	}
	return LoginResult{AccessToken: access, RefreshToken: refresh, AccessExpiresAt: accessExpiry, RefreshExpiresAt: refreshExpiry}, nil
}

func (s *Service) Refresh(ctx context.Context, rawRefresh, userAgent, remoteAddr string) (LoginResult, error) {
	if len(rawRefresh) < 40 {
		return LoginResult{}, fmt.Errorf("invalid refresh token")
	}
	tx, err := s.DB.Begin(ctx)
	if err != nil {
		return LoginResult{}, err
	}
	defer tx.Rollback(ctx)
	var userID string
	var unusable bool
	if err = tx.QueryRow(ctx, `SELECT s.user_id,(s.revoked_at IS NOT NULL OR s.expires_at<=now() OR u.status<>'active' OR u.email_verified_at IS NULL) FROM auth_sessions s JOIN users u ON u.id=s.user_id WHERE s.refresh_token_hash=$1 FOR UPDATE`, TokenHash(rawRefresh)).Scan(&userID, &unusable); err != nil {
		return LoginResult{}, fmt.Errorf("invalid refresh token")
	}
	if unusable {
		// Reuse of a rotated token is treated as credential theft. Revoke the
		// entire account session set, including the attacker's replacement.
		if _, err = tx.Exec(ctx, `UPDATE auth_sessions SET revoked_at=COALESCE(revoked_at,now()) WHERE user_id=$1`, userID); err != nil {
			return LoginResult{}, err
		}
		if _, err = tx.Exec(ctx, `UPDATE auth_access_tokens SET revoked_at=COALESCE(revoked_at,now()) WHERE user_id=$1`, userID); err != nil {
			return LoginResult{}, err
		}
		if err = tx.Commit(ctx); err != nil {
			return LoginResult{}, err
		}
		return LoginResult{}, fmt.Errorf("refresh token replay detected")
	}
	newRefresh, err := NewOpaqueToken(48)
	if err != nil {
		return LoginResult{}, err
	}
	newAccess, err := NewOpaqueToken(32)
	if err != nil {
		return LoginResult{}, err
	}
	now := time.Now().UTC()
	accessExpiry := now.Add(accessLifetime)
	refreshExpiry := now.Add(refreshLifetime)
	var newSession string
	if err = tx.QueryRow(ctx, `INSERT INTO auth_sessions(user_id,refresh_token_hash,user_agent,ip_hash,expires_at) VALUES($1,$2,$3,$4,$5) RETURNING id`, userID, TokenHash(newRefresh), trim(userAgent, 512), hashIP(remoteAddr), refreshExpiry).Scan(&newSession); err != nil {
		return LoginResult{}, err
	}
	if _, err = tx.Exec(ctx, `UPDATE auth_sessions SET revoked_at=now(),replaced_by=$1,last_used_at=now() WHERE refresh_token_hash=$2 AND revoked_at IS NULL`, newSession, TokenHash(rawRefresh)); err != nil {
		return LoginResult{}, err
	}
	if _, err = tx.Exec(ctx, `INSERT INTO auth_access_tokens(token_hash,user_id,session_id,expires_at) VALUES($1,$2,$3,$4)`, TokenHash(newAccess), userID, newSession, accessExpiry); err != nil {
		return LoginResult{}, err
	}
	if err = tx.Commit(ctx); err != nil {
		return LoginResult{}, err
	}
	return LoginResult{AccessToken: newAccess, RefreshToken: newRefresh, AccessExpiresAt: accessExpiry, RefreshExpiresAt: refreshExpiry}, nil
}

func (s *Service) Logout(ctx context.Context, rawRefresh string) error {
	_, err := s.DB.Exec(ctx, `WITH revoked AS (UPDATE auth_sessions SET revoked_at=COALESCE(revoked_at,now()) WHERE refresh_token_hash=$1 RETURNING id) UPDATE auth_access_tokens SET revoked_at=COALESCE(revoked_at,now()) WHERE session_id IN (SELECT id FROM revoked)`, TokenHash(rawRefresh))
	return err
}
func (s *Service) LogoutAll(ctx context.Context, userID string) error {
	_, err := s.DB.Exec(ctx, `UPDATE auth_sessions SET revoked_at=COALESCE(revoked_at,now()) WHERE user_id=$1`, userID)
	if err == nil {
		_, err = s.DB.Exec(ctx, `UPDATE auth_access_tokens SET revoked_at=COALESCE(revoked_at,now()) WHERE user_id=$1`, userID)
	}
	return err
}

func (s *Service) UserForAccessToken(ctx context.Context, rawToken string) (string, error) {
	if len(rawToken) < 40 {
		return "", fmt.Errorf("invalid access token")
	}
	var userID string
	err := s.DB.QueryRow(ctx, `SELECT a.user_id FROM auth_access_tokens a JOIN auth_sessions s ON s.id=a.session_id AND s.user_id=a.user_id JOIN users u ON u.id=a.user_id WHERE a.token_hash=$1 AND a.revoked_at IS NULL AND a.expires_at>now() AND s.revoked_at IS NULL AND s.expires_at>now() AND u.status='active' AND u.email_verified_at IS NOT NULL`, TokenHash(rawToken)).Scan(&userID)
	if err != nil {
		return "", fmt.Errorf("invalid access token")
	}
	return userID, nil
}

func (s *Service) Sessions(ctx context.Context, userID string) ([]SessionInfo, error) {
	rows, err := s.DB.Query(ctx, `SELECT id,user_agent,created_at,last_used_at,expires_at FROM auth_sessions WHERE user_id=$1 AND revoked_at IS NULL AND expires_at>now() ORDER BY last_used_at DESC NULLS LAST,created_at DESC`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	result := make([]SessionInfo, 0)
	for rows.Next() {
		var item SessionInfo
		if err = rows.Scan(&item.ID, &item.UserAgent, &item.CreatedAt, &item.LastUsedAt, &item.ExpiresAt); err != nil {
			return nil, err
		}
		result = append(result, item)
	}
	return result, rows.Err()
}

func (s *Service) RevokeSession(ctx context.Context, userID, sessionID string) error {
	_, err := s.DB.Exec(ctx, `WITH revoked AS (UPDATE auth_sessions SET revoked_at=COALESCE(revoked_at,now()) WHERE id=$1 AND user_id=$2 RETURNING id) UPDATE auth_access_tokens SET revoked_at=COALESCE(revoked_at,now()) WHERE session_id IN (SELECT id FROM revoked)`, sessionID, userID)
	return err
}
func hashIP(raw string) []byte {
	host, _, err := net.SplitHostPort(raw)
	if err != nil {
		host = raw
	}
	sum := sha256.Sum256([]byte(host))
	return sum[:]
}
func trim(value string, max int) string {
	value = strings.TrimSpace(value)
	if len(value) > max {
		return value[:max]
	}
	return value
}
func DuplicateUser(err error) bool {
	return strings.Contains(strings.ToLower(err.Error()), "duplicate key")
}
func tokenID(token string) string { return hex.EncodeToString(TokenHash(token)) }
