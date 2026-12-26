//
//  BSBackgroundTasks.swift
//  BatSign
//
//  The part of "keep working in the background" that survives the process.
//
//  The silent audio hold keeps the app scheduled while it has work, and that is
//  what carries a signing job and the install hand-off after it. It cannot,
//  however, survive the process being *taken away*: memory pressure at the wrong
//  moment, a crash, or the user swiping the app out of the switcher ends
//  everything held inside it, and the install the user was waiting for is left
//  half-done with nothing to say why.
//
//  So there are two more things here.
//
//  A journal — `BSJobJournal`. The transfer that is in flight is written down:
//  where it came from, which package it has already staged on disk, how many
//  times it has been tried. It is cleared only when the job is genuinely over,
//  so anything still in it at launch is, by definition, a job that was
//  interrupted. It lives behind a lock rather than on the main actor because the
//  transfer writes to it from URLSession's own queue, where hopping to the main
//  actor to note that a file arrived is not something a download should have to
//  do.
//
//  A processing request — `BSBackgroundTasks`. While work is running the app
//  asks the system for a `BGProcessingTask`, and that request outlives the
//  process: it is what lets iOS wake the app later to finish what it was doing.
//  It is also the switch the user is looking at — Settings ▸ Background App
//  Refresh is the system's permission for exactly this, which is why the app
//  declares the `processing` and `fetch` background modes and not only `audio`.
//  Turning that switch off does not stop signing; it stops the app being woken
//  to finish a job it was killed in the middle of.
//
//  Registration happens in `didFinishLaunching`, because a handler registered
//  after launch returns is a handler iOS refuses to run.
//

import Foundation
import UIKit
import BackgroundTasks
import OSLog

/// Work that was in flight, written down so it can be picked up.
struct BSPendingJob: Codable {
	/// The package's remote URL, as handed to the transfer. Empty for a job that
	/// has no transfer of its own — a re-sign of something already on disk.
	var url: String
	/// The transfer's own identifier.
	var transferID: String
	/// The app it will become, when the caller knew.
	var bundleID: String?
	var name: String?
	/// The package staged on disk once the bytes have arrived. When this is
	/// set, resuming means signing what is already here instead of fetching it
	/// again.
	var localPackagePath: String?
	/// The library record a signing job belongs to, for work that is not a
	/// transfer: a re-sign, a renewal, an install from a notification. Signing is
	/// minutes of CPU inside this process and a kill in the middle of it leaves
	/// nothing on disk to find — this is what tells the next launch which app was
	/// being signed.
	var signingUUID: String?
	/// How many times this job has been picked up after an interruption.
	var attempts: Int = 0
	/// Optional for journals written before per-request customization existed.
	var signingOptions: Options?
	var signingIconData: Data?
	/// Optional for journals written before catalog artwork was retained.
	var artworkURL: URL?

	static let maximumOptionsBytes = 1024 * 1024
	static let maximumIconBytes = 4 * 1024 * 1024
	static let maximumJournalBytes = 64 * 1024 * 1024

	static func validCustomization(options: Options?, iconData: Data?) -> Bool {
		guard (iconData?.count ?? 0) <= maximumIconBytes else { return false }
		guard let options else { return true }
		guard let data = try? JSONEncoder().encode(options) else { return false }
		return data.count <= maximumOptionsBytes
	}

	/// Whether picking this up needs the network. A staged package does not; a
	/// re-sign does not; a transfer that never arrived does.
	var needsNetwork: Bool {
		localPackagePath == nil && signingUUID == nil
	}
}

/// The record of the job in flight, on disk and behind a lock.
///
/// Written before a transfer starts and cleared when the whole job is over,
/// which is what makes "still in the journal at launch" and "interrupted" the
/// same statement. It is deliberately not main-actor state: `URLSession` calls
/// its delegate on its own queue, and a download should not have to reach the
/// main actor to say that a file has arrived.
final class BSJobJournal: @unchecked Sendable {
	static let shared = BSJobJournal()

