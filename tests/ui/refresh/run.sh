#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
if [[ "${1:-}" == "--check" ]]; then
  MODE=check
elif [[ "${1:-}" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$ ]]; then
  MODE=test
  UDID="$1"
else
  printf 'Usage: %s <booted simulator UDID> | --check\n' "$0" >&2
  exit 2
fi
for dependency in python3 xcodegen xcrun; do
  command -v "$dependency" >/dev/null || { printf 'Missing dependency: %s\n' "$dependency" >&2; exit 1; }
done
WORK="$(mktemp -d "${TMPDIR:-/tmp}/batsign-refresh-ui.XXXXXX")"
FIXTURE_PID=""
cleanup() {
  if [[ -n "$FIXTURE_PID" ]]; then
    if kill -0 "$FIXTURE_PID" 2>/dev/null; then
      kill "$FIXTURE_PID" 2>/dev/null || true
      for _ in {1..20}; do
        kill -0 "$FIXTURE_PID" 2>/dev/null || break
        sleep 0.1
      done
      if kill -0 "$FIXTURE_PID" 2>/dev/null; then kill -KILL "$FIXTURE_PID" 2>/dev/null || true; fi
    fi
    wait "$FIXTURE_PID" 2>/dev/null || true
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
printf 'Refresh acceptance evidence: %s\n' "$WORK"
cp "$ROOT/project.yml" "$ROOT/RefreshAcceptanceUITests.swift" "$WORK/"
RUN_ID="$(python3 -I -c 'import uuid; print(uuid.uuid4())')"
python3 -I "$ROOT/fixture_server.py" --ready-file "$WORK/fixture-ready.json" --run-id "$RUN_ID" --stats-file "$WORK/fixture-stats.json" > "$WORK/fixture.log" 2>&1 &
FIXTURE_PID=$!
# The server binds port zero before publishing ready data; no fixed-port race or reuse.
python3 -I - "$WORK" "$RUN_ID" "$FIXTURE_PID" <<'PY'
import json
import os
from pathlib import Path
import sys
import time
import urllib.request
work, run_id, pid = Path(sys.argv[1]), sys.argv[2], int(sys.argv[3])
deadline = time.monotonic() + 8
last_error = None
while time.monotonic() < deadline:
    try:
        os.kill(pid, 0)
        ready = json.loads((work / 'fixture-ready.json').read_text())
        assert ready['runID'] == run_id
        base = ready['baseURL']
        assert base.startswith('http://127.0.0.1:')
        with urllib.request.urlopen(base + '/health', timeout=0.5) as response:
            assert json.load(response) == ready
        (work / 'FixtureConfiguration.swift').write_text(
            'import Foundation\n'
            'enum FixtureConfiguration {\n'
            '  static let baseURL = URL(string: ' + json.dumps(base) + ')!\n'
            '  static let runID = ' + json.dumps(run_id) + '\n}\n')
        break
    except (OSError, ValueError, AssertionError) as error:
        last_error = error
        time.sleep(0.1)
else:
    raise SystemExit('Fixture did not become ready within 8 seconds: ' + str(last_error))
PY
xcodegen generate --spec "$WORK/project.yml" --project "$WORK" > "$WORK/project.log" 2>&1
if [[ "$MODE" == check ]]; then
  python3 -I "$ROOT/fixture_server.py" --self-test
  xcrun swiftc -frontend -parse "$WORK/RefreshAcceptanceUITests.swift" "$WORK/FixtureConfiguration.swift"
  printf 'Local fixture, startup/teardown, project generation and Swift parse passed; no simulator executed. Evidence: %s\n' "$WORK"
  exit 0
fi
# Requires an already installed Debug app with -seedsource support. This runner
# builds only its UI-test bundle, never the production app, and deletes no data.
xcodebuild -project "$WORK/BatSignRefreshAcceptance.xcodeproj" \
  -scheme RefreshAcceptanceTests -destination "platform=iOS Simulator,id=$UDID" \
  -destination-timeout 20 -parallel-testing-enabled NO -maximum-test-execution-time-allowance 180 \
  -derivedDataPath "$WORK/derived" -resultBundlePath "$WORK/results.xcresult" \
  CODE_SIGNING_ALLOWED=NO test > "$WORK/ui.log" 2>&1 || {
  printf 'Refresh acceptance failed. Evidence: %s\n' "$WORK" >&2
  exit 1
}
printf 'Refresh acceptance passed. Evidence: %s\n' "$WORK"
