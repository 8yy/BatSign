"""Run with python3 BatSign/Views/Download/Tests/test_download_activity.py."""
from pathlib import Path
import subprocess
import tempfile
import unittest

DOWNLOAD = Path(__file__).resolve().parents[1]


class DownloadActivityTests(unittest.TestCase):
    def test_real_byte_and_processing_presentation(self):
        source = DOWNLOAD / "BSDownloadPresentation.swift"
        self.assertTrue(source.exists(), "Missing shared download presentation")
        with tempfile.TemporaryDirectory(prefix="batsign-activity-") as folder:
            root = Path(folder)
            main = root / "main.swift"
            main.write_text('''import Foundation
func expect(_ condition: Bool, _ message: String) {
    if !condition { fatalError(message) }
}
let unknown = BSDownloadPresentation(bytes: 4096, expectedBytes: 0, transferProgress: 0.7, unpackProgress: 0, isProcessing: false)
expect(unknown.fraction == nil, "Unknown length must not invent a percentage")
expect(unknown.byteText.contains("4") && !unknown.byteText.contains(" of "), "Unknown transfer still reports received bytes")
expect(unknown.phase == .downloading, "Received bytes means downloading")
let connecting = BSDownloadPresentation(bytes: 0, expectedBytes: 0, transferProgress: 0, unpackProgress: 0, isProcessing: false)
expect(connecting.phase == .connecting, "No bytes means connecting")
let known = BSDownloadPresentation(bytes: 25, expectedBytes: 100, transferProgress: 0.9, unpackProgress: 0, isProcessing: false)
expect(known.fraction == 0.25, "Transfer percentage must reflect real bytes, not blended progress")
expect(known.byteText.contains(" of "), "Known transfer shows total")
let processing = BSDownloadPresentation(bytes: 100, expectedBytes: 100, transferProgress: 1, unpackProgress: 0.4, isProcessing: true)
expect(processing.phase == .processing && processing.fraction == 0.4, "Unpacking has its own measured progress")
let invalid = BSDownloadPresentation(bytes: -1, expectedBytes: -1, transferProgress: 0, unpackProgress: .nan, isProcessing: true)
expect(invalid.fraction == nil, "Invalid unpack progress must stay indeterminate")
let nearlyDone = BSDownloadPresentation(bytes: 999, expectedBytes: 1000, transferProgress: 1, unpackProgress: 0, isProcessing: false)
expect(nearlyDone.phase == .downloading, "Rounded transfer progress must not claim processing")
let over = BSDownloadPresentation(bytes: 200, expectedBytes: 100, transferProgress: 0, unpackProgress: 0, isProcessing: false)
expect(over.fraction == 0.99, "Keep estimated download progress below complete until processing is confirmed")
print("6 download presentation scenarios passed")
''')
            result = subprocess.run(["swiftc", str(source), str(main), "-o", str(root / "tests")], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            result = subprocess.run([str(root / "tests")], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("6 download presentation scenarios passed", result.stdout)

    def test_shared_manager_native_sheet_and_activity_suppression(self):
        header = (DOWNLOAD / "DownloadHeaderView.swift").read_text()
        activity_path = DOWNLOAD / "BSActivityView.swift"
        self.assertTrue(activity_path.exists(), "Missing dedicated activity view")
        activity = activity_path.read_text()
        self.assertIn("downloadManager.downloads", header)
        self.assertIn("BSDownloadTraySummary(download: download)", header)
        self.assertIn("tabSelection.selection != .activity", header)
        self.assertIn(".sheet(isPresented:", header)
        self.assertIn(".presentationDetents([.medium, .large])", header)
        self.assertIn(".bsLiquidGlassSheet()", header)
        self.assertIn("DownloadManager.shared", activity)
        self.assertIn("LibraryView(embeddedInActivity: true)", activity)
        self.assertNotIn("ActivityView()", activity)
        self.assertNotIn("hasFinishedTransferring", activity + header)
        library = (DOWNLOAD.parent / "Library" / "LibraryView.swift").read_text()
        self.assertIn("_downloadManager.downloads", library)
        self.assertIn("Text(\"Downloads\")", library)
        self.assertNotIn("pauseDownload(", activity)
        self.assertNotIn("retryDownload(", activity)
        self.assertIn("resumeDownload(download)", activity)
        self.assertIn("cancelDownload(download)", activity)


if __name__ == "__main__":
    unittest.main()