	private static let log = Logger(subsystem: "app.batsign.ios", category: "background")
	/// The old home of the journal. UserDefaults is written through cfprefsd,
	/// and on a hard kill — the exact event this journal exists to survive — the
	/// daemon's cache and the disk can part ways, losing the record. It is read
	/// once here as a migration and never written again.
	private static let legacyKey = "BatSign.pendingJob"
	/// The journal lives in its own file, written atomically by this process
	/// alone: no daemon between the write and the disk, so a kill mid-download
	/// leaves either the old record or the new one, never nothing.
	private static var defaultFileURL: URL = {
		let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
		try? FileManager.default.createDirectoryIfNeeded(at: base)
		return base.appendingPathComponent("pending-job.json")
	}()

	private let lock = NSLock()
	private let fileURL: URL
	private let defaults: UserDefaults
	private var _jobs: [String: BSPendingJob] = [:]

	init(fileURL: URL = BSJobJournal.defaultFileURL, defaults: UserDefaults = .standard) {
		self.fileURL = fileURL
		self.defaults = defaults
		_jobs = _load()
	}

	/// Compatibility projection only. Recovery coordinators must enumerate
	/// pendingJobs before they can claim to resume every interrupted transfer.
	var pending: BSPendingJob? {
		lock.lock(); defer { lock.unlock() }
		return _jobs.keys.sorted().first.flatMap { _jobs[$0] }
	}

	var pendingJobs: [String: BSPendingJob] {
		lock.lock(); defer { lock.unlock() }
		return _jobs
	}

	func pending(transferID: String) -> BSPendingJob? {
		lock.lock(); defer { lock.unlock() }
		return _jobs[transferID]
	}

	/// A task description is authoritative. URL-only legacy tasks are adopted
	/// only when exactly one transfer matches; ambiguity must not steal a job.
	func pending(transferID: String?, url: URL) -> BSPendingJob? {
		lock.lock(); defer { lock.unlock() }
		if let transferID, !transferID.isEmpty {
			guard let job = _jobs[transferID], job.signingUUID == nil,
				job.url == url.absoluteString else { return nil }
			return job
		}
		let matches = _jobs.values.filter { $0.signingUUID == nil && $0.url == url.absoluteString }
		return matches.count == 1 ? matches.first : nil
	}

	@discardableResult
	func record(transfer id: String, url: URL, bundleID: String?, name: String?, signingOptions: Options? = nil, signingIconData: Data? = nil, artworkURL: URL? = nil) -> Bool {
		guard BSPendingJob.validCustomization(options: signingOptions, iconData: signingIconData) else { return false }
		lock.lock(); defer { lock.unlock() }
		// Re-recording a recovered transfer must retain its staged package and
		// retry budget. Reusing an ID for different work is not a safe overwrite.
		if let current = _jobs[id] {
			guard current.url == url.absoluteString, current.signingUUID == nil,
				(signingOptions == nil || signingOptions == current.signingOptions),
				(signingIconData == nil || signingIconData == current.signingIconData) else { return false }
			var updated = current
			updated.bundleID = bundleID ?? current.bundleID
			updated.name = name ?? current.name
			updated.artworkURL = artworkURL ?? current.artworkURL
			var jobs = _jobs
			jobs[id] = updated
			guard _save(jobs) else { return false }
			_jobs = jobs
			return true
		}
		var jobs = _jobs
		jobs[id] = BSPendingJob(url: url.absoluteString, transferID: id, bundleID: bundleID, name: name, signingOptions: signingOptions, signingIconData: signingIconData, artworkURL: artworkURL)
		guard _save(jobs) else { return false }
		_jobs = jobs
		return true
	}

