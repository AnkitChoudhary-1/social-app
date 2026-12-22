# Social App

Flutter Cupertino client and Go/PostgreSQL authentication backend for an Instagram-style social app.

## Current milestone

Authentication is implemented and deployed end to end:

- Email/password signup with single-use email verification codes
- Login with short-lived access tokens (10 minutes) and rotating refresh tokens (30 days)
- Password reset codes (30 minutes), which revoke existing sessions and access tokens
- Active-session listing, individual session revocation, logout, and logout-all
- Refresh-token replay detection that revokes the whole session set
- Argon2id password hashing, hashed opaque tokens, database-backed rate limits, and SMTP/Resend delivery
- Flutter Cupertino flows for signup, verification, reset, login, active sessions, and secure token storage
- Automatic Flutter access-token renewal and startup session restoration

Validation passes with `go test ./...`, `go vet ./...`, `flutter analyze`, and `flutter test`. PostgreSQL integration tests pass against a disposable PostgreSQL 18 instance with `TEST_DATABASE_URL` set.

## Live API

- Base URL: `https://social-app-api.go.altare.global`
- Health check: `GET https://social-app-api.go.altare.global/healthz`
- Deployment: Altare Console, team `Default`
- Docker App: `social-app-api` in Prague (`cz-prg`), 512 MB RAM, 50% CPU, 5 GB disk
- Database: Altare managed PostgreSQL `social-app-db` in Asia, 256 MB RAM, 50% CPU, 1 GB disk
- Database credentials: injected into the app by Altare with `sslmode=require`, stored in the platform's encrypted variables
- Image: `ghcr.io/ankitchoudhary-1/social-app-api:latest`, built and published by GitHub Actions
- Email: DNSExit SMTP relay (`relay.dnsexit.com:587`, STARTTLS) from `Social App <noreply@isolate.work.gd>` using encrypted `SMTP_*` variables
- Sending domain: `isolate.work.gd` from DNSExit with SPF (`v=spf1 include:dnsexit.com -all`), DKIM (`relay._domainkey`), and DMARC (`p=none`) configured

Verified against the deployed API and managed database:

- Signup, verification-code delivery through the DNSExit relay, verification, login, and active-session listing
- Access-token renewal with refresh-token rotation and old-access revocation
- Refresh-token replay rejection and full session-set revocation
- Password-reset delivery through the DNSExit relay, password change, old-password rejection, and old-session revocation
- Logout and logout-all revocation
- Automatic migrations at container startup and `GET /healthz`

Email was switched from Resend's testing sender because Resend rejects free public domains such as `work.gd`. The DNSExit relay free plan currently allows 25 emails per day with unlimited sender addresses and domains; upgrade the relay plan before scaling to 1,000–2,000 users. Initial mail from a new domain may be filtered to spam until the domain builds reputation; marking legitimate mail as not spam and upgrading to a higher-volume relay plan helps. Resend support remains available if a verified custom domain is added later and `RESEND_API_KEY`/`RESEND_FROM` are configured (Resend takes precedence over SMTP when an API key is set).

## Layout

- `backend/` — Go API and PostgreSQL migrations
- `mobile/` — Flutter Cupertino app
- `docs/` — security and API decisions
- `Dockerfile` — production API image (unprivileged user, migrations included, `/healthz` health check)

## Configuration

The API reads secrets from the environment; never commit them.

| Variable | Purpose |
| --- | --- |
| `DATABASE_URL` | PostgreSQL connection string. Required for authentication. |
| `RESEND_API_KEY` | Optional Resend sending API key. When set, Resend is used instead of SMTP. |
| `RESEND_FROM` | Verified Resend sender, for example `Social App <noreply@your-domain>`. |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_FROM` | TLS SMTP delivery when Resend is not configured (production uses DNSExit: `relay.dnsexit.com`, port `587`, sender `Social App <noreply@isolate.work.gd>`). |
| `LISTEN_ADDR` | API listen address (default `:8080`). |
| `MIGRATIONS_DIR` | Migration directory (default `migrations`; container image uses `/app/migrations`). |
| `TRUST_PROXY` | Set to `1` only behind a reverse proxy that manages `X-Forwarded-For` (enabled in the production image). |

If `DATABASE_URL` or email delivery is not configured, authentication endpoints return `authentication_not_configured` instead of accepting credentials.

## Flutter client

Release builds default to the deployed HTTPS API. Debug builds default to `http://127.0.0.1:8080`. Override either with `--dart-define`:

```sh
cd mobile
flutter analyze
flutter test
flutter run --dart-define=API_BASE_URL=http://127.0.0.1:8080

# Release build using the deployed API
flutter build apk

# Release build pointing at another API
flutter build apk --dart-define=API_BASE_URL=https://your-api-host
```

The client rejects missing or non-HTTPS API addresses in release mode.

## Local development

```sh
# Backend
cd backend
go test ./...
DATABASE_URL='postgres:///social_app?sslmode=disable' go run ./cmd/api
```

## Backend deployment

Build locally with `docker build -t social-app-api .`. The container runs as an unprivileged user and applies migrations from `/app/migrations` at startup. Configure `DATABASE_URL` plus either the `SMTP_*` variables or `RESEND_API_KEY`/`RESEND_FROM` through the deployment platform's encrypted secret store. Never commit `deploy.env`, SMTP passwords, or API keys.

PostgreSQL integration tests execute `TRUNCATE ... CASCADE` and therefore must only run against an isolated disposable database:

```sh
TEST_DATABASE_URL='postgres:///social_app_test?sslmode=disable' go test ./... -count=1
```
