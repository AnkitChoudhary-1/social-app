# Security policy

## Report a vulnerability privately

Do **not** open a public issue, pull request, or discussion for a suspected vulnerability.
Use GitHub's private vulnerability reporting:

<https://github.com/AnkitChoudhary-1/social-app/security/advisories/new>

Include the affected commit or release, the impact, and minimal reproduction steps.
Use test accounts and test data only. Never include another person's data, access
tokens, passwords, or secrets in a report.

Please give the maintainer a reasonable opportunity to investigate and ship a fix
before publishing details. The target response times are acknowledgement within
3 working days, initial triage within 7 working days, and coordinated disclosure
within 90 days or after a fix is available, whichever comes first.

Good-faith research that follows this policy and avoids privacy violations,
service disruption, and data destruction will not be pursued by the project.
Do not test against accounts or data you do not own.

## Supported versions

There are no long-term-support branches yet. Security fixes are made on `main`
and apply to the latest container image and the latest APK built from it. Old
images and locally built APKs are not supported.

## What is in scope

- Authentication, session refresh, email verification, and password reset
- Authorization and privacy: private profiles, blocks, post/comment/message access,
  media streaming, and share-link access
- Injection, request smuggling, and unsafe input handling
- Secret exposure, supply-chain compromise, and release-signing defects
- Vulnerabilities in the Flutter client, Go API, or database migrations in this repository

## Known limitations, not vulnerabilities by themselves

These are documented gaps, not surprises; see [`docs/security.md`](docs/security.md)
and [`PRIVACY.md`](PRIVACY.md).

- Direct messages are **not end-to-end encrypted**. The server can read message
  content, captions, images, and reports.
- There is no self-service account deletion or data export yet, and no 2FA/passkeys.
- The hosted service relies on third-party providers for hosting, media storage,
  email delivery, source hosting, and container registry.
- Rate limits are abuse controls, not a guarantee against distributed attacks.

## Verifying releases

Release instructions are in [`docs/release-verification.md`](docs/release-verification.md).

- **Android signing certificate SHA-256:** `C4:2F:27:7D:CA:B7:00:19:58:7F:51:78:28:DA:C4:E8:1B:30:31:9D:6B:6F:10:BF:F4:22:D5:E5:5F:2D:92:88`
- **API image:** published by GitHub Actions to GHCR, signed with Sigstore cosign
  (keyless/OIDC), and accompanied by provenance and SBOM attestations. Deploy by
  digest, never by the mutable `latest` tag.
- **Runtime version:** `GET /version` returns the build version and source commit.

## Security controls in place

- Argon2id password hashing, opaque hashed session tokens, refresh-token rotation
  with replay revocation, and hashed single-use email/reset challenges
- Per-IP and per-account authentication rate limits, per-user write limits, and
  centralized visibility checks for private accounts and blocks
- Image validation and re-encoding that strips EXIF/GPS metadata; private media
  storage is streamed only after authorization checks
- CI runs Go tests (including disposable PostgreSQL integration tests and auth
  rate-limit tests), Flutter analysis/tests, `go vet`, `govulncheck`, gitleaks,
  and CodeQL when the repository is public; dependencies are updated by Dependabot
- Workflow actions are pinned to commit SHAs; workflow tokens are read-only by
  default and elevated only in the jobs that publish or sign images
- Production APK builds require a private release keystore and fail without it;
  Android backup is disabled for app data
- Structured request logs exclude query strings, request bodies, tokens, email
  addresses, IP addresses, and raw share-link paths

Never print deployment environment variables, database URLs, tokens, or keystores.
If a credential is exposed, rotate it before doing anything else; deleting a
commit or message does not make a leaked secret private again.