	/// Signing owns its UUID key, independently of concurrent transfers/signers.
	@discardableResult
	func record(signing uuid: String, name: String?, signingOptions: Options? = nil, signingIconData: Data? = nil) -> Bool {
		guard BSPendingJob.validCustomization(options: signingOptions, iconData: signingIconData) else { return false }
		lock.lock(); defer { lock.unlock() }
		if let current = _jobs[uuid] {
			// An exact retry may retain its budget, but never replace a transfer,
			// another signing owner, or this app's differently customized request.
			guard current.signingUUID == uuid && current.url.isEmpty,
				current.localPackagePath == nil,
				current.signingIconData == signingIconData else { return false }
			if current.signingOptions == signingOptions { return true }
			// Journals predating customization have no options to replay. Freeze
			// their first resolved snapshot durably, retaining the original owner,
			// icon and interruption budget. Never replace a nonnil snapshot.
			guard current.signingOptions == nil, signingOptions != nil else { return false }
			var updated = current
			updated.signingOptions = signingOptions
			var jobs = _jobs
			jobs[uuid] = updated
			guard _save(jobs) else { return false }
			_jobs = jobs
			return true
		}
		var pending = BSPendingJob(url: "", transferID: uuid, name: name, signingOptions: signingOptions, signingIconData: signingIconData)
		pending.signingUUID = uuid
		var jobs = _jobs
		jobs[uuid] = pending
		guard _save(jobs) else { return false }
		_jobs = jobs
		return true
	}

	func stage(transfer id: String, package: URL) {
		lock.lock(); defer { lock.unlock() }
		guard var pending = _jobs[id] else { return }
		pending.localPackagePath = package.path
		var jobs = _jobs
		jobs[id] = pending
		if _save(jobs) { _jobs = jobs }
	}

	func noteAttempt(expectedTransferID: String, expectedSigningUUID: String?) -> BSPendingJob? {
		lock.lock(); defer { lock.unlock() }
		guard var pending = _jobs[expectedTransferID], pending.signingUUID == expectedSigningUUID else { return nil }
		pending.attempts += 1
		var jobs = _jobs
		jobs[expectedTransferID] = pending
		guard _save(jobs) else { return nil }
		_jobs = jobs
		return pending
	}

	@discardableResult
	func clearIf(transferID: String) -> Bool {
		lock.lock(); defer { lock.unlock() }
		guard let current = _jobs[transferID] else { return false }
		return _clear(current)
	}

	/// Legacy clear retires only the compatibility owner, never the whole map.
	func clear(reason: String) {
		guard let current = pending else { return }
		_ = clearIf(owner: current, reason: reason)
	}

	@discardableResult
	func clearIf(owner expected: BSPendingJob, reason: String) -> Bool {
		lock.lock(); defer { lock.unlock() }
		guard let current = _jobs[expected.transferID],
			current.url == expected.url, current.signingUUID == expected.signingUUID else { return false }
		return _clear(current)
	}

	@discardableResult
	func clearIf(jobUUID: String, bundleID: String?) -> Bool {
		lock.lock(); defer { lock.unlock() }
		let matches = _jobs.values.filter { pending in
			if let signing = pending.signingUUID { return signing == jobUUID }
			guard let bundleID, !bundleID.isEmpty else { return false }
			return pending.bundleID == bundleID
		}
		// Legacy bundle-only callers cannot distinguish concurrent installs of
		// the same app. Preserve both records rather than guess an owner.
		guard matches.count == 1, let current = matches.first else { return false }
		return _clear(current)
	}

	/// Called with the lock held. Commit removal before deleting any package;
	/// a failed write must preserve both the recovery record and its bytes.
	private func _clear(_ current: BSPendingJob) -> Bool {
		var jobs = _jobs
		jobs.removeValue(forKey: current.transferID)
		guard _save(jobs) else { return false }
		_jobs = jobs
		if let path = current.localPackagePath,
			!jobs.values.contains(where: { $0.localPackagePath == path }) {
			_removeStagedPackage(path)
		}
		_reconcileContinuationRequest()
		return true
	}

	// MARK: - Disk

	@discardableResult
	private func _save(_ jobs: [String: BSPendingJob]) -> Bool {
		do {
			guard jobs.values.allSatisfy({ BSPendingJob.validCustomization(options: $0.signingOptions, iconData: $0.signingIconData) }) else { return false }
			let data = try JSONEncoder().encode(jobs)
			guard data.count <= BSPendingJob.maximumJournalBytes else { return false }
			// An empty dictionary is a durable tombstone; unlinking the file
			// could resurrect an old UserDefaults journal after a failed clear.
			try data.write(to: fileURL, options: .atomic)
			defaults.removeObject(forKey: Self.legacyKey)
			return true
		} catch {
			Self.log.error("background: failed to persist job journal: \(error.localizedDescription, privacy: .public)")
			return false
		}
	}

