# Security architecture and threat model

Last reviewed: 2026-12-23

This document explains how the open-source Social App is put together, what it
does and does not protect against, and what remains to be hardened. It is meant
to be read alongside [`../SECURITY.md`](../SECURITY.md),
[`../PRIVACY.md`](../PRIVACY.md), and
[`release-verification.md`](release-verification.md).

## 1. Components and trust boundaries

| Component | Trust boundary | Notes |
| --- | --- | --- |
| Flutter app (`mobile/`) | User's device | Stores session tokens in platform secure storage; does not store passwords. Release builds reject non-HTTPS API URLs. Not trusted by the API. |
| Go API (`backend/`) | Server | Authenticates every `/v1` request, applies visibility rules, validates input, streams private media, serves public share previews. |
| PostgreSQL | Server data store | Source of truth for users, content, messages, sessions, reports, rate limits, and share-link hashes. |
| Altare U3 bucket | Server media store | Private bucket. Post images stream through the API after authorization; avatars use 24-hour presigned URLs. |
| SMTP/Resend | Outbound email | Receives recipient address and verification/reset code. SMTP uses STARTTLS. |
| GitHub Actions + GHCR | Build and release | Builds/test API image with pinned actions, then signs the digest with cosign keyless/OIDC. |
| Altare console | Operator plane | Maintains encrypted environment variables, database, media, and deployment configuration. Administrators can access data. |

Data flow for a normal request: app → HTTPS reverse proxy/Altare → Go API →
PostgreSQL and, when needed, U3 or email. Share preview pages at `/p/{token}`
are intentionally unauthenticated: possession of the opaque token grants access
to that one public post until expiry, revocation, deletion, or the account
becoming private/inactive.

### Threat model summary

Defended against:

- Password database disclosure (Argon2id, per-user salts)
- Session-token and reset-token database disclosure (only SHA-256 hashes stored)
- Stolen refresh-token reuse (rotation plus whole-account session revocation on replay)
- Unauthenticated access to private accounts, blocked users, media, direct
  messages, or non-public share targets (checked in SQL on each route)
- Authorization bugs between users (ownership checks, centralized visibility
  helper, server-side validation of targets and inputs)
- Uploaded-image metadata leaks and malicious image payloads (format/magic
  checks, size/pixel limits, full decode, re-encode without EXIF/GPS/text chunks)
- Credential stuffing and abuse (per-IP + per-account rate limits, hashed buckets)
- Accidental secret commits and vulnerable dependencies (gitleaks, govulncheck,
  Dependabot, pinned workflow actions)
- Tampered releases (immutable image digest, cosign signature/provenance/SBOM,
  Android production signing key, `/version` commit reporting)

Not defended against:

- **A compromised server, database, operator account, or device.** An operator
  with database/bucket access can read posts, captions, images, DMs, reports, and
  metadata. DMs are not end-to-end encrypted.
- **Malicious clients or screenshots.** Content visible to a viewer can be copied.
- **Metadata analysis.** The server sees who talks to whom, timestamps, message
  sizes, request patterns, and approximate network origin in hashed rate limits
  and session metadata.
- **Distributed denial of service.** Rate limits are per-IP/per-account/per-user
  abuse controls, not a guarantee against botnets or bandwidth floods.
- **Content authenticity.** Any user can post claims; reports are reviewed
  manually and there is no automated provenance or moderation pipeline.
- **Physical device compromise or malware on an unlocked device.**

## 2. Authentication and sessions

- Passwords: 12–1,024 Unicode code points, hashed with Argon2id (`m=65536` KiB,
  `t=3`, `p=2`, 16-byte random salt, 32-byte output), compared in constant time
  (`backend/internal/auth/password.go`).
- Access tokens: 32 random bytes, base64url encoded, 10-minute lifetime, stored
  as SHA-256 hashes linked to a session.
