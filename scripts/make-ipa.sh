#!/usr/bin/env bash
#
# Package the device build into an IPA.
#
# The same steps the project Makefile's `iphoneos` target runs, with one
# correction: the bundle now contains a nested widget extension, and signing
# only the outer app leaves the extension with an invalid signature — which is
# exactly what makes a sideloaded app install without its Live Activity.
# Extensions are signed first, then the app.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

NAME="BatSign"
STAGE="${TMPDIR:-/tmp}/BatSign-device"
IPS="${1:-build/BatSign.ipa}"
EXPECTED_VERSION="$(sed -n 's/^BATSIGN_PROJECT_VERSION=//p' BatSign.xcconfig)"
EXPECTED_BUILD="$(sed -n 's/^BATSIGN_BUILD_NUMBER=//p' BatSign.xcconfig)"
[ -n "$EXPECTED_VERSION" ] && [ -n "$EXPECTED_BUILD" ] || { echo "!! missing version/build in BatSign.xcconfig" >&2; exit 1; }
EXPECTED_EXTENSION="BatSignLiveActivity.appex"
LEGACY_TLS_TEST_BUILD="${LEGACY_TLS_TEST_BUILD:-0}"

case "$LEGACY_TLS_TEST_BUILD" in
  0|1) ;;
  *) echo "!! LEGACY_TLS_TEST_BUILD must be 0 or 1" >&2; exit 2 ;;
esac

echo "==> clean"
rm -rf _build
# Output directory only; signing identities and generated dependencies are not vendored here.
mkdir -p packages

if [ "$LEGACY_TLS_TEST_BUILD" = "1" ]; then
  echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
  echo "NOT FOR RELEASE: LEGACY TLS TEST BUILD EMBEDS A SHARED KEY"
  echo "This IPA is for local compatibility testing only. Do not publish it."
  echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
else
  echo "==> no shared TLS identity fetched; trusted per-install issuance is still required for OTA installs"
fi

echo "==> build (Release, device, unsigned)"
xcodebuild \
  -project BatSign.xcodeproj \
  -scheme BatSign \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$STAGE" \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  ALWAYS_EMBED_SWIFT_STANDARD_LIBRARIES=NO \
  build

APP="_build/Applications/${NAME}.app"
if [ ! -d "$APP" ]; then
  echo "!! expected $APP to exist" >&2
  exit 1
fi

echo "==> validate release product"
APP_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist")
APP_BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Info.plist")
APP_PLATFORM=$(/usr/libexec/PlistBuddy -c 'Print :DTPlatformName' "$APP/Info.plist")
if [ "$APP_VERSION" != "$EXPECTED_VERSION" ]; then
  echo "!! expected version $EXPECTED_VERSION, got $APP_VERSION" >&2
  exit 1
fi
if [ "$APP_BUILD" != "$EXPECTED_BUILD" ]; then
  echo "!! expected build $EXPECTED_BUILD, got $APP_BUILD" >&2
  exit 1
fi
if [ "$APP_PLATFORM" != "iphoneos" ]; then
  echo "!! expected iphoneos product, got $APP_PLATFORM" >&2
  exit 1
fi
if find "$APP" -type f \( -name '*.debug.dylib' -o -name '__preview.dylib' \) -print -quit | grep -q .; then
  echo "!! debug/preview dylib found in release product:" >&2
  find "$APP" -type f \( -name '*.debug.dylib' -o -name '__preview.dylib' \) -print >&2
  exit 1
fi
if [ ! -d "$APP/PlugIns/$EXPECTED_EXTENSION" ]; then
  echo "!! expected embedded extension $APP/PlugIns/$EXPECTED_EXTENSION" >&2
  exit 1
fi
if [ "$LEGACY_TLS_TEST_BUILD" = "1" ]; then
  echo "==> fetch legacy TLS pack for TESTING ONLY"
  mkdir -p deps
  TLS_PACK="${TMPDIR:-/tmp}/batsign-legacy-tls-test-pack.json"
  trap 'rm -f "$TLS_PACK"' EXIT
  curl --fail --silent --show-error --location "https://backloop.dev/pack.json" -o "$TLS_PACK"
  jq -er '.cert | strings | select(length > 0)' "$TLS_PACK" > deps/server.crt
  jq -er '.key1, .key2 | strings | select(length > 0)' "$TLS_PACK" > deps/server.pem
  jq -er '.info.domains.commonName | strings | select(length > 0)' "$TLS_PACK" > deps/commonName.txt
  rm -f "$TLS_PACK"
  for required in deps/server.crt deps/server.pem deps/commonName.txt; do
    [ -s "$required" ] || { echo "!! missing legacy TLS test input: $required" >&2; exit 1; }
  done
  install -m 0644 deps/server.crt "$APP/server.crt"
  install -m 0600 deps/server.pem "$APP/server.pem"
  install -m 0644 deps/commonName.txt "$APP/commonName.txt"
  echo "    NOT FOR RELEASE: shared TLS key staged into app for local testing"
