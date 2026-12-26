#!/usr/bin/env python3
"""Compile the real context policy with the production signing options value type."""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[1]
source = (root / 'BatSign/Backend/Observable/AutoSignManager.swift').read_text()
start = '// BEGIN PURE UPDATE SIGNING CONTEXT'
end = '// END PURE UPDATE SIGNING CONTEXT'
assert start in source and end in source, 'Update signing context policy is missing'
policy = source.split(start, 1)[1].split(end, 1)[0]
download = (root / 'BatSign/Backend/Observable/DownloadManager.swift').read_text()
updater = (root / 'BatSign/Backend/Observable/AutoUpdateManager.swift').read_text()
importer = (root / 'BatSign/Utilities/Handlers/AppFileHandler.swift').read_text()
assert updater.count('updateSigningContext: signingContext') == 2
assert '$0.updateSigningContext == updateSigningContext' in download, 'URL dedup must not merge different targets'
assert 'let transferID = _transferID' in importer, 'recovery must classify updates without a live Download'
assert '(isManualUpdateDownload || isAutoUpdateDownload) && updateContext == nil' in importer
process = source.split('private func _process(', 1)[1].split('// MARK: - Install', 1)[0]
update_branch = process.split('if job.reason == .autoUpdate {', 1)[1].split('} else {', 1)[0]
assert '_updateCertificate(for: context)' in update_branch and '_certificate(for:' not in update_branch
assert 'options = context.signingOptions' in update_branch
assert 'updateContext: job.updateContext' in process, 'retry must preserve identity'
assert 'job.reason != .autoUpdate && BSJobJournal.shared.record' in process, 'legacy recovery must not downgrade updates to default signing'
# Options dependencies are pure Foundation enums/value types; compile the actual files.
options = root / 'BatSign/Backend/Options'
files = [options / 'SigningOptions.swift']
models = (root / 'BatSign/Backend/Observable/TweakLibraryModels.swift').read_text()
configuration = models.split('struct TweakInjectionConfiguration:', 1)[1].split('struct TweakLibraryComponent:', 1)[0]
configuration = 'struct TweakInjectionConfiguration:' + configuration
localization = 'extension String { static func localized(_ value: String) -> String { value } }\n'
with tempfile.TemporaryDirectory(prefix='update-signing-context-') as directory:
    main = Path(directory) / 'main.swift'
    main.write_text('import Foundation\n' + localization + configuration + policy + '\n' + (root / 'tests/UpdateSigningContextTests.swift').read_text())
    exe = Path(directory) / 'tests'
    subprocess.run(['swiftc', *map(str, files), str(main), '-o', str(exe)], check=True)
    subprocess.run([str(exe)], check=True)
