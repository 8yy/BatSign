#!/usr/bin/env python3
"""Execute actual production candidate/comparator Swift with a provenance value stub."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'BatSign/Backend/Observable/UpdateManager.swift').read_text()
start = '// BEGIN PURE UPDATE CANDIDATE POLICY'
end = '// END PURE UPDATE CANDIDATE POLICY'
assert start in source and end in source, 'Production candidate policy seam is missing'
policy = source.split(start, 1)[1].split(end, 1)[0]
auto = (root / 'BatSign/Backend/Observable/AutoUpdateManager.swift').read_text()
assert 'guard update.allowsAutomaticUpdate else { continue }' in auto
assert '$0.sourceURL.map(UpdateCandidatePolicy.sourceKey)' in auto
assert 'disabled.contains(UpdateCandidatePolicy.sourceKey(url))' in auto
assert 'if complete {\n\t\t\tlastCheckDate = Date()' in auto
assert 'if complete && notifyWhenClean && !silent' in auto
assert 'BSDeviceApps.read($0, using: .unreadable)' in source
assert 'BSDeviceApps.snapshot()' not in source
assert 'let baseline = installedVersion ?? localApp.version ?? sourceAppVersion' in source
assert 'UpdateCandidatePolicy.isRemoteNewer(remoteVersion, than: baseline)' in source
tests = (root / 'tests/UpdateCandidatePolicyTests.swift').read_text()
with tempfile.TemporaryDirectory(prefix='batsign-candidates-') as directory:
    main = Path(directory) / 'main.swift'
    executable = Path(directory) / 'tests'
    main.write_text('import Foundation\nstruct SourceAppProvenance: Equatable {}\n' + policy + '\n' + tests)
    subprocess.run(['swiftc', str(main), '-o', str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
