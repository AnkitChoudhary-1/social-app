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
- Email: Resend HTTPS API using encrypted `RESEND_API_KEY`; `RESEND_FROM` is currently `onboarding@resend.dev` for testing

Verified against the deployed API and managed database:

- Signup, real Resend verification delivery, verification, login, and active-session listing
- Access-token renewal with refresh-token rotation and old-access revocation
- Refresh-token replay rejection and full session-set revocation
- Password-reset delivery, password change, old-password rejection, and old-session revocation
- Logout and logout-all revocation
- Automatic migrations at container startup and `GET /healthz`

`onboarding@resend.dev` can only deliver to the Resend account owner's address. Real multi-user signup requires a verified sending domain in Resend; after verifying one, update the encrypted `RESEND_FROM` variable and restart the app.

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
| `RESEND_API_KEY` | Resend sending API key. |
| `RESEND_FROM` | Verified sender, for example `Social App <noreply@your-domain>` or `onboarding@resend.dev` for testing. |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_FROM` | Optional TLS SMTP fallback when Resend is not configured. |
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

Build locally with `docker build -t social-app-api .`. The container runs as an unprivileged user and applies migrations from `/app/migrations` at startup. Configure `DATABASE_URL`, `RESEND_API_KEY`, and `RESEND_FROM` through the deployment platform's encrypted secret store. Never commit `deploy.env` or API keys.

PostgreSQL integration tests execute `TRUNCATE ... CASCADE` and therefore must only run against an isolated disposable database:

```sh
TEST_DATABASE_URL='postgres:///social_app_test?sslmode=disable' go test ./... -count=1
```
