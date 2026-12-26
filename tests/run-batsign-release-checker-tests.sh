#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$(mktemp -d "${TMPDIR:-/tmp}/batsign-release-tests.XXXXXX")"
# Keep the temporary executable outside the checkout; no app/project edits required.
swiftc "$ROOT/BatSign/Utilities/BatSignReleaseChecker.swift" \
  "$ROOT/tests/BatSignReleaseCheckerTests.swift" -o "$BUILD/release-tests"
"$BUILD/release-tests"
