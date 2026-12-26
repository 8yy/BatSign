#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/batsign-experience-ui.XXXXXX")"
cp "$ROOT/project.yml" "$ROOT/ExperienceUITests.swift" "$WORK/"
xcodegen generate --spec "$WORK/project.yml" --project "$WORK"
xcodebuild -project "$WORK/BatSignExperienceUITests.xcodeproj" \
  -scheme ExperienceUITests -destination "platform=iOS Simulator,id=${1:?Pass a booted simulator UDID}" \
  -derivedDataPath "$WORK/derived" -resultBundlePath "$WORK/results.xcresult" \
  CODE_SIGNING_ALLOWED=NO test > "$WORK/ui.log" 2>&1 || {
  printf 'UI test failed. Evidence: %s\n' "$WORK"
  exit 1
}
printf 'UI tests passed. Evidence: %s\n' "$WORK"