- Refresh tokens: 48 random bytes, 30-day lifetime, opaque, stored only as
  hashes. Every refresh creates a new session/token and revokes the old one.
  Reusing a rotated or revoked refresh token revokes all sessions and access
  tokens for that account.
- Email verification: 32-byte token, SHA-256 hash, single-use, 24-hour expiry.
- Password reset: 32-byte token, SHA-256 hash, single-use, 30-minute expiry;
  completing reset revokes all sessions and access tokens.
- Both signup and password-reset responses are generic (`202 check_email`) so
  unknown addresses and duplicates are not disclosed. Login failures are generic
  `401 invalid_credentials`.
- Flutter keeps access and refresh tokens in `flutter_secure_storage`; Android
  backup is disabled. The app clears all tokens on sign-out and handles
  refresh/replay failure by returning to sign-in.
- Limitations: no TOTP/passkeys or step-up auth yet; email ownership is the only
  recovery factor; login rate limits rely on the reverse proxy providing a usable
  client IP (`TRUST_PROXY=1`).

## 3. Authorization and privacy

- Every `/v1` endpoint requires a valid, unrevoked access token whose session,
  expiry, user status (`active`), and verified email are checked in SQL.
- Visibility is centralized in the PostgreSQL function `can_view_content(viewer,
  owner_id)` (migration `007`): active owner, no block in either direction, and
  either owner is public, viewer is the owner, or viewer is an approved follower.
  Posts, media, comments, likers, bookmarks, notifications, follows, and search
  use this boundary.
- Private profiles use explicit follow requests. Switching back to public
  accepts pending eligible requests; existing followers are retained.
- Blocks remove follows, pending requests, notifications, and shared DM threads
  in both directions; block/unblock and message send/start operations serialize
  on the relationship lock so races cannot leave a conversation behind.
- Direct-message read/send paths re-check that the conversation includes the
  caller, the caller is active, the peer is active, and neither participant has
  blocked the other. A regression test covers both UUID orderings of a pair.
- Post edit/delete, comment delete, share-link revocation, and avatar edits are
  owner-scoped. Non-owners receive `404` for missing or hidden resources.
- Share links use 32-byte random tokens, stored only as SHA-256 hashes, with a
  7-day expiry. They only resolve while the post exists, the token is unrevoked,
  and the author account is active and public. Post owners can revoke all links;
  deleting the post or going private also disables them.
- Limits: cursor parsing is strict; page sizes are bounded (default 20, max 50);
  text fields are length- and control-character-validated server-side.

## 4. Rate limits and abuse controls

Authentication limits are fixed-window counters stored in PostgreSQL
(`auth_rate_limits`), keyed by SHA-256 of a normalized identifier and label, so
raw emails, IPs, and tokens are not stored in buckets. Limits in the current
code (`backend/cmd/api/main.go`):

| Action | Bucket and limit |
| --- | --- |
| Signup | IP: 5 / 15 min; email: 5 / 15 min |
| Login | IP: 20 / 15 min; email: 10 / 15 min |
| Refresh | IP: 600 / 15 min; refresh token: 20 / 15 min |
| Logout | IP: 120 / 15 min |
| Password reset request | IP: 5 / 15 min; email: 3 / 15 min |
| Password reset complete | IP: 20 / 15 min; reset token: 10 / 15 min |
| Verify email | IP: 20 / 15 min; verification token: 10 / 15 min |
| Session list / revoke / logout-all | User: 120 / 60 / 30 per 15 min |

Social write routes use per-user buckets: for example posts 30, caption edits 60,
likes 600, comments 120, follows 120, blocks 60, bookmarks 300, reports 30,
shares 120, and share-link revocations 60 per 15 minutes. Direct messages use
1,200 read/list requests, 300 sends, 120 conversation starts, and 600 read-marks
per 15 minutes per user. Uploads are additionally capped at 5 MB.

Operational notes:

