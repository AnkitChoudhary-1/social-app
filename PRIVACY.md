# Privacy notice

Last updated: 2026-12-23

This notice describes the data practices of the hosted Social App instance and
the open-source code in this repository. Self-hosted deployments are separate
operators and need their own notice. This document describes current practices;
it is not legal advice.

## Short version

- **No advertising, analytics, or third-party tracking SDKs are included.**
- **Direct messages are not end-to-end encrypted.** The server stores message
  text and can read it, including for abuse handling and backups.
- Public posts, comments, profile details, and unrevoked share links are visible
  to other people. Private accounts limit viewing to approved followers, but the
  operator can still access stored data.
- Passwords are stored as Argon2id hashes. Session and email/reset tokens are
  stored only as hashes. The app keeps session tokens in the device's secure
  storage.
- You can edit your profile, delete own posts/comments, revoke share links, remove
  avatars, block accounts, and sign out or revoke sessions in the app. Full
  account deletion and data export are not self-service yet; see "Your choices".

## Data we collect and why

| Data | Why we store it |
| --- | --- |
| Email address, password hash, email-verification state | Create and secure an account, sign in, and send verification/reset codes. |
| Username, display name, bio, avatar, privacy setting | Provide your profile and let you choose who can see your content. |
| Posts (caption, image, dimensions), likes, bookmarks, comments, follows, follow requests, blocks | Provide the social features and visibility rules you choose. |
| Direct messages, conversation participants, read state | Deliver 1:1 text chats and unread counts. Message bodies are stored on the server. |
| Push/in-app notifications, reports you submit | Show activity and review abuse reports. |
| Session metadata: user agent, timestamps, expiry, hashed IP address; session revocation state | Keep you signed in, show active sessions, detect refresh-token replay, and limit abuse. |
| Rate-limit buckets keyed by hashed identifiers | Protect sign-in, signup, password reset, messaging, and other endpoints from abuse. |
| Share records and hashed share-link tokens | Let you share a public post and revoke links. Shared pages include caption, author name, and the post image while the link is valid. |
| Server logs: method, route pattern, status, duration, request ID | Operate, secure, and debug the API. Request bodies, query strings, tokens, and raw share paths are not logged. |

We do not intentionally collect precise location, contacts, calendar, or device
identifiers beyond the session user agent and crash-free diagnostic logs from
your hosting provider if enabled. The app requests network access for the API;
photo selection happens only when you choose an image.

## Who can see data

- **Other signed-in users:** your profile and content according to its privacy
  setting, follows, and blocks. Comments and likes are shown with your profile.
- **Anyone with an unrevoked external share link:** a shared public post's
  caption, image, and author name. Links expire after 7 days, can be revoked by
  the post owner, and stop working when the account becomes private, inactive,
  or the post is deleted.
- **Service operators:** people with access to the Altare console, database,
  media bucket, logs, or backups can read stored content and metadata. Administrative
  access is limited to the maintainer and is not exposed through an app admin panel.
- **Infrastructure providers:** see "Subprocessors" below.

We do not sell personal data. We disclose data only to run the service, comply
with valid legal process, investigate abuse, or protect people from harm. If we
receive a legal request, we may be required to disclose data and will aim to
publish aggregate transparency information when permitted.

## Subprocessors and regions

Current hosted configuration (verify before relying on it for compliance):

- **Altare** — Docker app hosting (Prague), managed PostgreSQL (Asia), and private
  U3 media storage (Europe). Credentials are injected through encrypted platform
  variables.
- **GitHub** — source code, Actions CI, and the GHCR container registry. Do not
  put personal data or secrets in issues, commits, or CI logs.
- **DNSExit** — outbound transactional email delivery. Email addresses and the
  verification/reset message are shared with it. The free relay currently allows
  25 emails per day.
- **Resend** — optional email provider if configured by the operator; not used
  when SMTP delivery is configured.

A planned move to a second hosting account for PostgreSQL is pending. Regions and
providers may change; the repository history and deployment notes record changes.

## Retention and deletion

- Deleting a post or comment removes the database row and tries to delete stored
  media immediately. Share links and notifications for that item cascade.
- Blocking another account deletes the shared direct-message conversation and
  its messages.
- Revoking a share link makes it stop working immediately. Expired links and
  tokens are no longer accepted.
- Signing out revokes the current session; revoking a session or signing out of
  all devices invalidates its access and refresh tokens.
- Email verification/reset challenges are single-use and expire after 24 hours /
  30 minutes. Session rows remain until expired or revoked and may persist in
  backups.
- Server logs, database backups, and media backups have no automated retention
  schedule yet. Operators must not keep them longer than needed for operations
  and incident response. This is an open hardening item.

## Security

Passwords use Argon2id with a per-user salt and never leave the app in plain text
over a TLS connection. Session/reset tokens and share tokens are stored hashed.
The Flutter app stores session tokens in platform secure storage and disables
Android app-data backup. Images are validated and re-encoded without EXIF/GPS
metadata; post images stream through authenticated API checks.

No system is perfectly secure. In particular, a compromised server, database,
device, or operator account can expose content because messages are not
end-to-end encrypted. Never send information you cannot risk exposing. Report a
vulnerability privately using [`SECURITY.md`](SECURITY.md).

## Your choices and rights

You can correct profile data and delete content in the app. Depending on where
you live, you may have rights to access, correct, delete, restrict, or port your
data, or object to processing. To make a request, use the private channel in
[`SECURITY.md`](SECURITY.md) with the subject "Privacy request"; do not include
unnecessary sensitive data. We may need to verify ownership of the account before
acting. Until self-service account deletion and export ship, requests are handled
manually and may take time. You can also stop using the service and ask for
account deletion.

The service is not directed to children under 13 (or a higher minimum age where
required). If you believe a child created an account, contact us privately so it
can be removed.

## Changes

Material changes will be recorded in the repository history and, when practical,
announced in the app or release notes. Continued use after a change means the
updated notice applies to data collected after it takes effect.
