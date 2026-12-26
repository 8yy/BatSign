#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="${TMPDIR:-/tmp}/batsign-entitlement-der-type-tests-$$"
trap 'rm -f "$BIN"' EXIT

swiftc \
  "$ROOT/BatSign/Utilities/Handlers/DEREntitlementTypeValidator.swift" \
  "$ROOT/tests/EntitlementDERTypeTests.swift" \
  -o "$BIN"
"$BIN"