	private func _removeStagedPackage(_ path: String?) {
		guard let path, let url = Self.validStagedURL(path, allowLegacy: true) else { return }
		try? FileManager.default.removeItem(at: url)
	}

	static func validStagedURL(_ path: String, allowLegacy: Bool = false) -> URL? {
		let fileManager = FileManager.default
		let candidate = URL(fileURLWithPath: path).standardizedFileURL
		let roots = [DownloadManager.stagingDirectory] + (allowLegacy ? [DownloadManager.legacyStagingDirectory] : [])
		for root in roots {
			let canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL
			let canonicalCandidate = candidate.resolvingSymlinksInPath().standardizedFileURL
			let prefix = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"
			guard canonicalCandidate.path.hasPrefix(prefix),
				!candidate.lastPathComponent.isEmpty,
				candidate.lastPathComponent != ".",
				candidate.lastPathComponent != ".." else { continue }
			// Reject symbolic links in every existing path component below the
			// trusted root; resolving only the final URL is not a safe delete guard.
			var parent = root.standardizedFileURL
			let relative = candidate.path.replacingOccurrences(of: root.standardizedFileURL.path + "/", with: "")
			guard relative != candidate.path else { continue }
			var linked = false
			for part in relative.split(separator: "/") {
				parent.appendPathComponent(String(part))
				if let attrs = try? fileManager.attributesOfItem(atPath: parent.path),
				   (attrs[.type] as? FileAttributeType) == .typeSymbolicLink { linked = true; break }
			}
			if !linked { return candidate }
		}
		return nil
	}

	private func _reconcileContinuationRequest() {
		// Both submit and cancel must share the MainActor scheduler owner. Doing
		// either directly from this journal queue leaves a check-then-cancel race
		// where a newer owner's request can be withdrawn after it was submitted.
		Task { @MainActor in BSBackgroundTasks.shared.reconcileJobContinuation() }
	}

	private func _load() -> [String: BSPendingJob] {
		if FileManager.default.fileExists(atPath: fileURL.path) {
			guard let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size]) as? NSNumber,
				size.intValue <= BSPendingJob.maximumJournalBytes,
				let data = try? Data(contentsOf: fileURL) else { return [:] }
			if let jobs = try? JSONDecoder().decode([String: BSPendingJob].self, from: data),
				jobs.allSatisfy({ $0.key == $0.value.transferID && BSPendingJob.validCustomization(options: $0.value.signingOptions, iconData: $0.value.signingIconData) }) {
				return jobs
			}
			if let pending = try? JSONDecoder().decode(BSPendingJob.self, from: data),
				BSPendingJob.validCustomization(options: pending.signingOptions, iconData: pending.signingIconData) {
				let jobs = [pending.transferID: pending]
				_ = _save(jobs)
				return jobs
			}
			// An existing file is authoritative, including a tombstone. Never
			// substitute a stale defaults owner for an unreadable file.
			return [:]
		}
		if let data = defaults.data(forKey: Self.legacyKey), data.count <= BSPendingJob.maximumJournalBytes,
			let pending = try? JSONDecoder().decode(BSPendingJob.self, from: data),
			BSPendingJob.validCustomization(options: pending.signingOptions, iconData: pending.signingIconData) {
			let jobs = [pending.transferID: pending]
			_ = _save(jobs)
			return jobs
		}
		return [:]
	}
}

@MainActor
final class BSBackgroundTasks {
	static let shared = BSBackgroundTasks()

	private static let log = Logger(subsystem: "app.batsign.ios", category: "background")

	/// The identifier this app registers for continued work.
	///
	/// `nonisolated` because the journal needs it to withdraw a request, and the
	/// journal is reached from the transfer's own queue.
	nonisolated static var jobIdentifier: String {
		"\(Bundle.main.bundleIdentifier ?? "app.batsign.ios").job"
	}

	/// How many times an interrupted job is picked up before it is left alone.
	/// A job interrupted twice is either beyond what a retry can fix or is being
	/// interrupted by something a third attempt would only be fighting.
	private let maximumAttempts = 2
	private var isResuming = false
	private var inFlightRecoveryIDs: Set<String> = []

