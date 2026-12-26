#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TEST_TMP="$(mktemp -d /tmp/batsign-macho-reader.XXXXXX)"
# Keep generated executables outside the source tree; remove only this verified temp path.
trap 'case "$TEST_TMP" in /tmp/batsign-macho-reader.*) rm -rf -- "$TEST_TMP" ;; esac' EXIT
printf 'int reader_fixture(void) { return 45; }\n' > "$TEST_TMP/fixture.c"
xcrun clang -dynamiclib "$TEST_TMP/fixture.c" -Wl,-install_name,@rpath/ReaderFixture.dylib -o "$TEST_TMP/fixture.dylib"
xcrun swiftc "$ROOT/BatSign/Utilities/MachOReader.swift" "$ROOT/tests/macho-reader/MachOReaderTests.swift" -o "$TEST_TMP/test-reader"
"$TEST_TMP/test-reader" "$TEST_TMP/fixture.dylib"
