#!/usr/bin/env bash
#
# Sign an unsigned BatSign IPA with a distribution identity and profile.
#
#   ./scripts/resign.sh <input.ipa> <output.ipa> <p12> <profile> [password]
# Prefer P12_PASSWORD in the environment over a command-line password.
#
# The profile is an explicit App ID for one device, so three things have to
# match it or iOS rejects the bundle at install time:
#   - CFBundleIdentifier is rewritten to the profile's App ID
#   - the Live Activity extension requires its own matching provisioning profile
#   - the framework is re-signed before the app, never after
#
set -euo pipefail

INPUT="${1:?usage: resign.sh <input.ipa> <output.ipa> <p12> <profile> [password]}"
OUTPUT="${2:?usage: resign.sh <input.ipa> <output.ipa> <p12> <profile> [password]}"
P12="${3:?Pass the signing certificate path}"
PROFILE="${4:?Pass the provisioning profile path}"
PASSWORD="${5-${P12_PASSWORD-}}"
BUNDLE_ID="${BUNDLE_ID:-app.batsign.ios}"
LIVE_ACTIVITY_PROFILE="${LIVE_ACTIVITY_PROFILE:-}"
SCRIPT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

for required in "$INPUT" "$P12" "$PROFILE"; do
	[ -f "$required" ] || { echo "!! missing $required" >&2; exit 1; }
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/batsign-resign.XXXXXX")"
KEYCHAIN="$WORK/sign.keychain-db"
KEYCHAIN_PASSWORD="$(openssl rand -hex 16)"

cleanup() {
	security delete-keychain "$KEYCHAIN" 2>/dev/null || true
	rm -rf "$WORK"
}
trap cleanup EXIT

echo "==> profile"
security cms -D -i "$PROFILE" > "$WORK/profile.plist"
plutil -extract Entitlements xml1 -o "$WORK/entitlements.plist" "$WORK/profile.plist"
PROFILE_BUNDLE_ID="$(plutil -extract Entitlements.application-identifier raw -o - "$WORK/profile.plist" | sed 's/^[A-Z0-9]*\.//')"
if [ "$PROFILE_BUNDLE_ID" != "$BUNDLE_ID" ]; then
	echo "    profile covers $PROFILE_BUNDLE_ID; signing as that"
	BUNDLE_ID="$PROFILE_BUNDLE_ID"
fi
DEVICES="$(plutil -extract ProvisionedDevices json -o - "$WORK/profile.plist" 2>/dev/null || echo '[]')"
echo "    $BUNDLE_ID · $(plutil -extract ExpirationDate raw -o - "$WORK/profile.plist" 2>/dev/null || echo 'no expiry')"
echo "    devices $DEVICES"

echo "==> unpack"
unzip -q "$INPUT" -d "$WORK/app"
APP="$(find "$WORK/app/Payload" -maxdepth 1 -name '*.app' -print -quit)"
[ -n "$APP" ] || { echo "!! no .app in Payload" >&2; exit 1; }
EXTENSION="$APP/PlugIns/BatSignLiveActivity.appex"
if [ -d "$EXTENSION" ]; then
	[ -n "$LIVE_ACTIVITY_PROFILE" ] && [ -f "$LIVE_ACTIVITY_PROFILE" ] || {
		echo "BLOCKED: Live Activity extension requires LIVE_ACTIVITY_PROFILE for $BUNDLE_ID.status. The extension will not be removed." >&2
		exit 1
	}
	security cms -D -i "$LIVE_ACTIVITY_PROFILE" > "$WORK/extension-profile.plist"
	python3 -I "$SCRIPT_ROOT/validate-extension-profile.py" "$WORK/profile.plist" "$WORK/extension-profile.plist" "$BUNDLE_ID.status" "$WORK/extension-entitlements.plist" "$WORK/shared-certificates.txt"
fi

echo "==> keychain"
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings -lut 3600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security import "$P12" -k "$KEYCHAIN" -P "$PASSWORD" \
	-T /usr/bin/codesign -T /usr/bin/security >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: \
	-s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null

IDENTITY="$(security find-identity -v -p codesigning "$KEYCHAIN" \
	| sed -n 's/.*) \([0-9A-F]\{40\}\) "\(.*\)"/\1|\2/p' | head -1)"
[ -n "$IDENTITY" ] || { echo "!! no signing identity in the p12" >&2; exit 1; }
IDENTITY_HASH="${IDENTITY%%|*}"
IDENTITY_NAME="${IDENTITY#*|}"
echo "    $IDENTITY_NAME"

if [ -d "$EXTENSION" ] && ! grep -Fxq "$IDENTITY_HASH" "$WORK/shared-certificates.txt"; then
	echo "BLOCKED: selected signing certificate is not authorized by the Live Activity profile." >&2
	exit 1
fi

echo "==> adapt bundle"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$APP/Info.plist"
cp "$PROFILE" "$APP/embedded.mobileprovision"
if [ -d "$EXTENSION" ]; then
	/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID.status" "$EXTENSION/Info.plist"
	cp "$LIVE_ACTIVITY_PROFILE" "$EXTENSION/embedded.mobileprovision"
fi

echo "==> sign"
sign() {
	codesign --force --sign "$IDENTITY_HASH" --keychain "$KEYCHAIN" --timestamp=none "$@"
}
if [ -d "$APP/Frameworks" ]; then
	for framework in "$APP"/Frameworks/*; do
		[ -e "$framework" ] || continue
		sign "$framework"
		echo "    $(basename "$framework")"
	done
fi
if [ -d "$EXTENSION" ]; then
	sign --entitlements "$WORK/extension-entitlements.plist" "$EXTENSION"
fi
sign --entitlements "$WORK/entitlements.plist" "$APP"

echo "==> verify"
codesign --verify --deep --strict --verbose=2 "$APP" 2>&1 | tail -2
codesign -dv --entitlements :- "$APP" 2>&1 | grep -E "Identifier|TeamIdentifier" | head -2

echo "==> package"
rm -f "$OUTPUT"
ditto -c -k --sequesterRsrc --keepParent "$WORK/app/Payload" "$OUTPUT"
zip -q -d "$OUTPUT" "__MACOSX/*" 2>/dev/null || true
unzip -t "$OUTPUT" | tail -1

echo "==> done"
ls -l "$OUTPUT"
shasum -a 256 "$OUTPUT"