else
  if find "$APP" -type f \( -name '*.pem' -o -name '*.key' -o -name '*.p12' -o -name '*.pfx' \) -print -quit | grep -q .; then
    echo "!! private key material found in app resources; refusing to sign/package" >&2
    find "$APP" -type f \( -name '*.pem' -o -name '*.key' -o -name '*.p12' -o -name '*.pfx' \) -print >&2
    exit 1
  fi
  # A stale server.pem can survive in a product directory across incremental
  # Xcode builds even though it is not a synchronized project resource. Never
  # ship any bundled server identity; the app provisions per-install identity
  # into its Documents/App/Server directory at runtime.
  rm -f "$APP/server.pem" "$APP/server.crt" "$APP/commonName.txt"
  echo "    version $APP_VERSION ($APP_BUILD), platform $APP_PLATFORM"
  echo "    no debug/preview dylibs; app bundle contains no TLS private key"
fi

echo "==> sign (extensions first, then the app)"
while IFS= read -r -d '' nested; do
  if [ -f "$nested/Info.plist" ] && find "$nested" -type f \( -name '*.pem' -o -name '*.key' -o -name '*.p12' -o -name '*.pfx' \) -print -quit | grep -q .; then
    echo "!! private key material found in nested code bundle: $nested" >&2
    exit 1
  fi
  codesign --force --sign - --timestamp=none "$nested"
  echo "    signed $nested"
done < <(find "$APP/PlugIns" "$APP/Frameworks" -mindepth 1 -maxdepth 1 -print0 2>/dev/null || true)

codesign --force --sign - --timestamp=none "$APP"

echo "==> stage payload"
mkdir -p _build/Payload
rm -rf "_build/Payload/${NAME}.app"
ditto "$APP" "_build/Payload/${NAME}.app"
PAYLOAD="_build/Payload/${NAME}.app"

echo "==> package"
mkdir -p "$(dirname "$IPS")"
rm -f "$IPS"
ditto -c -k --sequesterRsrc --keepParent "_build/Payload" "$IPS"

echo "==> verify"
unzip -t "$IPS" >/dev/null && echo "    archive OK"
codesign --verify --deep --strict "$PAYLOAD" 2>&1 && echo "    packaged deliverable signature OK"
if [ "$LEGACY_TLS_TEST_BUILD" = "1" ]; then
  for required in server.pem server.crt commonName.txt; do
    [ -s "$PAYLOAD/$required" ] || { echo "!! legacy TLS test payload missing $required" >&2; exit 1; }
  done
  echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
  echo "NOT FOR RELEASE: packaged IPA contains the shared TLS private key"
  echo "Do not upload, publish, or attach this test package to a release."
  echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
else
  if find "$PAYLOAD" -type f \( -name '*.pem' -o -name '*.key' -o -name '*.p12' -o -name '*.pfx' \) -print -quit | grep -q .; then
    echo "!! packaged private key material found; refusing to publish this IPA" >&2
    find "$PAYLOAD" -type f \( -name '*.pem' -o -name '*.key' -o -name '*.p12' -o -name '*.pfx' \) -print >&2
    exit 1
  fi
fi
[ -d "$PAYLOAD/PlugIns/$EXPECTED_EXTENSION" ] || { echo "!! packaged Live Activity extension missing" >&2; exit 1; }
if unzip -Z1 "$IPS" | grep -E '(^|/)([^/]*\.debug\.dylib|__preview\.dylib)$' >/dev/null; then
  echo "!! debug/preview dylib found in IPA" >&2
  unzip -Z1 "$IPS" | grep -E '(^|/)([^/]*\.debug\.dylib|__preview\.dylib)$' >&2
  exit 1
fi
PACKAGED_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PAYLOAD/Info.plist")
PACKAGED_BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PAYLOAD/Info.plist")
PACKAGED_PLATFORM=$(/usr/libexec/PlistBuddy -c 'Print :DTPlatformName' "$PAYLOAD/Info.plist")
[ "$PACKAGED_VERSION" = "$EXPECTED_VERSION" ] || { echo "!! IPA version mismatch: $PACKAGED_VERSION" >&2; exit 1; }
[ "$PACKAGED_BUILD" = "$EXPECTED_BUILD" ] || { echo "!! IPA build mismatch: $PACKAGED_BUILD" >&2; exit 1; }
[ "$PACKAGED_PLATFORM" = "iphoneos" ] || { echo "!! IPA platform mismatch: $PACKAGED_PLATFORM" >&2; exit 1; }
echo "    version $PACKAGED_VERSION ($PACKAGED_BUILD), platform $PACKAGED_PLATFORM"
if [ "$LEGACY_TLS_TEST_BUILD" = "1" ]; then
  echo "    NOT FOR RELEASE: Live Activity extension verified; legacy shared-key TLS included"
else
  echo "    Live Activity extension verified; no private TLS key packaged"
fi
plutil -p "$PAYLOAD/Info.plist" | grep -E "CFBundleIdentifier|CFBundleShortVersionString|CFBundleDisplayName" | sed 's/^/    /'
ls -la "$IPS"
shasum -a 256 "$IPS"
