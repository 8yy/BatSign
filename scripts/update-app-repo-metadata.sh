#!/usr/bin/env bash
# Safely update AltStore-style metadata from the published GitHub release.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_FILE="${1:-$ROOT/app-repo.json}"
API_URL="${2:-}"
DOWNLOAD_URL="${3:-}"
RELEASE_TAG="${4:-}"
PUBLISHED_AT="${5:-}"
AUTH_TOKEN="${6:-${GH_TOKEN:-}}"

if [[ -z "$API_URL" || -z "$DOWNLOAD_URL" || -z "$RELEASE_TAG" || -z "$PUBLISHED_AT" ]]; then
  echo "Usage: $0 APP_REPO_JSON API_URL DOWNLOAD_URL RELEASE_TAG PUBLISHED_AT" >&2
  exit 2
fi
if [[ ! -f "$REPO_FILE" ]]; then
  echo "ERROR: app repository metadata file not found: $REPO_FILE" >&2
  exit 2
fi
if [[ ! "$RELEASE_TAG" =~ ^v[0-9]+([.][0-9A-Za-z-]+)*$ ]]; then
  echo "ERROR: refusing malformed release tag: $RELEASE_TAG" >&2
  exit 2
fi
if [[ -z "$PUBLISHED_AT" || "$PUBLISHED_AT" == "null" ]]; then
  echo "ERROR: release has no published_at timestamp" >&2
  exit 2
fi

RESPONSE=$(mktemp)
UPDATED=$(mktemp "${REPO_FILE}.tmp.XXXXXX")
trap 'rm -f "$RESPONSE" "$UPDATED"' EXIT

# --fail rejects HTTP errors; --show-error surfaces transport failures; write
# the body to a file so HTTP/API/JSON errors never become an empty size value.
curl_args=(--silent --show-error --location --fail --output "$RESPONSE" --write-out '%{http_code}' --header 'Accept: application/vnd.github+json' --header 'X-GitHub-Api-Version: 2022-11-28')
if [[ -n "$AUTH_TOKEN" ]]; then curl_args+=(--header "Authorization: Bearer $AUTH_TOKEN"); fi
if ! HTTP_STATUS=$(curl "${curl_args[@]}" "$API_URL"); then
  echo "ERROR: GitHub release API request failed" >&2
  exit 1
fi
if [[ ! "$HTTP_STATUS" =~ ^[0-9]{3}$ || "$HTTP_STATUS" != "200" ]]; then
  echo "ERROR: GitHub release API returned HTTP $HTTP_STATUS" >&2
  exit 1
fi

if ! jq -e 'type == "object" and (.assets | type == "array")' "$RESPONSE" >/dev/null; then
  echo "ERROR: GitHub release API response is not a release object with an assets array" >&2
  exit 1
fi

# Require exactly one expected asset, and require a positive integer size.
ASSET_COUNT=$(jq '[.assets[] | select(.name == "BatSign.ipa")] | length' "$RESPONSE")
if [[ "$ASSET_COUNT" != "1" ]]; then
  echo "ERROR: expected exactly one release asset named BatSign.ipa; found $ASSET_COUNT" >&2
  exit 1
fi
SIZE=$(jq -er '[.assets[] | select(.name == "BatSign.ipa")][0].size | select(type == "number" and . > 0 and floor == .)' "$RESPONSE") || {
  echo "ERROR: BatSign.ipa has a missing or invalid asset size" >&2
  exit 1
}

VERSION="${RELEASE_TAG#v}"
if ! jq -e '.apps | type == "array" and length > 0 and (.[0].versions | type == "array" and length > 0)' "$REPO_FILE" >/dev/null; then
  echo "ERROR: metadata must contain apps[0] and apps[0].versions[0]" >&2
  exit 1
fi

if ! jq \
  --arg version "$VERSION" \
  --arg date "$PUBLISHED_AT" \
  --arg url "$DOWNLOAD_URL" \
  --argjson size "$SIZE" \
  '
    .apps[0].version = $version |
    .apps[0].versionDate = $date |
    .apps[0].size = $size |
    .apps[0].downloadURL = $url |
    .apps[0].versions[0].version = $version |
    .apps[0].versions[0].date = $date |
    .apps[0].versions[0].size = $size |
    .apps[0].versions[0].downloadURL = $url
  ' "$REPO_FILE" > "$UPDATED"; then
  echo "ERROR: unable to update repository metadata" >&2
  exit 1
fi

# Validate the generated JSON and key fields before replacing the source file.
if ! jq -e --arg v "$VERSION" --arg u "$DOWNLOAD_URL" --argjson s "$SIZE" \
  '.apps[0].version == $v and .apps[0].versions[0].version == $v and .apps[0].size == $s and .apps[0].versions[0].size == $s and .apps[0].downloadURL == $u and .apps[0].versions[0].downloadURL == $u' \
  "$UPDATED" >/dev/null; then
  echo "ERROR: generated metadata failed validation; original file was not changed" >&2
  exit 1
fi
mv "$UPDATED" "$REPO_FILE"
echo "Updated app repository metadata for $RELEASE_TAG (BatSign.ipa, $SIZE bytes)."
