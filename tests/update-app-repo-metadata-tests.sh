#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/update-app-repo-metadata.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin"
cat > "$TMP/bin/curl" <<'CURL'
#!/usr/bin/env bash
set -euo pipefail
OUT=""
WRITE_OUT=0
for ((i=1; i<=$#; i++)); do
  arg="${!i}"
  case "$arg" in
    --output) next=$((i+1)); OUT="${!next}" ;;
    --write-out) WRITE_OUT=1 ;;
  esac
done
if [[ "${MOCK_CURL_FAIL:-0}" == 1 ]]; then echo 'mock transport error' >&2; exit 7; fi
printf '%s' "${MOCK_BODY:-}" > "$OUT"
if [[ "$WRITE_OUT" == 1 ]]; then printf '%s' "${MOCK_STATUS:-200}"; fi
CURL
chmod +x "$TMP/bin/curl"

BASE_REPO="$TMP/app-repo.json"
cp "$ROOT/app-repo.json" "$BASE_REPO"
RELEASE_JSON='{"assets":[{"name":"release-notes.txt","size":17},{"name":"BatSign.ipa","size":123456}]}'

run_update() {
  PATH="$TMP/bin:$PATH" MOCK_BODY="${1:-$RELEASE_JSON}" MOCK_STATUS="${2:-200}" MOCK_CURL_FAIL="${3:-0}" \
    "$SCRIPT" "$BASE_REPO" "https://api.example.test/release" "https://downloads.example.test/v2/BatSign.ipa" "v0.0.5" "2026-10-12T12:00:00Z" >/dev/null 2>&1
}

# The expected asset is selected by name, not by array position.
run_update
jq -e '.apps[0].version == "0.0.5" and .apps[0].size == 123456 and .apps[0].versions[0].size == 123456 and (.apps[0].downloadURL | endswith("/BatSign.ipa"))' "$BASE_REPO" >/dev/null

assert_failure_unchanged() {
  local body="$1" status="${2:-200}" transport="${3:-0}"
  cp "$ROOT/app-repo.json" "$BASE_REPO"
  if run_update "$body" "$status" "$transport"; then
    echo "FAIL: expected metadata updater failure" >&2
    exit 1
  fi
  cmp -s "$BASE_REPO" "$ROOT/app-repo.json" || {
    echo "FAIL: metadata changed despite failed validation" >&2
    exit 1
  }
}

assert_failure_unchanged '{"message":"Not Found"}'
assert_failure_unchanged '{"assets":[]}'
assert_failure_unchanged '{"assets":[{"name":"BatSign.ipa","size":100},{"name":"BatSign.ipa","size":100}]}'
assert_failure_unchanged '{"assets":[{"name":"BatSign.ipa","size":0}]}'
assert_failure_unchanged '{"assets":[{"name":"BatSign.ipa","size":"123"}]}'
assert_failure_unchanged '{"assets":[{"name":"BatSign.ipa","size":123}]}' 503
assert_failure_unchanged "$RELEASE_JSON" 200 1
assert_failure_unchanged 'not-json'

# Ensure the workflow keeps the public release fail-closed and consistent with
# the expected signed IPA name, while the QA artifact remains explicitly separate.
grep -q 'BatSign-QA-AdHoc-IPA.ipa' "$ROOT/.github/workflows/release.yml"
grep -q 'scripts/check-release-signing.sh' "$ROOT/.github/workflows/release.yml"
grep -q 'BatSign.ipa' "$ROOT/.github/workflows/update_repo.yml"
grep -q 'update-app-repo-metadata.sh' "$ROOT/.github/workflows/update_repo.yml"
grep -q 'RELEASE_TAG: \${{ github.event.release.tag_name }}' "$ROOT/.github/workflows/update_repo.yml"
grep -q 'RELEASE_PUBLISHED_AT: \${{ github.event.release.published_at }}' "$ROOT/.github/workflows/update_repo.yml"
grep -q 'contents: write' "$ROOT/.github/workflows/update_repo.yml"
grep -q 'set -euo pipefail' "$ROOT/.github/workflows/update_repo.yml"
if grep -Eq 'TAG="\$\{\{ github\.event\.release\.tag_name \}\}"|DATE="\$\{\{ github\.event\.release\.published_at \}\}"|git commit .*\$\{\{ github\.event\.release\.tag_name \}\}' "$ROOT/.github/workflows/update_repo.yml"; then
  echo "FAIL: release event data was interpolated directly into shell source" >&2
  exit 1
fi
if grep -Eq '^[[:space:]]*(TAG|DATE)="\$\{\{[[:space:]]*github\.event\.release\.(tag_name|published_at)' "$ROOT/.github/workflows/update_repo.yml"; then
  echo "FAIL: release event data was interpolated directly into shell assignments" >&2
  exit 1
fi
if grep -Eq '^  permissions:|^[[:space:]]+permissions:|^([[:space:]]*)contents: write' "$ROOT/.github/workflows/release.yml"; then
  echo "FAIL: QA build workflow must retain read-only repository permissions" >&2
  exit 1
fi
grep -q 'persist-credentials: false' "$ROOT/.github/workflows/release.yml"
grep -q 'permissions:' "$ROOT/.github/workflows/update_repo.yml"
grep -q 'RELEASE_TAG' "$ROOT/.github/workflows/update_repo.yml"
grep -q 'RELEASE_PUBLISHED_AT' "$ROOT/.github/workflows/update_repo.yml"
grep -q 'startsWith(github.ref, '\''refs/tags/v'\'')' "$ROOT/.github/workflows/release.yml"
grep -q 'exit 1' "$ROOT/.github/workflows/release.yml"
grep -q 'Apple Distribution identity' "$ROOT/.github/workflows/release.yml"
if grep -q 'BatSign-QA-AdHoc-IPA.ipa' "$ROOT/.github/workflows/update_repo.yml"; then
  echo "FAIL: metadata updater must not publish the ad-hoc QA artifact" >&2
  exit 1
fi

echo "Repository metadata updater tests passed (asset selection and failure cases)."
