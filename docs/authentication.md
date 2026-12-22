# Authentication security contract

- Passwords use Argon2id with a per-user random salt. Passwords, access tokens, refresh tokens and reset tokens are never logged.
- Refresh tokens are opaque, rotated on every use, stored only as hashes, and revoked on replay or logout. Access tokens are short-lived.
- Verification and reset challenges are single-use, expiring, stored only as hashes, and responses remain generic to reduce account enumeration.
- Login and email-send endpoints require per-IP and per-account rate limits, bounded request bodies, deadlines, and constant-shape failure responses.
- Flutter stores session secrets only through platform secure storage. It never stores passwords.
- PostgreSQL is private to the API network. Production requires TLS, backups, restore tests, secret injection, and structured logs with credential redaction.

The backend refuses authentication when PostgreSQL or SMTP is not configured. It does not accept credentials in that state.

## Implementation status

- Argon2id encoding and constant-time verification: implemented in `backend/internal/auth/password.go`.
- Opaque refresh-token generation and SHA-256 storage hashing: implemented in `token.go`.
- Email and password validation: implemented in `validation.go`.
- PostgreSQL session rotation query contract: drafted in `queries.sql`.
- Flutter refresh-token storage: uses platform secure storage in `mobile/lib/core/session_store.dart`.
- Login, refresh, logout, and authenticated session API client: connected through a short-lived access token and secure refresh-token storage.
- Database-backed login and signup rate-limit buckets: implemented with separate IP and account buckets; raw identifiers are hashed before storage.
- Resend verification and reset-code delivery: implemented behind `RESEND_API_KEY` and `RESEND_FROM`; SMTP remains a TLS fallback through `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, and `SMTP_FROM`.
- Email verification endpoint: `POST /v1/auth/verify-email` with `{ "token": "..." }`; the challenge is consumed atomically and expires after 24 hours.
- Password reset: `POST /v1/auth/password-reset/request` and `POST /v1/auth/password-reset/complete`; reset invalidates every existing session and access token.
- Device sessions: authenticated `GET /v1/auth/sessions`, `DELETE /v1/auth/sessions/{id}`, and `POST /v1/auth/logout-all`.
- Refresh replay protection: each refresh operation creates a replacement session and revokes the consumed session in one transaction; revoked/expired refresh tokens cannot be reused.

The PostgreSQL integration test is opt-in through `TEST_DATABASE_URL` and passes against a disposable local PostgreSQL 18 instance. It truncates only the test database tables and does not touch the system database.
