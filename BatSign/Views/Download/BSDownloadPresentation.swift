import Foundation

/// Transfer bytes and unpacking are separate phases, never a synthetic 70/30 bar.
struct BSDownloadPresentation {
	enum Phase { case connecting, downloading, processing }

	let phase: Phase
	let fraction: Double?
	let byteText: String

	init(bytes: Int64, expectedBytes: Int64, transferProgress: Double, unpackProgress: Double, isProcessing: Bool) {
		let received = max(0, bytes)
		let total = max(0, expectedBytes)
		phase = isProcessing ? .processing : (received > 0 ? .downloading : .connecting)
		if phase == .processing {
			fraction = unpackProgress.isFinite && unpackProgress > 0 ? min(1, unpackProgress) : nil
		} else {
			fraction = total > 0 ? min(0.99, Double(received) / Double(total)) : nil
		}
		let formatter = ByteCountFormatter()
		formatter.countStyle = .file
		let receivedText = formatter.string(fromByteCount: received)
		byteText = total > 0 ? "\(receivedText) of \(formatter.string(fromByteCount: total))" : receivedText
	}
}
