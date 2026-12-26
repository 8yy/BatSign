#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$(mktemp -d "${TMPDIR:-/tmp}/batsign-certificate-selection.XXXXXX")"
swiftc "$ROOT/BatSign/Backend/Storage/CertificateSelectionSnapshot.swift" \
  "$ROOT/tests/CertificateSelectionTests.swift" -o "$BUILD/selection-tests"
"$BUILD/selection-tests"
swiftc -parse-as-library "$ROOT/tests/CertificateDeleteRollbackTests.swift" -o "$BUILD/rollback-tests"
"$BUILD/rollback-tests"
