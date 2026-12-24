# Social App

Flutter Cupertino client and Go/PostgreSQL backend for an Instagram-style social app.

> Built using GPT 6.3 Astra.

Open source under the [MIT License](LICENSE). Security reporting is described in
[SECURITY.md](SECURITY.md), data practices in [PRIVACY.md](PRIVACY.md), the
technical threat model in [docs/security.md](docs/security.md), and release
verification in [docs/release-verification.md](docs/release-verification.md).

## Current milestone

Authentication and the social core are implemented:

- Email/password signup with single-use email verification codes
- Login with short-lived access tokens (10 minutes) and rotating refresh tokens (30 days)
- Password reset codes (30 minutes), which revoke existing sessions and access tokens
- Active-session listing, individual session revocation, logout, and logout-all
- Refresh-token replay detection that revokes the whole session set
- Argon2id password hashing, hashed opaque tokens, database-backed per-IP/per-account/per-user rate limits, and SMTP/Resend delivery
- Production hardening: pinned CI actions with Go/PostgreSQL integration tests, Flutter tests, `govulncheck`, gitleaks, Dependabot, CodeQL (when public), cosign keyless image signatures with provenance/SBOM, `/version`, and a required release signing key for Android
- Automatic profiles (default username `user_<16 hex>`), editable username, display name, bio, and avatar
- Public and private profiles with follow requests: cancellation, inbox pagination, approval/decline, automatic approval when switching back to public, and existing followers retained when going private
- Idempotent follow/unfollow and follower/following/post counts; private profiles restrict posts, follower lists, likers, comments, direct post access, notifications, and image reads to approved followers
- Blocking (removing follows, follow requests, and notifications, and hiding profile/content/activity), reporting users/posts, and bookmarking posts
- User search by username or display name, ranked by exact username, username prefix, display-name prefix, then substring
- Multiple-image carousel posts (up to 10 photos/GIFs per post), animated GIF support (frame-validated, stored verbatim), JPEG/PNG validation (up to 5 MB each), and captions up to 2,200 characters; owners can edit captions
- Comment likes, clickable `@mentions` and `#hashtags`, and `@mention` autocomplete across comments, DMs, and post captions
- Real-time notifications (SSE live banners + Firebase Cloud Messaging off-app push) with **notification edit/delete sync** (data-only FCM updates active DM notifications silently on edit and cancels them on unsend)
- Active Status (live green dot + persisted `last_active_at`) with reciprocal **Show Active Status** privacy toggle in Profile settings
- Rich Instagram-style DMs: instant SSE message delivery, animated typing indicator, swipe-to-reply with haptic threshold, custom Zino hold menu (wink-bubble reactions, spotlight clone, quick grid), reply jump with highlight, `"New messages"` unread divider, photo & **video DMs** (up to 25 MB MP4/MOV/WebM with full-screen playback), and message forwarding with a coral brand-colored sheet
- Post details, authenticated post image retrieval, and paginated liker lists
- Idempotent post likes, like/comment counts on every post, and comments (1–1,000 characters) with keyset pagination and owner-only deletion
- Following feed (self plus followed accounts) and global Explore feed ordered newest first with keyset cursor pagination
- In-app notifications for likes, comments, and new follows, with unread counts, mark-one/mark-all read, and cleanup when likes, follows, comments, or posts are removed
- One-to-one private text messaging: idempotent conversation creation by username, inbox ordered by latest message with unread counts, chronological history with older-message keyset pagination, read receipts, and block-aware thread deletion
- Private Altare U3 media bucket: post images stream through the authenticated, visibility-checked API; avatars use 24-hour presigned URLs
- Flutter Cupertino flows for signup, verification, reset, login, Following/Explore feeds, Discover search, create post, post details/caption editing/likes/comments, Activity notifications with an unread badge, profiles/follow requests/private accounts, follow lists, profile editing with avatar, blocking/reporting, saved posts, active sessions, secure token storage, and a Messages inbox/chat (with unread badge on Feed and Message buttons on profiles)
- Automatic Flutter access-token renewal and startup session restoration