- `TRUST_PROXY=1` is enabled in the container. The server reads the right-most
  valid IP in `X-Forwarded-For`. It must only run behind a proxy that overwrites
  or appends that header; exposing it directly allows IP spoofing for limits.
- `auth_rate_limits` rows are not currently pruned. Monitor table growth; a
  scheduled prune is a small follow-up.
- Rate-limit database errors fail closed with `429 try_again_later`.

## 5. Media and content handling

- Image uploads accept a single JPEG or PNG up to 5 MB. The server checks magic
  bytes/content type, restricts dimensions to 12,000 px per side and 50 million
  pixels, fully decodes the image, and re-encodes it (JPEG quality 88 or PNG) to
  reject corrupt payloads and strip EXIF/GPS/text metadata before storage.
- Object keys are random (`posts/<32 hex>.<ext>`, `avatars/<32 hex>.<ext>`).
- Post images are fetched through authenticated `/v1/posts/{id}/image` endpoints
  that enforce visibility and return `Cache-Control: private, no-store`. The U3
  bucket stays private; storage credentials stay in the API process.
- Avatars use presigned URLs valid for up to 24 hours; the bucket is still private.
- Shared-public-post image responses are available only through a valid share
  token and re-check active/public/revoked conditions on each request.
- Shared post HTML escapes caption/author values and sets a restrictive CSP
  (`default-src 'none'; img-src 'self'; style-src 'unsafe-inline'`).
- Limitations: images are user content; there is no malware scanner or CSAM
  detection service integrated. Reports are handled manually. Media at rest is
  protected by the hosting provider's storage controls, not application-level
  client-side encryption.

## 6. Transport, headers, and request handling

- Release Flutter builds require an `https://` API base URL; debug builds may use
  localhost HTTP for development.
- API responses set `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`,
  `Referrer-Policy: no-referrer`, `Cache-Control: no-store`,
  `Strict-Transport-Security: max-age=31536000; includeSubDomains`, and
  `Permissions-Policy: camera=(), microphone=(), geolocation=()`.
- JSON bodies are capped at 16 KiB, require `application/json`, and reject
  trailing JSON values. Auth/error responses are constant-shape codes.
- HTTP server timeouts: 5 s header read, 30 s read/write, 60 s idle; header size
  capped at 16 KiB. Request contexts time out at 5 s (25 s for uploads and image
  streaming).
- The container runs as an unprivileged `app` user on Alpine with only CA
  certificates installed.
- Limitations: TLS terminates at the hosting proxy; the Go server itself does not
  manage certificates. There is no application-level CORS surface (the mobile
  client is not a browser). Base image tags are not yet pinned by digest.

## 7. Logging, secrets, and monitoring

- Request logs are JSON: `request_id`, `method`, matched route pattern, status,
  and duration. Raw paths are not logged (share tokens cannot leak), and query
  strings, headers, bodies, emails, IPs, and user IDs are omitted. Unmatched
  paths are logged as `unmatched`.
- Startup failures for the database/migrations/media log generic messages rather
  than raw connection errors that could contain connection details.
- Passwords, raw tokens, reset codes, message bodies, captions, and SMTP/Resend
  secrets are never intentionally logged. HTTP/media error logs record only a
  fixed event message, not database/SDK error strings that may embed query values
  or request details. Test coverage asserts that request-log output does not
  contain share tokens, query values, or bearer tokens.
- All production secrets are injected through Altare's encrypted variables. They
  are not committed or placed in CI logs. Use GitHub's encrypted secrets for any
  future CI signing material. Never print `altr docker info --json` or app env
  values in terminals, issues, or chat.
- gitleaks runs in CI on the full git history; Dependabot and GitHub vulnerability
  alerts/automated security fixes are enabled. If a secret ever leaks, rotate it;
  history rewriting alone is not sufficient.
- Limitations: no centralized alerting/SIEM, no login-anomaly notifications, and
  no documented log retention schedule yet. Backups and restore drills for the
  current managed database still need formal operational verification.

