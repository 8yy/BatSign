#!/bin/bash
set -euo pipefail

# Compile the real model in isolation: the package has no test target and its
# other utilities require iOS APIs. Only SwiftUI Color is replaced below; all
# repository/app decoding, dates, versions, permissions and screenshots are real.
TEST_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PACKAGE_DIR="$(cd -- "$TEST_DIR/../.." && pwd)"
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/repository-decoding.XXXXXX")"
trap 'if [[ "$BUILD_DIR" == "${TMPDIR:-/tmp}"/repository-decoding.* && -d "$BUILD_DIR" ]]; then rm -rf -- "$BUILD_DIR"; fi' EXIT

python3 - "$PACKAGE_DIR" "$BUILD_DIR" <<'PY'
from pathlib import Path
import sys
package, build = map(Path, sys.argv[1:])
model = (package / 'Sources/AltSourceKit/Models/ASRepository.swift').read_text()
assert model.count('import SwiftUI') == 1
(build / 'ASRepository.swift').write_text(model.replace('import SwiftUI', ''))
(build / 'Color.swift').write_text('''import Foundation
// Color rendering is outside this decoder test. Retain its string-only schema.
public struct Color: Decodable, Hashable, Sendable {
    let value: String
    public init(from decoder: Decoder) throws {
        value = try decoder.singleValueContainer().decode(String.self)
    }
}
''')
PY

swiftc -swift-version 5 \
    "$BUILD_DIR/ASRepository.swift" \
    "$BUILD_DIR/Color.swift" \
    "$PACKAGE_DIR/Sources/AltSourceKit/Extensions/Array/Array+safe.swift" \
    "$TEST_DIR/main.swift" \
    -o "$BUILD_DIR/repository-decoding-tests"
"$BUILD_DIR/repository-decoding-tests"
