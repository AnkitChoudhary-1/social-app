-- Login must select by normalized email and active status, then verify Argon2id
-- in application code. Do not put password comparison in SQL.
-- name: FindUserForLogin :one
SELECT id, email, password_hash, status, email_verified_at
FROM users WHERE email = $1 LIMIT 1;

-- name: InsertSession :one
INSERT INTO auth_sessions
  (user_id, refresh_token_hash, user_agent, ip_hash, expires_at)
VALUES ($1, $2, $3, $4, $5)
RETURNING id, expires_at;

-- Refresh rotation must revoke the old row and insert the replacement in one
-- transaction. A failed UPDATE means the token was expired, revoked, or replayed.
-- name: RevokeRefreshToken :one
UPDATE auth_sessions SET revoked_at = now(), replaced_by = $2, last_used_at = now()
WHERE refresh_token_hash = $1 AND revoked_at IS NULL AND expires_at > now()
RETURNING user_id;