Validation passes with `go test ./...`, `go vet ./...`, `flutter analyze`, and `flutter test`. PostgreSQL integration tests pass against a disposable PostgreSQL 18 instance with `TEST_DATABASE_URL` set.

### Social API

All social endpoints require `Authorization: Bearer <access_token>`:

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/v1/me` | Current profile |
| `PATCH` | `/v1/me` | Update `username`, `display_name`, `bio`, or `is_private` |
| `PUT` / `DELETE` | `/v1/me/avatar` | Upload (`multipart/form-data` field `image`) or remove the current user's avatar |
| `GET` | `/v1/profiles/{username}` | Profile, privacy, follow/request, block, and content-access state |
| `POST` / `DELETE` | `/v1/profiles/{username}/follow` | Follow, request access, unfollow, or cancel a pending request (`204`) |
| `POST` / `DELETE` | `/v1/profiles/{username}/block` | Block or unblock a user (`204`) |
| `GET` | `/v1/profiles/{username}/followers` | Followers list, paginated |
| `GET` | `/v1/profiles/{username}/following` | Following list, paginated |
| `GET` | `/v1/profiles/{username}/posts?limit=&cursor=` | A visible user's posts |
| `GET` | `/v1/follow-requests?limit=&cursor=` | Current user's incoming follow requests, newest first |
| `POST` / `DELETE` | `/v1/follow-requests/{user_id}` | Accept or decline a pending request (`204`) |
| `GET` | `/v1/explore?limit=&cursor=` | Recent visible posts from all accounts |
| `GET` | `/v1/bookmarks?limit=&cursor=` | Current user's visible saved posts |
| `GET` | `/v1/search/users?q=&limit=&cursor=` | Search users by username or display name (1–50 character query) |
| `GET` | `/v1/notifications?limit=&cursor=` | Activity notifications newest first with actor, visible post thumbnail, and comment preview |
| `GET` | `/v1/notifications/unread-count` | Unread notification count (`{"count": n}`) |
| `POST` | `/v1/notifications/read` | Mark one notification read (`{"id": "..."}`) or all read with an empty body (`204`) |
| `GET` | `/v1/events` | Server-Sent Events (SSE) stream for live DM, presence, reaction, read-receipt, notification, and typing updates |
| `POST` / `DELETE` | `/v1/devices` | Register or unregister an FCM device token for push notifications |
| `GET` | `/v1/conversations?limit=&cursor=` | Inbox ordered by latest message with peer profile, active status, last-message preview, and unread count |
| `GET` | `/v1/conversations/unread-count` | Unread direct-message count (`{"count": n}`) |
| `POST` | `/v1/conversations` | Get or create the direct conversation with a username (`{"username": "..."}`) |
| `GET` | `/v1/conversations/{id}` | Conversation metadata and peer profile |
| `GET` | `/v1/conversations/{id}/messages?limit=&cursor=` | Message history newest first with keyset pagination, replies, reactions, and media metadata |
| `POST` | `/v1/conversations/{id}/messages` | Send a message (`{"body": "...", "reply_to_id": "..."}`, 1–2,000 characters) |
| `POST` | `/v1/conversations/{id}/media` | Upload a photo or video DM (`multipart/form-data` field `media` or `image`, up to 25 MB for MP4/MOV/WebM) |
| `GET` | `/v1/messages/{id}/media` | Authenticated, participant-checked photo/video DM bytes (`private, no-store`) |
| `PATCH` | `/v1/messages/{id}` | Sender-only edit for text messages within 15 minutes (`{"body": "..."}`; updates active FCM notification) |
| `DELETE` | `/v1/messages/{id}` | Sender-only unsend (clears body/media, removes S3 object, and cancels active FCM notification) |
| `POST` | `/v1/messages/{id}/forward` | Forward a text, image, video, or shared-post message to another conversation |
| `PUT` / `DELETE` | `/v1/messages/{id}/reaction` | Set (`{"emoji": "..."}`) or remove the viewer's emoji reaction on a message |
| `POST` | `/v1/conversations/{id}/typing` | Broadcast an ephemeral typing indicator to the peer (`204`) |
| `POST` | `/v1/conversations/{id}/read` | Mark incoming messages in a conversation read (`204`) |
| `GET` | `/v1/feed?limit=&cursor=` | Self + followed accounts feed |
| `POST` | `/v1/posts` | Create a post from `multipart/form-data` with `images` (up to 10 photos/GIFs) or `image` and optional `caption` |
| `GET` | `/v1/posts/{id}` | Fetch one visible post |
| `PATCH` | `/v1/posts/{id}` | Owner-only caption update (`{"caption": "..."}`) |
| `GET` | `/v1/posts/{id}/image` | Authenticated, visibility-checked primary post image/GIF bytes (`private, no-store`) |
| `GET` | `/v1/posts/{id}/media/{index}` | Authenticated, visibility-checked carousel media item bytes (`private, no-store`) |
| `DELETE` | `/v1/posts/{id}` | Delete an owned post and its media |
| `POST` / `DELETE` | `/v1/posts/{id}/like` | Like or unlike a post (idempotent, `204`) |
| `GET` | `/v1/posts/{id}/likes?limit=&cursor=` | Paginated list of users who liked a visible post |
| `POST` / `DELETE` | `/v1/posts/{id}/bookmark` | Save or unsave a visible post (idempotent, `204`) |
| `GET` | `/v1/posts/{id}/comments?limit=&cursor=` | List comments oldest first with keyset pagination |
| `POST` | `/v1/posts/{id}/comments` | Add a comment (`{"body": "..."}`, 1–1,000 characters) |
| `PUT` / `DELETE` | `/v1/comments/{id}/like` | Like or unlike a comment (`{"like_count": n}`) |
| `DELETE` | `/v1/comments/{id}` | Delete an owned comment or one on an owned post |
| `POST` | `/v1/reports` | Report a `user`, `post`, or `comment` with a reason |

Page size defaults to 20 (maximum 50). Feed, Explore, bookmarks, profile-post, liker, follow-request, and follower-list cursors are opaque keyset tokens; post/follow lists run descending. Post responses include `like_count`, `comment_count`, `liked`, and `bookmarked`. Post profile models include `is_private`, `follow_requested`, and `can_view_content`; `is_blocked` indicates that the viewer blocked the profile. User search returns profiles ordered by rank then username; its cursor is opaque over `(rank, username)`. Search treats `%` and `_` as literal characters. Errors use `invalid_query` for an empty or overlong query and `invalid_cursor` for a malformed cursor. Notification cursors are opaque keyset tokens ordered by `(created_at, id)` descending.

Private accounts keep their existing followers. Following a private account creates a pending request instead of a follow; cancelling is done by unfollowing. Declining deletes the request; accepting creates the follow and its notification. Switching a private account back to public accepts all eligible pending requests. While a post or account is outside the viewer's visibility, all content routes, likes, comments, bookmarks, follow lists, notifications, and image bytes are filtered or return `404`. Blocks also remove follows, pending requests, and notifications in both directions. Notifications are never created for self-actions; unliking, unfollowing, deleting a comment, or deleting a post removes matching notifications. Notification routes share the `notify-user` rate limit (600 requests per 15 minutes per user).

Direct messages are one-to-one text conversations between active accounts. A pair shares one conversation; creating it is idempotent, and an empty conversation stays hidden from the inbox until the first message is sent. Each user can only see conversations they participate in, and messages are limited to 1–2,000 characters while inbox previews are truncated to 160 characters. Blocking either participant deletes the conversation and its messages, so unblocking starts a fresh empty thread; sends and blocks are serialized so messages cannot slip into a thread being blocked. The Flutter chat polls every 5 seconds while open and marks incoming messages read once loaded. Conversation and read routes share the `message-user` rate limit (1,200 requests per 15 minutes per user), sending uses `message-send` (300), starting conversations uses `conversation-start` (120), and marking read uses `message-read` (600).

Post images are streamed by the API so access can be revoked when privacy or blocks change. The `image_url` value in post and notification payloads is the authenticated `/v1/posts/{id}/image` path, not a reusable storage URL. Because older clients fetched `image_url` directly without authentication, deploy the API update together with the updated APK; old clients will not render post images after the backend switches to authenticated streaming.

## Live API

- Base URL: `https://16.4.64.9.sslip.io`
- Health check: `GET https://16.4.64.9.sslip.io/healthz`
- Build identifier: `GET https://16.4.64.9.sslip.io/version` (returns version and source commit)
- Hosting: AWS EC2 `t4g.small` (ARM64, Ubuntu 26.04 LTS, 20 GiB gp3) in Mumbai (`ap-south-1`), Elastic IP `16.4.64.9`
- Reverse proxy: Caddy 2 (automatic Let's Encrypt HTTPS)
- Database: PostgreSQL 17 (`postgres:17-alpine`) on an isolated Docker network with automatic startup migrations
- Media: private AWS S3 bucket `zino-media-ap-south-1-723718224352` (`ap-south-1`), scoped IAM user `zino-api-s3` with least-privilege bucket access; post and DM images stream through the authenticated, visibility-checked API
- Email: DNSExit SMTP relay (`relay.dnsexit.com:587`, STARTTLS) from `Zino <noreply@isolate.work.gd>`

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
| `S3_ENDPOINT`, `S3_REGION`, `S3_BUCKET`, `S3_FORCE_PATH_STYLE`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` | U3/S3-compatible media storage (injected by `altr u3 attach social-app-media social-app-api`; the bucket is private and post images are streamed by the API after access checks). Without these variables, image posting is disabled and social endpoints return `media_not_configured` for uploads. |
| `LISTEN_ADDR` | API listen address (default `:8080`). |
| `MIGRATIONS_DIR` | Migration directory (default `migrations`; container image uses `/app/migrations`). |
| `TRUST_PROXY` | Set to `1` only behind a reverse proxy that manages `X-Forwarded-For` (enabled in the production image). |
| `PUBLIC_BASE_URL` | Optional HTTPS origin used when generating external share links; derived from the forwarded host/proto when omitted. |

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

The client rejects missing or non-HTTPS API addresses in release mode. The Android project uses application ID `com.ankitchoudhary.socialapp`, label `Social App`, and `INTERNET` permission; app-data backup is disabled.

Release builds are signed with the project's production keystore and no longer fall back to Flutter's debug key. Configure it privately in `mobile/android/key.properties` (gitignored) or with `ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, and `ANDROID_KEY_PASSWORD`; a release build fails fast if the key is missing. Copy `mobile/android/key.properties.example` to start. Keep the keystore and passwords out of git, back them up securely, and verify the APK's certificate against the fingerprint in [docs/release-verification.md](docs/release-verification.md). Replace the default Flutter launcher icon if desired.

## Local development

```sh
# Backend
cd backend
go test ./...
DATABASE_URL='postgres:///social_app?sslmode=disable' go run ./cmd/api
```

## Backend deployment

Build locally with `docker build -t social-app-api .`. The container runs as an unprivileged user and applies migrations from `/app/migrations` at startup. Configure `DATABASE_URL` plus either the `SMTP_*` variables or `RESEND_API_KEY`/`RESEND_FROM` through the deployment platform's encrypted secret store. Never commit `deploy.env`, SMTP passwords, or API keys. Release images embed the commit and version through build arguments; verify them at `GET /version`.

CI (`.github/workflows/build.yml`) tests Go against a disposable PostgreSQL service and runs Flutter analysis/tests plus gitleaks; on `main` it publishes `ghcr.io/ankitchoudhary-1/social-app-api:sha-<commit>`, provenance/SBOM attestations, and a cosign keyless signature. Verify and pin the image digest as described in [docs/release-verification.md](docs/release-verification.md); avoid deploying the mutable `latest` tag. The workflow token is read-only except for the publish/sign job, and all third-party actions are pinned to commit SHAs. After the repository becomes public, CodeQL runs on pushes and pull requests and dependency review runs on pull requests.

PostgreSQL integration tests execute `TRUNCATE ... CASCADE` and therefore must only run against an isolated disposable database:

```sh
TEST_DATABASE_URL='postgres:///social_app_test?sslmode=disable' go test ./... -count=1
```

The HTTP handlers' auth rate-limit test (`backend/cmd/api/auth_limits_test.go`) also requires `TEST_DATABASE_URL` and uses the same disposable database.