	/// BGProcessingTask expiration runs on a system queue while the handler is
	/// suspended on the main actor. Keep expiration and completion in one lock so
	/// the handler cannot report success after the system has expired the task.
	private final class ProcessingCompletion: @unchecked Sendable {
		private let lock = NSLock()
		private var task: BGProcessingTask?
		private var expired = false

		init(_ task: BGProcessingTask) {
			self.task = task
		}

		var isExpired: Bool {
			lock.lock(); defer { lock.unlock() }
			return expired
		}

		func expire() {
			lock.lock()
			expired = true
			let task = self.task
			self.task = nil
			lock.unlock()

			task?.setTaskCompleted(success: false)
		}

		func complete(success: Bool) {
			lock.lock()
			let task = self.task
			self.task = nil
			let finalSuccess = success && !expired
			lock.unlock()

			task?.setTaskCompleted(success: finalSuccess)
		}
	}

	// MARK: - Registration

	/// Register the handlers. Must run before launch finishes.
	static func register() {
		// A registration failure means the identifier in the plist does not
		// match what the scheduler was asked for — the task is then silently
		// dropped, or the app is killed when iOS launches it unregistered.
		// The returned Bool is the only place that failure is visible.
		let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: jobIdentifier, using: nil) { task in
			guard let task = task as? BGProcessingTask else {
				task.setTaskCompleted(success: false)
				return
			}
			Task { @MainActor in await shared._handleContinuation(task) }
		}

