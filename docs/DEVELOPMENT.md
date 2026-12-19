# Development

Build, test, release, and internals for ThoughtQueue.

[Back to README](../README.md)

## Requirements

- macOS 14.0+ (macOS 26+ for optional on-device auto-title/auto-category)
- Xcode 16.0+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (for building from source)
- Nothing else is required out of the box. "Open With" actions start empty; wire up any app or command you actually use, such as [Claude Desktop](https://claude.ai/download) or [Zed](https://zed.dev)

## Install

```bash
brew install xcodegen  # if you don't have it

git clone <repo-url>
cd ThoughtQueue
```

### Debug build (local development)

Unsigned, fastest, what you want while iterating:

```bash
./build.sh              # defaults to Debug; also builds the Android debug APK
# or: ./build.sh Debug
open build/Build/Products/Debug/ThoughtQueue.app
```

The script prints the APK path when it finishes (`android/app/build/outputs/apk/debug/app-debug.apk`).

### Production build (signed for distribution)

Signs with your **Developer ID Application** certificate and enables the hardened runtime, producing an app you can distribute outside the Mac App Store.

Prerequisites (one-time):

1. Apple Developer account.
2. Install your `Developer ID Application` certificate into your login keychain. Easiest path: Xcode → Settings → Accounts → your Apple ID → **Manage Certificates** → `+` → **Developer ID Application**.
3. Verify it shows up:

   ```bash
   security find-identity -v -p codesigning
   ```

   You should see at least one line containing `"Developer ID Application: Your Name (TEAMID)"`.

Then build:

```bash
./build.sh Release
open build/Build/Products/Release/ThoughtQueue.app
```

The same command builds the Android release APK and prints its path. Without the keystore env vars from the Android README, that APK is unsigned.

The script auto-detects the first `Developer ID Application` identity in your keychain, extracts your Team ID, signs the app with hardened runtime and a secure timestamp, then runs `codesign --verify` to confirm the signature is valid. If no identity is found, the build fails with a clear error.

The output binary is signed but **not notarized**. For personal use or distribution to users who can right-click → Open, signing is enough. For frictionless distribution, notarize it, which is what the [release workflow](#releasing) does for you.

### Or use Xcode directly

```bash
xcodegen generate
open ThoughtQueue.xcodeproj
# Build and run with Cmd+R
```

To keep ThoughtQueue available, drag `ThoughtQueue.app` to your Applications folder.

## Releasing

`.github/workflows/release.yml` builds a universal (arm64 + x86_64) app on a macOS runner, runs the test suite, signs and notarizes it when the Apple secrets are present, then publishes a GitHub Release with a `.dmg`, a `.zip`, and `checksums-sha256.txt`. A parallel job builds the Android APK and AAB for the same version and they're attached to that same release (details and Android signing secrets in [`android/README.md`](../android/README.md#releasing)). A signed sideload of the Android app can install a later `ThoughtQueue-<version>.apk` from that release itself (not the `.aab`); see [`android/README.md`](../android/README.md#updates).

Two ways to trigger it:

1. **Actions → Release → Run workflow**, pick `patch`, `minor`, or `major`. The workflow bumps `CFBundleShortVersionString` and `CFBundleVersion` in `ThoughtQueue/Info.plist`, commits that, tags it, and releases.
2. **Push a tag yourself**: `git tag v1.2.0 && git push origin v1.2.0`. The version comes from the tag and no commit is made.

### Repository secrets

All of these are optional. With none of them set you still get a release, just ad-hoc signed (users have to right-click > Open, and the release notes say so).

| Secret | Purpose |
| --- | --- |
| `MACOS_CERTIFICATE` | Developer ID Application certificate as a base64-encoded `.p12` |
| `MACOS_CERTIFICATE_PASSWORD` | Password used when exporting that `.p12` |
| `APPLE_TEAM_ID` | 10-character Apple Developer Team ID |
| `APPLE_NOTARY_KEY` | App Store Connect API key as a base64-encoded `.p8`, enables notarization |
| `APPLE_NOTARY_KEY_ID` | 10-character Key ID for that API key |
| `APPLE_NOTARY_ISSUER_ID` | Issuer ID (UUID) for that API key |
| `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` | Signs the Android APK; without them it's released unsigned |
| `RELEASE_PAT` | Only needed if branch protection blocks the default token from pushing the version-bump commit |

Signing needs `MACOS_CERTIFICATE`, `MACOS_CERTIFICATE_PASSWORD`, and `APPLE_TEAM_ID`. Notarization additionally needs `APPLE_NOTARY_KEY`, `APPLE_NOTARY_KEY_ID`, and `APPLE_NOTARY_ISSUER_ID`.

To export the certificate: Keychain Access, right-click your `Developer ID Application` identity, **Export** as `.p12`, then

```bash
base64 -i Certificates.p12 | pbcopy
```

and paste that into the `MACOS_CERTIFICATE` secret.

To get the notary API key: [App Store Connect > Users and Access > Integrations > Keys](https://appstoreconnect.apple.com/access/integrations/api), create a key with the **Developer** role, download the `.p8` (Apple only lets you download it once), then

```bash
base64 -i AuthKey_XXXXXXXXXX.p8 | pbcopy
```

and paste that into the `APPLE_NOTARY_KEY` secret. The Key ID and Issuer ID are shown on the same page.

The manual run also has a **Skip the test suite** checkbox for the case where CI tests are broken but you need to ship. It applies to that one run only; tag pushes always run the tests.


## S3 integration tests

To run the integration tests against a real server (skipped by default):

```bash
TEST_RUNNER_TQ_S3_ENDPOINT=http://localhost:9000 \
TEST_RUNNER_TQ_S3_BUCKET=thoughtqueue-test \
TEST_RUNNER_TQ_S3_ACCESS_KEY=... TEST_RUNNER_TQ_S3_SECRET_KEY=... \
xcodebuild -project ThoughtQueue.xcodeproj -scheme ThoughtQueueTests test -only-testing:ThoughtQueueTests/S3IntegrationTests
```

## How it works

ThoughtQueue uses macOS Accessibility APIs (`CGEventTap`) to listen for global hotkeys and simulate keyboard input. Text capture works by simulating Cmd+C, reading the pasteboard, then restoring it. "Open With" destinations either shell out via `Process` (command type) or activate the target app and simulate keystrokes to paste (app-input type) -- no API keys needed either way.

The only network access in the app is the update check: a `HEAD` request to the repo's public `releases/latest` URL, which redirects to the newest tag. No GitHub API, no auth, no telemetry.

Notes are plain `.md` files in a folder you choose (default `~/Documents/ThoughtQueue`); categories are just subfolders. There's no database -- the filesystem is the source of truth, so notes are portable and easy to sync or back up yourself.

## Running tests

```bash
./build.sh        # builds Debug by default
xcodebuild -project ThoughtQueue.xcodeproj -scheme ThoughtQueueTests test
```

## Tech stack

- Swift 5.9, AppKit (no SwiftUI)
- Filesystem-backed note store (plain `.md` files, no database)
- CGEvent for hotkeys and keyboard simulation
- Apple FoundationModels (optional, macOS 26+) for on-device auto-title/auto-category
- XcodeGen for project generation
- No external dependencies

## License

MIT
