# Social App

Flutter Cupertino client and Go authentication backend for an Instagram-style social app.

## Current milestone

Authentication security contract and API foundation. The backend requires PostgreSQL and explicit SMTP configuration before production authentication is enabled.

The password, token, validation, SQL contract, and Flutter secure-storage foundations are now present.

They are now installed user-locally for this workspace:

- Go: `/home/ankit/.local/opt/go` (`go1.27.5`)
- Flutter: `/home/ankit/.local/opt/flutter` (`3.50.4`, Dart `3.14.4`)

Validation currently passes with `go test ./...`, `flutter analyze`, and `flutter test`. PostgreSQL is running locally, but it has no `ankit` role, so no database was modified. Create a dedicated database role and set `DATABASE_URL` before starting the API with migrations enabled.

Login, refresh rotation, logout, database-backed rate limits, SMTP verification, password reset, and device-session endpoints are implemented. Signup intentionally returns `authentication_not_configured` until `DATABASE_URL` and SMTP variables are present. Flutter now has Cupertino signup, verification-code, reset-password, login, and active-session flows. PostgreSQL integration testing passes against a disposable local PostgreSQL 18 instance, covering verification, login, refresh replay rejection, session revocation, reset, and new-password login.

## Layout

- `backend/` — Go API and PostgreSQL migrations
- `mobile/` — Flutter Cupertino app
- `docs/` — security and API decisions

## Backend deployment

Build from this directory with `docker build -t social-app-api .`. The container runs as an unprivileged user and applies migrations from `/app/migrations` at startup. Configure `DATABASE_URL`, `RESEND_API_KEY`, and `RESEND_FROM` through the deployment platform's encrypted secret store. Never commit `deploy.env` or API keys.