## 8. Supply chain and release integrity

- CI (`.github/workflows/build.yml`) runs on pushes and pull requests:
  - Go: `go mod verify`, `go vet ./...`, `go test ./...` against a disposable
    PostgreSQL 17 service, and `govulncheck`.
  - Flutter: `flutter pub get`, `flutter analyze`, `flutter test`.
  - gitleaks full-history scan.
  - CodeQL and dependency review (enabled when the repository is public).
  - All third-party actions are pinned to commit SHAs; workflow permissions
    default to `contents: read`.
- On `main`, the image job builds with Buildx, publishes provenance `mode=max`
  and an SBOM, signs the resulting digest with cosign keyless (GitHub OIDC), and
  verifies the signature before publishing the digest in the job summary.
- Images are pushed with an immutable `sha-<full commit>` tag and `latest` for
  convenience. **Deployments should pin the `@sha256:...` digest.**
- The Android release build requires `mobile/android/key.properties` or
  `ANDROID_KEYSTORE_PATH`/`ANDROID_KEYSTORE_PASSWORD`/`ANDROID_KEY_ALIAS`/
  `ANDROID_KEY_PASSWORD`. It no longer falls back to debug signing; missing
  configuration fails the release task. The local keystore lives outside the
  repository (currently `~/.config/social-app/android/social-app-release.p12`,
  mode 600) and must be backed up securely. Certificate fingerprint and
  verification commands are in [`release-verification.md`](release-verification.md).
- `/version` returns `{name, version, commit}` from values embedded with
  `-ldflags` at image build time.
- Limitations: the CI does not yet build or sign the Android APK automatically;
  the current APK is built locally with the production key. Builds are not
  bit-for-bit reproducible yet. Base image tags are not digest-pinned.

## 9. Hosting and operator access

- The API runs on Altare as a Docker app behind the managed domain; migrations
  apply at startup. The database and media bucket are managed Altare services;
  credentials are injected via encrypted variables. The app has no admin panel.
- Operators can read all application data through database, storage, or log
  access. Database connections in production require TLS (`sslmode=require` for
  the current managed database; `verify-full` is the target for a self-managed
  database).
- The runtime database role currently has DDL rights because migrations run at
  startup. A future split should run migrations with a separate role and give the
  API only DML privileges.
- A two-compute database migration is planned but blocked; the existing managed
  database remains authoritative until backup/restore verification and an agreed
  cutover window. See [`two-compute-migration.md`](two-compute-migration.md).
- Limitations: no formal break-glass procedure, audit log of operator actions, or
  alerting yet. Do not describe the migration as deployed until its gates pass.

## 10. Open gaps and recommended next steps

Ordered by risk reduction per effort:

1. **Account lifecycle:** self-service account deletion and data export, with
   documented retention for logs, backups, and media.
2. **Account security:** TOTP/passkeys with recovery codes, new-login notices,
   step-up verification for email/password changes.
3. **Operations:** automated encrypted off-host backups with restore drills,
   rate-limit table pruning, anomaly alerts, and documented log/backup retention.
4. **Release automation:** build and sign Android releases in CI, publish APK
   SHA-256 checksums and certificate fingerprint in release notes, and pin base
   images by digest.
5. **Independent assurance:** external penetration test and a vulnerability
   disclosure/bug bounty process; publish summaries.
6. **E2EE for 1:1 DMs:** use an audited protocol (for example Signal Protocol via
   libsignal, never custom crypto), per-device keys in platform secure storage,
   key-change/safety-number UX, encrypted recovery backup, and explicit legacy
   plaintext labeling. This is a separate project with real multi-device UX and
   independent crypto review requirements; do not advertise E2EE before it ships.
7. **Later privacy work:** sealed-sender metadata reduction, key transparency,
   and encrypted-at-rest strategy that does not rely only on the hosting provider.
