# Verifying releases

This page explains how to check that the API image and Android APK you run came
from this repository and were not modified in transit.

## Container image

CI publishes `ghcr.io/ankitchoudhary-1/social-app-api` on every push to `main`
with:

- an immutable tag `sha-<full git commit>`
- a registry digest `sha256:...`
- Buildx provenance (`mode=max`) and SBOM attestations
- a Sigstore cosign keyless signature tied to the GitHub Actions workflow identity

Always deploy and verify by **digest**, not `:latest`.

### Find the digest

Use the digest printed in the GitHub Actions job summary ("Published API image"),
or inspect the registry:

```sh
docker buildx imagetools inspect ghcr.io/ankitchoudhary-1/social-app-api:sha-<full commit>
```

### Verify the signature

```sh
cosign verify \
  ghcr.io/ankitchoudhary-1/social-app-api@sha256:<digest> \
  --certificate-identity "https://github.com/AnkitChoudhary-1/social-app/.github/workflows/build.yml@refs/heads/main" \
  --certificate-oidc-issuer "https://token.actions.githubusercontent.com"
```

A successful verification prints the certificate identity and OIDC issuer. Any
different identity or issuer should be treated as untrusted. Inspect the attached
Buildx provenance and SBOM attestations for the same digest with:

```sh
docker buildx imagetools inspect \
  ghcr.io/ankitchoudhary-1/social-app-api@sha256:<digest> \
  --format '{{ json .Provenance }}'
docker buildx imagetools inspect \
  ghcr.io/ankitchoudhary-1/social-app-api@sha256:<digest> \
  --format '{{ json .SBOM }}'
```

### Deploy and check the running version

Pin the digest in Altare (console or CLI), for example using an image reference
containing the digest, and redeploy. Confirm the live commit before and after
cutover:

```sh
curl -fsS https://social-app-api.go.altare.global/version
```

The response includes `{"name":"social-app-api","version":"sha-<commit>","commit":"<commit>"}`.
`GET /healthz` is only a liveness check; it does not prove which code or database
is running.

## Android APK

Release APKs are signed with the project's private release key. The signing
certificate (public) is:

- **Subject:** `CN=Social App, OU=Android, O=Social App, C=IN`
- **SHA-256:** `C4:2F:27:7D:CA:B7:00:19:58:7F:51:78:28:DA:C4:E8:1B:30:31:9D:6B:6F:10:BF:F4:22:D5:E5:5F:2D:92:88`

Only trust an APK if its signer certificate digest matches this value and it was
downloaded from an official release channel (or built locally from this
repository with the matching key). Never install an APK sent by a random account.

### Verify an APK

```sh
# Check the signer certificate and signature schemes (v2 or newer must verify)
$ANDROID_HOME/build-tools/<version>/apksigner verify --verbose --print-certs app-release.apk

# Record the artifact checksum for the release notes
sha256sum app-release.apk
```

`apksigner` should report `Verifies` and print the certificate SHA-256 digest
`c42f277dcab70019587f517828dac4e81b30319d6b6f10bff422d5e55f2d9288`.

### Building a signed release locally

1. Back up the release keystore and passwords in a secure password manager / offline
   backup. Losing them prevents publishing updates to the same application ID.
   The keystore, passwords, and `mobile/android/key.properties` are gitignored
   and must never be committed or shared.
2. Configure one of:
   - copy `mobile/android/key.properties.example` to
     `mobile/android/key.properties` and fill in `storeFile`, `storePassword`,
     `keyAlias`, `keyPassword`; or
   - set `ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`,
     `ANDROID_KEY_ALIAS`, and `ANDROID_KEY_PASSWORD`.
3. Build:

   ```sh
   cd mobile
   flutter build apk --release
   ```

   Without a configured release key, Gradle fails the release task instead of
   falling back to debug signing.
4. Verify the result with `apksigner` as above and publish the APK SHA-256 in
   release notes. The current CI analyzes and tests the Flutter app but does not
   yet build or publish the APK automatically; a local signed build is expected
   until release automation is added.
