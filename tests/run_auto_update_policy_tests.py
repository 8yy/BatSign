#!/usr/bin/env python3
"""Compile the production Foundation-only policy, not a Python reimplementation.
Run from any directory: python3 tests/run_auto_update_policy_tests.py
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / "BatSign/Backend/Observable/AutoUpdateManager.swift").read_text()
start_marker = "// BEGIN PURE AUTO UPDATE POLICY"
end_marker = "// END PURE AUTO UPDATE POLICY"
assert start_marker in source and end_marker in source, "Production pure policy seam is missing"
policy = source.split(start_marker, 1)[1].split(end_marker, 1)[0]

# Supplemental wiring contracts: behavioral assertions below compile production Swift.
# These checks keep automatic entry points attached to that tested policy seam.
assert "checkNow(notifyWhenClean: false, automatic: true)" in source, "Timer must identify automatic checks"
assert "allowsCheck(automatic: automatic || backgroundTask)" in source, "BG must never masquerade as manual"
check_body = source.split("func checkNow(", 1)[1].split("private func _updateBadge", 1)[0]
assert check_body.index("await UpdateManager.shared.checkForUpdates") < check_body.index("guard _automaticPolicy().allowsAutomaticWork") < check_body.index("DownloadManager.shared.startDownload"), "Downloads must recheck policy after fetch"
renewal_body = source.split("func checkRenewals()", 1)[1].split("private func _healthiestCertificate", 1)[0]
assert renewal_body.index("_automaticPolicy().allowsAutomaticWork") < renewal_body.index("Storage.shared"), "Self-heal and renewals must be gated before side effects"
bg_body = source.split("let checkTask = Task { @MainActor in", 1)[1]
assert "guard AutoUpdateManager.shared._automaticPolicy().allowsAutomaticWork" in bg_body, "BG deferral must not reuse stale successful-check state"
assert "usesInterfaceType(.wifi)" in source and "isExpensive" not in source, "Wi-Fi must be an interface, not a pricing heuristic"
tests = (root / "tests/AutoUpdatePolicyTests.swift").read_text()
with tempfile.TemporaryDirectory(prefix="batsign-auto-policy-") as directory:
    main = Path(directory) / "main.swift"
    executable = Path(directory) / "policy-tests"
    main.write_text("import Foundation\n" + policy + "\n" + tests)
    subprocess.run(["swiftc", str(main), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
