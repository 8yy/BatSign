#!/usr/bin/env bash
# Fail-closed validation for an iOS app intended for App Store / enterprise release.
set -euo pipefail

APP="${1:-}"
if [[ -z "$APP" || ! -d "$APP" ]]; then
  echo "BLOCKED: pass the built .app directory to the distribution signing gate." >&2
  exit 2
fi

PROFILE="$APP/embedded.mobileprovision"
[[ -s "$PROFILE" ]] || { echo "BLOCKED: no embedded.mobileprovision in app bundle." >&2; exit 2; }

DETAILS="$(mktemp)"
PROFILE_PLIST="$(mktemp)"
SIGNED_ENTITLEMENTS="$(mktemp)"
trap 'rm -f "$DETAILS" "$PROFILE_PLIST" "$SIGNED_ENTITLEMENTS"' EXIT

if ! codesign -dv --verbose=4 "$APP" 2>"$DETAILS"; then
  echo "BLOCKED: codesign cannot inspect the app signature." >&2
  exit 2
fi
if ! grep -Eq '^Authority=Apple Distribution:' "$DETAILS"; then
  echo "BLOCKED: app is not signed by an Apple Distribution identity." >&2
  exit 2
fi
if grep -Eq '^Signature=adhoc$|^Authority=-' "$DETAILS"; then
  echo "BLOCKED: ad-hoc signatures are not valid for release distribution." >&2
  exit 2
fi
codesign --verify --deep --strict --verbose=2 "$APP" || { echo "BLOCKED: nested code signature verification failed." >&2; exit 2; }

if ! security cms -D -i "$PROFILE" > "$PROFILE_PLIST"; then
  echo "BLOCKED: embedded.mobileprovision is not a valid CMS provisioning profile." >&2
  exit 2
fi

PROFILE_EXPIRY=$(/usr/libexec/PlistBuddy -c 'Print :ExpirationDate' "$PROFILE_PLIST" 2>/dev/null || true)
TEAM_ID=$(/usr/libexec/PlistBuddy -c 'Print :TeamIdentifier:0' "$PROFILE_PLIST" 2>/dev/null || true)
APP_ID=$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:application-identifier' "$PROFILE_PLIST" 2>/dev/null || true)
if ! codesign -d --entitlements :- "$APP" > "$SIGNED_ENTITLEMENTS" 2>/dev/null; then
  echo "BLOCKED: the signed app does not expose verifiable entitlements." >&2
  exit 2
fi
SIGNED_APP_ID=$(/usr/libexec/PlistBuddy -c 'Print :application-identifier' "$SIGNED_ENTITLEMENTS" 2>/dev/null || true)
SIGNED_TEAM=$(sed -n 's/^TeamIdentifier=//p' "$DETAILS" | head -1)
PROFILE_TEAM_ENTITLEMENT=$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.developer.team-identifier' "$PROFILE_PLIST" 2>/dev/null || true)
PROFILE_APP_PREFIX=$(/usr/libexec/PlistBuddy -c 'Print :ApplicationIdentifierPrefix:0' "$PROFILE_PLIST" 2>/dev/null || true)
APP_BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist" 2>/dev/null || true)

[[ -n "$PROFILE_EXPIRY" && -n "$TEAM_ID" && -n "$APP_ID" && -n "$APP_BUNDLE_ID" ]] || { echo "BLOCKED: app or provisioning profile is missing expiry/team/application identifier fields." >&2; exit 2; }
if ! /usr/bin/python3 - "$PROFILE_EXPIRY" <<'PY'
import datetime, sys
value = sys.argv[1].replace("Z", "+00:00")
expiry = datetime.datetime.fromisoformat(value)
if expiry.tzinfo is None:
    expiry = expiry.replace(tzinfo=datetime.timezone.utc)
raise SystemExit(0 if expiry > datetime.datetime.now(datetime.timezone.utc) else 1)
PY
then
  echo "BLOCKED: provisioning profile has expired." >&2
  exit 2
fi

[[ "$SIGNED_TEAM" == "$TEAM_ID" ]] || { echo "BLOCKED: signing TeamIdentifier does not match the embedded profile." >&2; exit 2; }
[[ "$PROFILE_TEAM_ENTITLEMENT" == "$TEAM_ID" ]] || { echo "BLOCKED: profile team entitlement does not match its TeamIdentifier." >&2; exit 2; }
[[ "$PROFILE_APP_PREFIX" == "$TEAM_ID" ]] || { echo "BLOCKED: profile application identifier prefix does not match its team." >&2; exit 2; }
EXPECTED_SIGNED_APP_ID="$PROFILE_APP_PREFIX.$APP_BUNDLE_ID"
[[ "$SIGNED_APP_ID" == "$EXPECTED_SIGNED_APP_ID" ]] || { echo "BLOCKED: signed application identifier does not match the app bundle identifier." >&2; exit 2; }
if [[ "$APP_ID" == *'*'* ]]; then
  if [[ "$APP_ID" != "$PROFILE_APP_PREFIX."* || "$APP_ID" != *'.*' || "${APP_ID%\*}" == *'*'* ]]; then
    echo "BLOCKED: provisioning profile application wildcard is not a supported suffix wildcard." >&2
    exit 2
  fi
  PROFILE_BUNDLE_PATTERN="${APP_ID#"$PROFILE_APP_PREFIX."}"
  PROFILE_BUNDLE_PREFIX="${PROFILE_BUNDLE_PATTERN%\*}"
  [[ "$APP_BUNDLE_ID" == "$PROFILE_BUNDLE_PREFIX"* && "$APP_BUNDLE_ID" != "$PROFILE_BUNDLE_PREFIX" ]] || { echo "BLOCKED: app bundle identifier is outside the profile wildcard." >&2; exit 2; }
else
  [[ "$APP_ID" == "$EXPECTED_SIGNED_APP_ID" ]] || { echo "BLOCKED: app bundle identifier does not match the exact profile application identifier." >&2; exit 2; }
fi

echo "PASS: Apple Distribution signature, embedded profile, team/application identity, and profile expiry verified."
