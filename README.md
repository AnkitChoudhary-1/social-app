# Social App

Flutter Cupertino client and Go/PostgreSQL backend for an Instagram-style social app.

## Current milestone

Authentication and the social core are implemented:

- Email/password signup with single-use email verification codes
- Login with short-lived access tokens (10 minutes) and rotating refresh tokens (30 days)
- Password reset codes (30 minutes), which revoke existing sessions and access tokens
- Active-session listing, individual session revocation, logout, and logout-all
- Refresh-token replay detection that revokes the whole session set
- Argon2id password hashing, hashed opaque tokens, database-backed rate limits, and SMTP/Resend delivery
- Automatic profiles (default username `user_<16 hex>`), editable username, display name, and bio
- Idempotent follow/unfollow and follower/following/post counts
- User search by username or display name, ranked by exact username, username prefix, display-name prefix, then substring
- Posts with one JPEG/PNG image (up to 5 MB, validated dimensions) plus a caption of up to 2,200 characters
- Idempotent post likes, like/comment counts on every post, and comments (1–1,000 characters) with keyset pagination and owner-only deletion
- Following feed (self plus followed accounts) ordered newest first with keyset cursor pagination
- In-app notifications for likes, comments, and new follows, with unread counts, mark-one/mark-all read, and cleanup when likes, follows, comments, or posts are removed
- Private Altare U3 media bucket with short-lived presigned image URLs
- Flutter Cupertino flows for signup, verification, reset, login, home feed, Discover user search, create post, likes, comments, Activity notifications with an unread badge, profiles, follow/unfollow, profile editing, post deletion, active sessions, and secure token storage
- Automatic Flutter access-token renewal and startup session restoration

Validation passes with `go test ./...`, `go vet ./...`, `flutter analyze`, and `flutter test`. PostgreSQL integration tests pass against a disposable PostgreSQL 18 instance with `TEST_DATABASE_URL` set.

### Social API

All social endpoints require `Authorization: Bearer <access_token>`:

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/v1/me` | Current profile |
| `PATCH` | `/v1/me` | Update `username`, `display_name`, or `bio` |
| `GET` | `/v1/profiles/{username}` | Profile and relationship state |
| `POST` / `DELETE` | `/v1/profiles/{username}/follow` | Follow or unfollow (idempotent, `204`) |
| `GET` | `/v1/profiles/{username}/posts?limit=&cursor=` | A user's posts |
| `GET` | `/v1/search/users?q=&limit=&cursor=` | Search users by username or display name (1–50 character query) |
| `GET` | `/v1/notifications?limit=&cursor=` | Activity notifications newest first with actor, post thumbnail, and comment preview |
| `GET` | `/v1/notifications/unread-count` | Unread notification count (`{"count": n}`) |
| `POST` | `/v1/notifications/read` | Mark one notification read (`{"id": "..."}`) or all read with an empty body (`204`) |
| `GET` | `/v1/feed?limit=&cursor=` | Self + followed accounts feed |
| `POST` | `/v1/posts` | Create a post from `multipart/form-data` with `image` and optional `caption` |
| `DELETE` | `/v1/posts/{id}` | Delete an owned post and its media |
| `POST` / `DELETE` | `/v1/posts/{id}/like` | Like or unlike a post (idempotent, `204`) |
| `GET` | `/v1/posts/{id}/comments?limit=&cursor=` | List comments oldest first with keyset pagination |
| `POST` | `/v1/posts/{id}/comments` | Add a comment (`{"body": "..."}`, 1–1,000 characters) |
| `DELETE` | `/v1/comments/{id}` | Delete an owned comment |

Page size defaults to 20 (maximum 50). Feed and profile post cursors are opaque keyset tokens ordered by `(created_at, id)` descending; comment cursors run ascending. Post responses include `like_count`, `comment_count`, and the viewer's `liked` flag. User search returns profiles with `is_following` and `is_me`, ordered by rank then username; its cursor is opaque over `(rank, username)`. Search treats `%` and `_` as literal characters. Errors use `invalid_query` for an empty or overlong query and `invalid_cursor` for a malformed search cursor. Notification cursors are opaque keyset tokens ordered by `(created_at, id)` descending. Notifications are never created for self-actions; unliking, unfollowing, deleting a comment, or deleting a post removes the matching notifications. Notification routes share the `notify-user` rate limit (600 requests per 15 minutes per user).

## Live API

- Base URL: `https://social-app-api.go.altare.global`
- Health check: `GET https://social-app-api.go.altare.global/healthz`
- Deployment: Altare Console, team `Default`
- Docker App: `social-app-api` in Prague (`cz-prg`), 512 MB RAM, 50% CPU, 5 GB disk
- Database: Altare managed PostgreSQL `social-app-db` in Asia, 256 MB RAM, 50% CPU, 1 GB disk
- Database credentials: injected into the app by Altare with `sslmode=require`, stored in the platform's encrypted variables
- Media: private Altare U3 bucket `social-app-media` (Europe), attached to the app with encrypted S3 credentials; the API signs uploads/deletes directly with SigV4 and returns presigned image URLs valid for 24 hours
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
- Social core end-to-end: automatic profile creation and validation, idempotent follow/unfollow, upload validation, image upload to private U3, presigned reads, unsigned read rejection, keyset feed and profile pagination, ownership-protected post deletion with media cleanup, and refresh-token rotation on social routes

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
| `S3_ENDPOINT`, `S3_REGION`, `S3_BUCKET`, `S3_FORCE_PATH_STYLE`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` | U3/S3-compatible media storage (injected by `altr u3 attach social-app-media social-app-api`; the bucket is private and images are served via presigned URLs). Without these variables, image posting is disabled and social endpoints return `media_not_configured` for uploads. |
| `LISTEN_ADDR` | API listen address (default `:8080`). |
| `MIGRATIONS_DIR` | Migration directory (default `migrations`; container image uses `/app/migrations`). |
| `TRUST_PROXY` | Set to `1` only behind a reverse proxy that manages `X-Forwarded-For` (enabled in the production image). |

If `DATABASE_URL` or email delivery is not configured, authentication endpoints return `authentication_not_configured` instead of accepting credentials. If media storage is not configured, image uploads return `media_not_configured`.

## Flutter client

Release builds default to the deployed HTTPS API. Debug builds default to `http://127.0.0.1:8080`. Override either with `--dart-define`:

```sh
cd mobile
flutter analyze
flutter test
flutter run --dart-define=API_BASE_URL=http://127.0.0.1:8080

# Release build using the deployed API (default)
flutter build apk --release
# Output: build/app/outputs/flutter-apk/app-release.apk

# Release build pointing at another API
flutter build apk --release --dart-define=API_BASE_URL=https://your-api-host
```

The client rejects missing or non-HTTPS API addresses in release mode. The Android project uses application ID `com.ankitchoudhary.socialapp`, label `Social App`, and `INTERNET` permission; release builds currently fall back to Flutter's debug signing config. Configure a private upload keystore (`android/key.properties` + `.jks`, both ignored by git) before publishing to Google Play, and replace the default Flutter launcher icon if desired.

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