		if registered {
			log.notice("background: processing handler registered")
		} else {
			log.error("background: processing handler registration REFUSED — check \(jobIdentifier, privacy: .public) against BGTaskSchedulerPermittedIdentifiers")
		}
	}

	// MARK: - Asking the system to let us finish

	/// Ask for the chance to finish the job that is running.
	///
	/// Submitted when work starts and cancelled when it is over, so the request
	/// on file always describes work that is genuinely outstanding. No power
	/// requirement — a user waiting on an install may well be on battery — and a
	/// network requirement only while the package has not arrived.
	func scheduleJobContinuation() {
		reconcileJobContinuation()
	}

	/// Single serialized owner for the operating-system request. Always re-read
	/// journal state on the MainActor immediately before either submit or cancel.
	func reconcileJobContinuation() {
		let jobs = BSJobJournal.shared.pendingJobs.values
		guard !jobs.isEmpty else {
			BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.jobIdentifier)
			return
		}

		let request = BGProcessingTaskRequest(identifier: Self.jobIdentifier)
		request.requiresNetworkConnectivity = jobs.contains(where: { $0.needsNetwork })
		request.requiresExternalPower = false
		// Long enough that the system does not read it as an immediate
		// resubmission of the request already on file, short enough that a job
		// killed at 2% is not waiting an hour to be picked up.
		request.earliestBeginDate = Date(timeIntervalSinceNow: 60)

		do {
			try BGTaskScheduler.shared.submit(request)
			Self.log.notice("background: asked the system to let us finish the job")
		} catch {
			// Refused for the ordinary reasons: a newer request is already on
			// file, or background refresh is off for this app in Settings.
			// Neither is a reason to stop the job running right now — they only
			// cost the recovery *after* a kill — so this is reported, not
			// treated as a failure.
			Self.log.notice("background: continuation request declined — \(error.localizedDescription, privacy: .public)")
		}
	}

	func cancelJobContinuation() {
		reconcileJobContinuation()
	}

	// MARK: - Waking up

	/// The system has woken the app to finish what it was doing.
	private func _handleContinuation(_ task: BGProcessingTask) async {
		let completion = ProcessingCompletion(task)
		task.expirationHandler = { completion.expire() }

		guard !BSJobJournal.shared.pendingJobs.isEmpty else {
			Self.log.notice("background: woken with nothing to finish")
			completion.complete(success: true)
			return
		}
		// Re-arm only if the journal still has work; a concurrent clear must
		// not recreate a stale request.
		scheduleJobContinuation()

		Self.log.notice("background: woken to finish interrupted jobs")

		// Whether anything was running when we arrived. `resume` starts the work
		// asynchronously — a staged package is handed to the importer and a
		// transfer is started, both of which take a moment to take their holds —
		// so the wait below cannot be "while something is holding": at this
		// instant nothing is, and the loop would exit before the job it was
		// woken for had begun, reporting success for work that never ran.
		let wasHolding = BSJobKeepAlive.shared.isHolding

		await resume(reason: "woken by the system")

		// Give the resumed job a moment to take its holds. Then the job is not
		// this task's to run to completion: signing and the install hand-off
		// take their own holds, and the process is kept up by them. This waits
		// for the work rather than assuming it, because a task that reports
		// completion while the job is still running is a task the system is free
		// to take away from underneath it.
		var sawHold = wasHolding
		for _ in 0..<20 {
			if BSJobKeepAlive.shared.isHolding { sawHold = true; break }
			if completion.isExpired { break }
			try? await Task.sleep(nanoseconds: 250_000_000)
		}

		if sawHold {
			while !completion.isExpired, BSJobKeepAlive.shared.isHolding {
				try? await Task.sleep(nanoseconds: 1_000_000_000)
			}
		}

		let stillHasPendingWork = !BSJobJournal.shared.pendingJobs.isEmpty
		completion.complete(success: !stillHasPendingWork && !completion.isExpired)
	}

	// MARK: - Recovery

	/// Pick up whatever the last run left behind.
	///
	/// Called once at launch. Anything in the journal at this point belongs to a
	/// process that is no longer running: this one has not written anything yet,
	/// because `record` is only called when a transfer starts. That is the whole
	/// test — no process identifier, no timestamps to compare, just the fact
	/// that the journal is written before work starts and cleared when it ends.
	func recoverInterruptedJob() {
		guard !BSJobJournal.shared.pendingJobs.isEmpty else { return }
		Task { @MainActor in await resume(reason: "picked up at launch") }
	}

	/// Serialize adoption across suspension points and dispatch a stable snapshot.
	/// Work added during adoption belongs to the next recovery pass.
	private func resume(reason: String) async {
		guard !isResuming else { return }
		isResuming = true
		defer { isResuming = false }
		let snapshots = BSJobJournal.shared.pendingJobs.sorted { $0.key < $1.key }.map(\.value)
		await DownloadManager.shared.adoptRunningTransfers()
		for snapshot in snapshots {
			guard let current = BSJobJournal.shared.pending(transferID: snapshot.transferID),
				current.url == snapshot.url, current.signingUUID == snapshot.signingUUID,
				!inFlightRecoveryIDs.contains(current.transferID) else { continue }

			// A live transfer owns both its bytes and any import already underway.
			// URL equality alone cannot distinguish two installs of the same package.
			if let live = DownloadManager.shared.downloads.first(where: {
				$0.id == current.transferID && $0.url.absoluteString == current.url
			}) {
				LiveStatus.begin(
					appID: live.liveID, appName: live.cardName, detail: "Resuming…",
					bundleID: live.bundleID, mode: CompressionMode.stored.label
				)
				continue
			}
			if let uuid = current.signingUUID, AutoSignManager.shared.isBusy(uuid) { continue }
			guard current.attempts < maximumAttempts else {
				let name = current.name ?? (URL(string: current.url)?.lastPathComponent ?? "Download")
				if BSJobJournal.shared.clearIf(owner: current, reason: "too many interruptions") {
					AutoSignManager.shared.announceDownloadFailed(
						name: name, identifier: current.bundleID ?? current.transferID,
						message: "BatSign tried to finish this download several times after interruptions and removed it. Download it again from the source."
					)
				}
				continue
			}
			guard let pending = BSJobJournal.shared.noteAttempt(
				expectedTransferID: current.transferID, expectedSigningUUID: current.signingUUID
			) else { continue }
			_resume(pending, reason: reason)
		}
		reconcileJobContinuation()
	}

	private func _resume(_ pending: BSPendingJob, reason: String) {

		// A signing job with no transfer behind it — a renewal, a re-sign, an
		// install the user asked for from a notification. There is no package to
		// find and nothing to fetch: the Library record it names is the whole of
		// the job.
		if let uuid = pending.signingUUID, pending.localPackagePath == nil {
			Self.log.notice("background: \(reason, privacy: .public) — re-signing what was interrupted")
			AutoSignManager.shared.recoverSigning(uuid: uuid, name: pending.name, options: pending.signingOptions, iconData: pending.signingIconData)
			return
		}

		if let path = _stagedPackagePath(for: pending) {
			Self.log.notice("background: \(reason, privacy: .public) — signing the staged package")
			// The transfer's id goes with it so a successful import can retire
			// the journal record it belongs to — without it, every launch
			// re-imported the same package until the attempts cap threw it away.
			let package = URL(fileURLWithPath: path)
			let name = pending.name ?? package.lastPathComponent
			let identifier = pending.bundleID ?? pending.transferID
			LiveStatus.begin(
				appID: identifier,
				appName: name,
				detail: "Preparing the package",
				bundleID: pending.bundleID,
				mode: CompressionMode.stored.label
			)
			inFlightRecoveryIDs.insert(pending.transferID)
			BSCore.handlePackageFile(package, transferID: pending.transferID) { error in
				defer { self.inFlightRecoveryIDs.remove(pending.transferID) }
				if let error {
					BSJobJournal.shared.clearIf(owner: pending, reason: "staged import failed")
					LiveStatus.finish(
						success: false,
						appName: name,
						detail: error.localizedDescription,
						appID: identifier
					)
					AutoSignManager.shared.announceDownloadFailed(
						name: name,
						identifier: identifier,
						message: error.localizedDescription
					)
					return
				}

				AutoSignManager.shared.announceDownloadFinished(name: name)
				LiveStatus.update(
					phase: .signing,
					appName: name,
					progress: 0,
					detail: "Signing and installing",
					progressKnown: false,
					force: true,
					appID: identifier,
					mode: CompressionMode.stored.label
				)
			}
			return
		}

		guard let url = URL(string: pending.url) else {
			BSJobJournal.shared.clearIf(owner: pending, reason: "unreadable url")
			return
		}

		Self.log.notice("background: \(reason, privacy: .public) — fetching the package again")
		_ = DownloadManager.shared.startDownload(
			from: url,
			id: pending.transferID,
			bundleID: pending.bundleID,
			displayName: pending.name,
			signingOptions: pending.signingOptions,
			signingIconData: pending.signingIconData,
			artworkURL: pending.artworkURL
		)
	}

	/// Where this job's staged package is now, moving it into the current
	/// staging directory if it was left in the old one.
	///
	/// The staging directory moved out of `temporaryDirectory` — which the app
	/// empties on launch — into Application Support. A job interrupted across
	/// that upgrade has its package at the old path, and the difference between
	/// finding it and not is a whole download.
	private func _stagedPackagePath(for pending: BSPendingJob) -> String? {
		if let path = pending.localPackagePath,
		   let staged = BSJobJournal.validStagedURL(path),
		   FileManager.default.fileExists(atPath: staged.path) {
			return staged.path
		}

		guard let path = pending.localPackagePath else { return nil }
		let legacyDirectory = DownloadManager.legacyStagingDirectory.standardizedFileURL
		let legacy = legacyDirectory.appendingPathComponent((path as NSString).lastPathComponent)
		guard let safeLegacy = BSJobJournal.validStagedURL(legacy.path, allowLegacy: true),
			FileManager.default.fileExists(atPath: safeLegacy.path) else { return nil }

		let destinationDirectory = DownloadManager.stagingDirectory
		do {
			try FileManager.default.createDirectoryIfNeeded(at: destinationDirectory)
			let destination = destinationDirectory.appendingPathComponent(safeLegacy.lastPathComponent)
			guard BSJobJournal.validStagedURL(destination.path) != nil,
				!FileManager.default.fileExists(atPath: destination.path) else {
				Self.log.error("background: refusing legacy staged package migration because the destination already exists")
				return nil
			}
			try FileManager.default.moveItem(at: safeLegacy, to: destination)
			Self.log.notice("background: moved a staged package out of the launch-cleared directory")
			return destination.path
		} catch {
			Self.log.error("background: couldn't rescue the staged package — \(error.localizedDescription, privacy: .public)")
			return nil
		}
	}
}
