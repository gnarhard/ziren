#!/usr/bin/env bash
# Ziren iOS release: bump the build number, test, archive, export a signed
# IPA, and upload it to App Store Connect for TestFlight.
#
# Usage (from the repo root): make ios-release [ARGS="--no-bump --skip-tests"]
#   --no-bump      keep CURRENT_PROJECT_VERSION as it is (re-upload after a failed upload)
#   --skip-tests   skip `make ios-test`
#
# The upload goes through `xcrun altool` with an Apple ID and app-specific
# password, never through `xcodebuild -exportArchive` with destination
# "upload". That path signs in with the Apple ID in Xcode > Settings >
# Accounts, and on this team it fails every time with
#   App Store Connect Credentials Error ... Unexpected nil property at path:
#   'Actor/relationships/providerId'
# however often the account is signed out and back in. altool doesn't use
# that session, and it is how the gigabull and tipelodeon releases upload.
#
# Setup, once: ios-app/.release-env (gitignored), sourced by this script:
#   APPLE_ID="you@example.com"
#   APPLE_APP_SPECIFIC_PASSWORD="xxxx-xxxx-xxxx-xxxx"   # appleid.apple.com > Sign-In and Security
# Or export both in your shell.
set -euo pipefail

TEAM_ID="434U4RYP38"
BUMP=1
TESTS=1
for arg in "$@"; do
  case "$arg" in
    --no-bump) BUMP=0 ;;
    --skip-tests) TESTS=0 ;;
    -h|--help) sed -n '2,23p' "$0"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REPO_DIR="$(cd "$APP_DIR/.." && pwd)"
BUILD_DIR="$APP_DIR/build"
ARCHIVE="$BUILD_DIR/Ziren.xcarchive"
EXPORT_DIR="$BUILD_DIR/export"
ENV_FILE="${ZIREN_RELEASE_ENV:-$APP_DIR/.release-env}"

# --- Preflight: fail before any slow step -----------------------------------

if [[ -f "$ENV_FILE" ]]; then
  set -a
  # shellcheck disable=SC1090
  . "$ENV_FILE"
  set +a
fi
missing=()
[[ -n "${APPLE_ID:-}" ]] || missing+=(APPLE_ID)
[[ -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" ]] || missing+=(APPLE_APP_SPECIFIC_PASSWORD)
if (( ${#missing[@]} )); then
  echo "ERROR: missing ${missing[*]} for the altool upload." >&2
  echo "  Put them in $ENV_FILE or export them (see the top of this script)." >&2
  exit 1
fi
command -v xcodegen >/dev/null || { echo "ERROR: xcodegen not installed" >&2; exit 1; }

# --- Build number -----------------------------------------------------------

current="$(sed -n 's/^ *CURRENT_PROJECT_VERSION: "\([0-9]*\)"$/\1/p' "$APP_DIR/project.yml" | head -1)"
[[ -n "$current" ]] || { echo "ERROR: CURRENT_PROJECT_VERSION not found in project.yml" >&2; exit 1; }
if (( BUMP )); then
  build=$((current + 1))
  sed -i '' "s/^\( *CURRENT_PROJECT_VERSION: \)\"$current\"$/\1\"$build\"/" "$APP_DIR/project.yml"
  echo "==> Build number $current -> $build (commit project.yml afterwards)"
else
  build="$current"
  echo "==> Keeping build number $build"
fi

# --- Test, archive, export --------------------------------------------------

if (( TESTS )); then
  echo "==> Tests"
  make -C "$REPO_DIR" ios-test
else
  (cd "$APP_DIR" && xcodegen generate)
fi

echo "==> Archive"
rm -rf "$ARCHIVE" "$EXPORT_DIR"
xcodebuild archive -project "$APP_DIR/Ziren.xcodeproj" -scheme Ziren -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" -quiet

archived="$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleVersion' "$ARCHIVE/Info.plist")"
[[ "$archived" == "$build" ]] || { echo "ERROR: archive has build $archived, expected $build" >&2; exit 1; }

echo "==> Export signed IPA"
OPTIONS="$BUILD_DIR/ExportOptions.plist"
cat > "$OPTIONS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>export</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OPTIONS" -exportPath "$EXPORT_DIR" -quiet
IPA="$EXPORT_DIR/Ziren.ipa"
[[ -f "$IPA" ]] || { echo "ERROR: export produced no $IPA" >&2; exit 1; }

# --- Upload -----------------------------------------------------------------

echo "==> Upload build $build to App Store Connect"
# altool reads the password from the environment (@env:), never the command line.
xcrun altool --upload-app -f "$IPA" -t ios -u "$APPLE_ID" -p "@env:APPLE_APP_SPECIFIC_PASSWORD"

echo "==> Done: build $build uploaded. It shows in TestFlight once App Store Connect finishes processing."
