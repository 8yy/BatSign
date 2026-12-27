#!/usr/bin/env bash
# Regenerate the local README downloads badge from GitHub release asset counts.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO="${1:-8yy/BatSign}"
OUT="${2:-$ROOT/.github/badges/downloads.svg}"
RELEASE_OUT="${RELEASE_OUT:-$ROOT/.github/badges/release.svg}"

TOTAL=0
PAGE=1
LATEST_TAG=""
while :; do
  URL="https://api.github.com/repos/$REPO/releases?per_page=100&page=$PAGE"
  if [[ -n "${GH_TOKEN:-}" ]]; then
    RESPONSE=$(curl --silent --show-error --fail --location --header 'Accept: application/vnd.github+json' --header "Authorization: Bearer $GH_TOKEN" "$URL")
  else
    RESPONSE=$(curl --silent --show-error --fail --location --header 'Accept: application/vnd.github+json' "$URL")
  fi
  COUNT=$(jq 'length' <<<"$RESPONSE")
  [[ "$COUNT" -eq 0 ]] && break
  if [[ -z "$LATEST_TAG" ]]; then
    LATEST_TAG=$(jq -r '.[0].tag_name // empty' <<<"$RESPONSE")
  fi
  PAGE_TOTAL=$(jq '[.[].assets[].download_count] | add // 0' <<<"$RESPONSE")
  TOTAL=$((TOTAL + PAGE_TOTAL))
  [[ "$COUNT" -lt 100 ]] && break
  PAGE=$((PAGE + 1))
done

if [[ "$TOTAL" -ge 1000000 ]]; then
  LABEL="$(awk -v n="$TOTAL" 'BEGIN { printf "%.1fm", n / 1000000 }' | sed 's/\.0m$/m/')"
elif [[ "$TOTAL" -ge 1000 ]]; then
  LABEL="$(awk -v n="$TOTAL" 'BEGIN { printf "%.1fk", n / 1000 }' | sed 's/\.0k$/k/')"
else
  LABEL="$TOTAL"
fi

LEFT="DOWNLOADS"
LW=$(( ${#LEFT} * 11 + 22 ))
[[ "$LW" -lt 46 ]] && LW=46
RW=$(( ${#LABEL} * 11 + 22 ))
[[ "$RW" -lt 46 ]] && RW=46
W=$((LW + RW))

cat > "$OUT" <<EOF
<svg xmlns="http://www.w3.org/2000/svg" width="$W" height="28" role="img" aria-label="Downloads: $TOTAL">
  <title>Downloads: $TOTAL</title>
  <clipPath id="r"><rect width="$W" height="28" rx="3"/></clipPath>
  <g clip-path="url(#r)">
    <rect width="$LW" height="28" fill="#555"/>
    <rect x="$LW" width="$RW" height="28" fill="#007ec6"/>
  </g>
  <g fill="#fff" text-anchor="middle" font-family="Verdana,Geneva,DejaVu Sans,sans-serif" font-size="11" font-weight="700" letter-spacing="0.6">
    <text x="$(awk -v w="$LW" 'BEGIN { print w / 2 + 1 }')" y="18">$LEFT</text>
    <text x="$(awk -v l="$LW" -v r="$RW" 'BEGIN { print l + r / 2 - 1 }')" y="18">$(tr '[:lower:]' '[:upper:]' <<<"$LABEL")</text>
  </g>
</svg>
EOF

echo "Updated downloads badge: $TOTAL downloads ($LABEL)"

if [[ -n "$LATEST_TAG" ]]; then
  RELEASE_LABEL="${LATEST_TAG#v}"
  LEFT="RELEASE"
  LW=$(( ${#LEFT} * 11 + 22 ))
  [[ "$LW" -lt 46 ]] && LW=46
  RW=$(( ${#RELEASE_LABEL} * 11 + 22 ))
  [[ "$RW" -lt 46 ]] && RW=46
  W=$((LW + RW))
  cat > "$RELEASE_OUT" <<EOF
<svg xmlns="http://www.w3.org/2000/svg" width="$W" height="28" role="img" aria-label="Release: $RELEASE_LABEL">
  <title>Release: $RELEASE_LABEL</title>
  <clipPath id="r"><rect width="$W" height="28" rx="3"/></clipPath>
  <g clip-path="url(#r)">
    <rect width="$LW" height="28" fill="#555"/>
    <rect x="$LW" width="$RW" height="28" fill="#007ec6"/>
  </g>
  <g fill="#fff" text-anchor="middle" font-family="Verdana,Geneva,DejaVu Sans,sans-serif" font-size="11" font-weight="700" letter-spacing="0.6">
    <text x="$(awk -v w="$LW" 'BEGIN { print w / 2 + 1 }')" y="18">$LEFT</text>
    <text x="$(awk -v l="$LW" -v r="$RW" 'BEGIN { print l + r / 2 - 1 }')" y="18">$(awk -v v="$RELEASE_LABEL" 'BEGIN { print v }' | tr '[:lower:]' '[:upper:]')</text>
  </g>
</svg>
EOF
  echo "Updated release badge: $RELEASE_LABEL"
fi
