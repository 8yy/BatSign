#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="${TMPDIR:-/tmp}/batsign-backup-payload-tests-$$"
trap 'rm -f "$BIN"' EXIT

swiftc \
  "$ROOT/BatSign/Views/Settings/Backup/BackupPayloadValidator.swift" \
  "$ROOT/tests/BackupPayloadValidatorTests.swift" \
  -o "$BIN"
"$BIN"
