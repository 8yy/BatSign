import Foundation

@main
struct PerformanceIntervalTests {
	static func main() {
		let interval = BSPerformance.begin(.catalogIndex)
		guard let elapsed = interval.finish(count: 12), elapsed >= 0 else { fatalError("interval must produce a nonnegative duration") }
		precondition(interval.finish(.failed) == nil, "an ended interval cannot double-count an outcome")
		let concurrent = BSPerformance.begin(.search)
		let lock = NSLock()
		var winners = 0
		DispatchQueue.concurrentPerform(iterations: 24) { _ in
			if concurrent.finish(.cancelled) != nil {
				lock.lock()
				winners += 1
				lock.unlock()
			}
		}
		precondition(winners == 1, "racing callbacks must emit exactly one result")
		print("PASS: monotonic performance intervals and exactly-once completion")
	}
}
