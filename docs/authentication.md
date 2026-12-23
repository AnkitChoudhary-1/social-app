# Authentication security contract

- Passwords use Argon2id with a per-user random salt. Passwords, access tokens, refresh tokens and reset tokens are never logged.
- Refresh tokens are opaque, rotated on every use, stored only as hashes, and revoked on replay or logout. Access tokens are short-lived.
- Verification and reset challenges are single-use, expiring, stored only as hashes, and responses remain generic to reduce account enumeration.
- Every auth and session endpoint has per-IP buckets and, where an account or token is supplied, per-account/token buckets (`signup`, `login`, `refresh`, `logout`, password-reset request/complete, email verification, session list/revoke, logout-all). Identifier keys are SHA-256 hashes, so raw emails, IPs, and tokens are never stored in buckets. Auth failures use generic `429 try_again_later`.
- Login and email-send endpoints require bounded JSON bodies (`application/json`, 16 KiB, no trailing JSON values), deadlines, and constant-shape failure responses.
- Flutter stores session secrets only through platform secure storage. It never stores passwords.
- PostgreSQL connections require TLS in production (`sslmode=require` via Altare's managed connection). Production requires backups, restore tests, secret injection, and structured logs with credential redaction.
- Request logs contain only `request_id`, method, matched route pattern (`unmatched` for unknown paths), status, and duration. Raw share-link paths such as `/p/{token}`, query strings, headers, bodies, emails, IPs, and user IDs are not logged; startup database/migration/media failures log generic messages without raw connection or SDK errors. See [`security.md`](security.md) for the threat model and remaining operational gaps.

The backend refuses authentication when PostgreSQL or SMTP is not configured. It does not accept credentials in that state.

## Implementation status

- Argon2id encoding and constant-time verification: implemented in `backend/internal/auth/password.go`.
- Opaque refresh-token generation and SHA-256 storage hashing: implemented in `token.go`.
- Email and password validation: implemented in `validation.go`.
- PostgreSQL session rotation query contract: drafted in `queries.sql`.
- Flutter refresh-token storage: uses platform secure storage in `mobile/lib/core/session_store.dart`.
- Login, refresh, logout, and authenticated session API client: connected through a short-lived access token and secure refresh-token storage.
- Database-backed rate-limit buckets for every auth/session endpoint, with separate IP and hashed account/token buckets (`backend/cmd/api/main.go`, `backend/internal/auth/service.go`); covered by disposable-PostgreSQL handler tests in `backend/cmd/api/auth_limits_test.go`.
- Verification and reset-code delivery: implemented through Resend (`RESEND_API_KEY`, `RESEND_FROM`) or TLS SMTP (`SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_FROM`); Resend takes precedence when its API key is set.
- Email verification endpoint: `POST /v1/auth/verify-email` with `{ "token": "..." }`; the challenge is consumed atomically and expires after 24 hours.
- Password reset: `POST /v1/auth/password-reset/request` and `POST /v1/auth/password-reset/complete`; reset invalidates every existing session and access token.
- Device sessions: authenticated `GET /v1/auth/sessions`, `DELETE /v1/auth/sessions/{id}`, and `POST /v1/auth/logout-all`.
- Refresh replay protection: each refresh operation creates a replacement session and revokes the consumed session in one transaction; revoked/expired refresh tokens cannot be reused.

The PostgreSQL integration tests are opt-in through `TEST_DATABASE_URL` and pass against a disposable PostgreSQL instance. They serialize with a PostgreSQL advisory lock and truncate only the test database tables; never point them at a system or production database.

## Social core security contract

- Every social endpoint requires a valid access token; ownership is checked for post deletion, and profile/post visibility joins active users.
- Profiles are created automatically by a database trigger and backfilled for existing users; usernames are case-insensitive unique `CITEXT` constrained to `^[a-z0-9_]{3,30}$`. Display names and bios are length-limited server-side and in the client.
- Follow/unfollow is idempotent, self-follow is rejected, and follow state is derived from the authenticated viewer. Write endpoints carry per-user database-backed rate limits.
- Image uploads accept only `multipart/form-data` with a single JPEG or PNG up to 5 MB. The server validates magic bytes, decodes image config dimensions, generates random object keys, and rejects oversized bodies before reading them fully.
- Images live in a private Altare U3 bucket. The API never grants public bucket access; it returns freshly generated presigned S3 URLs (24-hour lifetime, path-style SigV4) so media is only readable through short-lived links. Uploads and deletes are signed directly by the API with SigV4 using encrypted credentials injected into the app only. The API deliberately avoids the AWS SDK for U3 because Altare U3 rejects the SDK's `Accept-Encoding` header and presigned checksum mode.
- Feed and per-user post lists use keyset cursor pagination on `(created_at, id)` with a bounded page size to avoid offset scans and deep-page cost at 1,000–2,000 users.
- Deleting a post removes its database row and best-effort deletes the stored image; failed storage cleanup is logged without exposing object contents or credentials.

## Deployment verification

Deployed at `https://social-app-api.go.altare.global` as an Altare Docker App with managed PostgreSQL and DNSExit SMTP relay delivery from `Social App <noreply@isolate.work.gd>`.

Verified against the deployed stack:

- Signup returns a generic accepted response and the relay delivers a verification code.
- Single-use verification activates login; unverified accounts cannot log in.
- Login issues a 10-minute access token and a 30-day refresh token.
- Refresh rotates both tokens, revokes the old access token, and rejects replay of the consumed refresh token by revoking the account's sessions.
- Password reset delivers a 30-minute code through the relay, invalidates old sessions and access tokens, rejects the old password, and accepts the new password.
- Logout and logout-all revoke sessions and access tokens.
- Rate-limit buckets record hashed client IPs resolved from the proxy chain.
- The container applies migrations at startup and `/healthz` returns `200` with security headers.
- Social core: profiles auto-create and validate edits, follow/unfollow is idempotent and rejects self-follow, invalid image/caption/size uploads are rejected, images upload to private U3 and are readable only through presigned URLs, feed/per-user keyset pagination works, malformed cursors and limits are rejected, owned posts delete with their U3 objects while non-owners receive `404`, and refresh rotation continues to work on social routes.

The production sending domain `isolate.work.gd` has SPF, DKIM, and DMARC records verified in DNSExit. The DNSExit free relay plan is limited to 25 emails per day; raise the relay limit before onboarding 1,000–2,000 users, and monitor deliverability while the domain builds reputation. Resend remains supported for a later custom-domain setup.
