#!/usr/bin/env python3
"""Compile the production handler with real SwiftUI isolation, without an app build.

Only the unavailable app/ZIP dependencies are test doubles. The ArchiveHandler
class body is extracted verbatim; no actor annotations or method rewrites are
injected. Filesystem copies, moves and cleanup use Foundation FileManager.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / "BatSign/Utilities/Handlers/ArchiveHandler.swift").read_text()
assert source.count("import Zip\n") == 1
source = source.replace("import Zip\n", "")
with tempfile.TemporaryDirectory(prefix="batsign-archive-handler-") as directory:
    work = Path(directory)
    production = work / "ArchiveHandler.swift"
    production.write_text(source)
    binary = work / "tests"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "5",
        "-strict-concurrency=complete", "-warn-concurrency", "-warnings-as-errors",
        str(production), str(ROOT / "BatSign/Utilities/BSPerformance.swift"),
        str(ROOT / "tests/ArchiveHandlerTests.swift"),
        "-o", str(binary),
    ], check=True, timeout=60)
    subprocess.run([str(binary), str(work / "fixtures")], check=True, timeout=30)
