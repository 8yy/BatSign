#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="${TMPDIR:-/tmp}/batsign-tweak-archive-tests-$$"
MACHO_SOURCE="${TMPDIR:-/tmp}/batsign-tweak-analysis-macho-$$.swift"
NATIVE_BIN="${TMPDIR:-/tmp}/batsign-native-archive-path-tests-$$"
DECOMP_BIN="${TMPDIR:-/tmp}/batsign-bounded-decompression-tests-$$"
PATH_POLICY_BIN="${TMPDIR:-/tmp}/batsign-native-archive-path-policy-tests-$$"
CERT_QUARANTINE_BIN="${TMPDIR:-/tmp}/batsign-certificate-directory-quarantine-tests-$$"
ENTITLEMENTS_BIN="${TMPDIR:-/tmp}/batsign-entitlement-der-type-tests-$$"
trap 'rm -f "$BIN" "$MACHO_SOURCE" "$NATIVE_BIN" "$DECOMP_BIN" "$PATH_POLICY_BIN" "$CERT_QUARANTINE_BIN" "$ENTITLEMENTS_BIN"' EXIT

swiftc \
  "$ROOT/BatSign/Backend/Storage/CertificateDirectoryQuarantine.swift" \
  "$ROOT/tests/CertificateDirectoryQuarantineTests.swift" \
  -o "$CERT_QUARANTINE_BIN"
"$CERT_QUARANTINE_BIN"

# Exercise the actual production entitlement-type predicate while deliberately
# avoiding certificate setup and the native signer, which are integration-only.
swiftc \
  "$ROOT/BatSign/Utilities/Handlers/DEREntitlementTypeValidator.swift" \
  "$ROOT/tests/EntitlementDERTypeTests.swift" \
  -o "$ENTITLEMENTS_BIN"
"$ENTITLEMENTS_BIN"

# Extract the production Mach-O parser verbatim so the focused harness can
# exercise it without linking the app.s engine/SWCompression dependencies.
SERVICE="$ROOT/BatSign/Utilities/Handlers/TweakAnalysisService.swift"
# Parse balanced braces after locating each declaration, rather than relying
# on hard-coded line ranges that silently drift as this service evolves.
extract_braced_declaration() {
  local marker="$1" source="$2"
  awk -v marker="$marker" '
    index($0, marker) { copying = 1 }
    copying {
      print
      line = $0
      opens = gsub(/\{/, "{", line)
      closes = gsub(/\}/, "}", line)
      depth += opens - closes
      if (depth > 0 && saw_open == 0 && opens > 0) saw_open = 1
      if (saw_open && depth == 0) exit
    }
  ' "$source"
}
{
  printf 'import Foundation\n'
  extract_braced_declaration 'struct TweakMachOAnalysis:' "$SERVICE"
  printf '\nenum TweakAnalysisError: Error { case unreadableFile, unsupportedMachO, malformedMachO }\n'
  printf '\nenum TweakAnalysisService {\n'
  printf '    static func rpaths(inMachOData data: Data) throws -> [String] { try parseRPaths(in: data) }\n'
  # Pull the exact parseRPaths method and its u32/u64 helpers. The generic
  # declaration extractor deliberately avoids analyzeMachO's app-only imports.
  extract_braced_declaration '    private static func parseRPaths(in data: Data)' "$SERVICE"
  extract_braced_declaration '    private static func u32(_ data: Data' "$SERVICE"
  extract_braced_declaration '    private static func u64(_ data: Data' "$SERVICE"
  printf '}\n'
} > "$MACHO_SOURCE"

swiftc \
  "$ROOT/BatSign/Utilities/ARDecompression/Models/ARFileModel.swift" \
  "$ROOT/BatSign/Utilities/ARDecompression/TarArchiveBounds.swift" \
  "$ROOT/BatSign/Utilities/ARDecompression/AR.swift" \
  "$ROOT/BatSign/Backend/Observable/TweakTargetRule.swift" \
  "$ROOT/BatSign/Views/Sources/RepositoryRefreshPolicy.swift" \
  "$ROOT/BatSign/Utilities/Handlers/DebianDependencyParser.swift" \
  "$ROOT/BatSign/Utilities/Handlers/ZipArchiveSafety.swift" \
  "$MACHO_SOURCE" \
  "$ROOT/tests/TweakArchiveTests.swift" \
  -o "$BIN"
"$BIN"

# Keep the native ZIP member-path policy executable independently from the app
# importer. The packaged engine snapshot originally omitted the header
# referenced by NativeArchivePathTests.cpp. Exercise the policy independently
# and test production integration separately; never silently skip this gate.
if [[ -f "$ROOT/BatSignEngine/src/common/archive_path_safety.h" ]]; then
  clang++ -std=c++17 -Wall -Wextra -Werror \
    "$ROOT/tests/NativeArchivePathTests.cpp" \
    -o "$NATIVE_BIN"
  "$NATIVE_BIN"
else
  clang++ -std=c++17 -Wall -Wextra -Werror \
    "$ROOT/tests/NativeArchivePathPolicyTests.cpp" \
    -o "$PATH_POLICY_BIN"
  "$PATH_POLICY_BIN"
  echo "BLOCKED: BatSignEngine/src/common/archive_path_safety.h is absent; native signing-engine integration is not verified by this checkout." >&2
fi

clang -std=c11 -Wall -Wextra -Werror \
  "$ROOT/BatSign/Utilities/ARDecompression/BoundedDecompression.c" \
  "$ROOT/tests/BoundedDecompressionTests.c" -lz -lbz2 -o "$DECOMP_BIN"
"$DECOMP_BIN"
