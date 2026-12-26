#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GATE="$ROOT/scripts/check-release-signing.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/Payload/BatSign.app" "$TMP/bin"
APP="$TMP/Payload/BatSign.app"

# A distribution release requires a signed app, profile, and strict signature
# checks. This test covers fail-closed behavior with deterministic fixtures.

if "$GATE" "$APP" >"$TMP/missing-profile.out" 2>&1; then
  echo "FAIL: gate accepted an app without an embedded provisioning profile" >&2
  exit 1
fi
grep -q 'no embedded.mobileprovision' "$TMP/missing-profile.out"

printf 'fake profile fixture\n' > "$APP/embedded.mobileprovision"
cat > "$TMP/bin/codesign" <<'SH'
#!/usr/bin/env bash
case "${1:-}" in
  -dv)
    echo "Authority=Apple Development: QA Test (ABCDE12345)" >&2
    echo "TeamIdentifier=ABCDE12345" >&2
    exit 0
    ;;
  --verify)
    exit 0
    ;;
  -d)
    # A valid property list that lacks the requested application identifier.
    printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict/></plist>'
    exit 0
    ;;
  *) exit 1 ;;
esac
SH
chmod +x "$TMP/bin/codesign"
# Preserve the normal system tools (including `security`) while overriding only
# `codesign`; the gate should reach signature inspection after the profile check.
if PATH="$TMP/bin:$PATH" "$GATE" "$APP" >"$TMP/ad-hoc.out" 2>&1; then
  echo "FAIL: gate accepted an app whose signature cannot be inspected" >&2
  exit 1
fi
grep -q 'not signed by an Apple Distribution identity' "$TMP/ad-hoc.out"

# Ad-hoc identities must be rejected explicitly, rather than passing because
# codesign can inspect a bundle whose signer is not a distribution authority.
cat > "$TMP/bin/codesign" <<'SH'
#!/usr/bin/env bash
case "${1:-}" in
  -dv) echo 'Signature=adhoc' >&2; exit 0 ;;
  *) exit 0 ;;
esac
SH
chmod +x "$TMP/bin/codesign"
if PATH="$TMP/bin:$PATH" "$GATE" "$APP" >"$TMP/adhoc.out" 2>&1; then
  echo "FAIL: gate accepted an ad-hoc signature" >&2
  exit 1
fi
grep -q 'not signed by an Apple Distribution identity' "$TMP/adhoc.out"

grep -q 'scripts/check-release-signing.sh' "$ROOT/.github/workflows/release.yml"
grep -q "startsWith(github.ref, 'refs/tags/v')" "$ROOT/.github/workflows/release.yml"
grep -q 'BatSign-QA-AdHoc-IPA.ipa' "$ROOT/.github/workflows/release.yml"
grep -q 'Block public release until distribution signing is configured' "$ROOT/.github/workflows/release.yml"

echo "Release signing gate regression tests passed (missing-profile, untrusted signer, and ad-hoc rejection)."
