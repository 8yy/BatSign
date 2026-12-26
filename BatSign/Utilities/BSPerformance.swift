import Foundation
import OSLog

enum BSPerformance {
	enum Stage: String {
		case launchPresentation, catalogIndex, search, archiveCopy, archivePackage, manifestValidation
	}

	enum Outcome: String {
		case completed, cancelled, failed
	}

	private static let signposter = OSSignposter(subsystem: "app.batsign.ios", category: "performance")
	private static let logger = Logger(subsystem: "app.batsign.ios", category: "performance")
	static let launchPresentation = begin(.launchPresentation)

	final class Interval: @unchecked Sendable {
		private let lock = NSLock()
		private let stage: Stage
		private let state: OSSignpostIntervalState
		private let started = DispatchTime.now().uptimeNanoseconds
		private var ended = false

		fileprivate init(stage: Stage) {
			self.stage = stage
			state = signposter.beginInterval("BatSign stage", id: signposter.makeSignpostID(), "stage=\(stage.rawValue, privacy: .public)")
		}

		@discardableResult
		func finish(_ outcome: Outcome = .completed, count: Int = 0) -> Double? {
			lock.lock()
			guard !ended else { lock.unlock(); return nil }
			ended = true
			lock.unlock()
			let milliseconds = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
			signposter.endInterval("BatSign stage", state, "stage=\(self.stage.rawValue, privacy: .public), outcome=\(outcome.rawValue, privacy: .public)")
			logger.info("stage=\(self.stage.rawValue, privacy: .public), outcome=\(outcome.rawValue, privacy: .public), duration_ms=\(milliseconds, privacy: .public), count=\(max(0, count), privacy: .public)")
			return milliseconds
		}
	}

	static func begin(_ stage: Stage) -> Interval { Interval(stage: stage) }
}
