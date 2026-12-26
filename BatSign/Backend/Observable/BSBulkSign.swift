//
//  BSBulkSign.swift
//  BatSign
//
//  Signing several apps as one job.
//
//  Signing is serial by nature — one app at a time, minutes each — and every
//  hard part of doing it in the background already exists and already works:
//  the keep-alive that stops a job dying when the app leaves the screen, the
//  journal that picks a killed job back up, the live card on the island and the
//  Lock Screen, the install hand-off, the outcome popups. What did not exist is
//  a way for a person to say "these eight, please" — and a source's app is not
//  in the Library yet when they say it, so nothing could queue it.
//
//  This is that front half:
//
//    • `sign` takes apps that are already in the Library and queues them.
//    • `downloadAndSign` takes apps from a source, fetches their packages one
//      at a time, and hands each one to the signing queue the moment it lands.
//
//  One transfer at a time is deliberate. The island shows one card; eight
//  transfers racing each other would fight over it, the radio, and the disk,
//  and the run would report whichever app happened to be finishing rather than
//  the one the person is watching. Sequentially, each app gets the card in
//  turn — and the app after it starts downloading while this one signs.
//
//  Progress is read from the queue rather than kept alongside it. A job that
//  ends tells the run so; the run counts its own rows. There is one source of
//  truth about whether an app was signed, and it is the pipeline that signed it.
//
//  A run is also a promise about *state*, and that promise survives the
//  process. The run is written to disk on every change — next to the job
//  journal, in UserDefaults — and read back at the next launch: a kill in the
//  middle of eight apps used to take the strip, the counts, and every row's
//  place with it, and the relaunch had nothing to settle against. Restored
//  rows are reconciled against what is actually still alive — the queue, the
//  journal, the transfer list — and whatever cannot be revived is settled
//  there and then, because a row that never settles is a run that never ends,
//  and a run that never ends refuses every run after it.
//

import Foundation
import Combine
import OSLog
import UIKit

// MARK: - The run, as the queue sees it

extension AutoSignManager {
	/// One app's place in a multi-sign run.
	///
	/// Carried on the job, so the card an app produces knows it is one of
	/// several without asking anybody — the same app can be signed on its own
	/// afterwards and the two jobs must not be confused for each other.
	struct Batch: Identifiable, Equatable, Sendable {
		/// The run itself. Every job of one run shares it.
		let id: String
		/// What the user asked for, in the words of the button they pressed.
		let title: String
		let total: Int
		/// This app's place in the run, 1-based.
		let index: Int
		/// The run's own row for this app, so a completion settles the right one.
		let itemID: String

		var position: String { "\(index) of \(total)" }

		/// How many apps of the run are behind this one. This is what the card
		/// shows as the island's "+5 more".
		var remaining: Int { max(total - index, 0) }
	}
}

// MARK: - The run

/// A run of apps signed one after another, as one thing the user asked for.
@MainActor
final class BSBulkSign: ObservableObject {
	static let shared = BSBulkSign()

	private static let log = Logger(subsystem: "app.batsign.ios", category: "bulk")

	/// Where the run is kept between launches.
	///
	/// In UserDefaults, beside the job journal's old home (`BatSign.pendingJob`)
	/// and the pending tray's (`BatSign.pendingSign.items`): the run is the same
	/// kind of promise those two already keep — "the work the person asked for
	/// is still theirs when they come back" — and it is written on every change
	/// so a kill leaves the newest state rather than the oldest.
	private static let _persistKey = "BatSign.bulkRun"
	private static var _fileURL: URL {
		FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
			.appendingPathComponent("bulk-sign-run.json")
	}

	private static func _save(_ run: Run?) -> Bool {
		if let run, !run.items.allSatisfy({ $0.customization?.isValid != false }) { return false }
		guard let data = try? JSONEncoder().encode(run), data.count <= BSPendingJob.maximumJournalBytes else { return false }
		do {
			try FileManager.default.createDirectory(at: _fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
			try data.write(to: _fileURL, options: .atomic)
			UserDefaults.standard.removeObject(forKey: _persistKey)
			return true
		} catch {
			log.error("bulk: could not persist signing choices: \(error.localizedDescription, privacy: .public)")
			return false
		}
	}

	// MARK: Model

	enum Stage: String, Equatable, Codable {
		/// Picked, not started. A source app waiting its turn to be fetched.
		case waiting
		/// Its package is being fetched.
		case downloading
		/// Signed or being signed by the queue.
		case signing
		/// The app was already on the queue when this run asked for it, so the
		/// run waits on *that* job rather than enqueuing a second one. Not
		/// settled: the row is finished the moment the job it is waiting for
		/// reports, one way or the other. Marking it settled on the spot was
		/// the false progress that made a run look over while four of its apps
		/// had never been touched.
		case handedOff
		case done
		case failed

		var isSettled: Bool { self == .done || self == .failed }
	}

	struct Item: Identifiable, Equatable, Codable {
		let id: String
		let name: String
		var stage: Stage = .waiting
		/// Why it did not land, when it did not.
		var reason: String?
		/// The transfer that will produce this app's package. Source apps only.
		var transferID: String?
		var downloadURL: URL?
		var provenance: SourceAppProvenance?
		/// The Library row this app signs, once it has one: the uuid every
		/// completion path can be matched on. Source apps gain it when their
		/// package lands and the queue takes the job; Library apps have it from
		/// the start. This is what lets a job with no batch of its own — a
		/// hand-off to work that was already running, or a job the journal
		/// recovered after a kill — still settle the row it belongs to.
		var appUUID: String?
		/// The bundle id, when it is known. Kept so a restored run can be
		/// re-declared to the island under the names its cards answer to.
		var identifier: String?
		/// Per-import choices survive both the tray and a restored bulk run.
		var customization: BSPendingSign.Item?

		/// What the run's strip says for this row.
		var note: String {
			switch stage {
			case .waiting: return "Waiting"
			case .downloading: return "Downloading"
			case .signing: return "Signing"
			case .handedOff: return "Waiting on the job already signing it"
			case .done: return "Signed"
			case .failed: return reason ?? "Could not be signed"
			}
		}
	}

	struct Run: Equatable, Codable {
		let id: String
		let title: String
		var items: [Item]
		var isCancelled = false

		var total: Int { items.count }
		var signed: Int { items.filter { $0.stage == .done }.count }
		var failed: Int { items.filter { $0.stage == .failed }.count }
		var settled: Int { signed + failed }
		var isOver: Bool { settled >= total }
		var progress: Double { total == 0 ? 1 : Double(settled) / Double(total) }
		/// Where the run is, for the strip's own line.
		var position: String { "\(min(settled + 1, total)) of \(total)" }
		var current: Item? { items.first { !$0.stage.isSettled } }
	}

	/// The provenance of a source app, as it is written to disk.
	///
	/// A mirror rather than a conformance: `SourceAppProvenance` belongs to the
	/// storage layer, and the run's persistence must not reach into it to add
	/// `Codable`. Every field is carried; nothing about a restored download is
	/// worse than about the one that was interrupted.
	///
	/// `fileprivate`, not `private`: it is built inside this type and read
	/// back from `extension BSBulkSign.Item` at the bottom of the file, which
	/// is a different declaration's scope — `private` here would not reach it.
	fileprivate struct ProvenanceSnapshot: Codable {
		let sourceRepositoryURL: URL
		let sourceRepositoryIdentifier: String?
		let sourceRepositoryName: String?
		let sourceAppIdentifier: String
		let sourceAppName: String?
		let sourceAppVersion: String?
		let sourceAppVersionDate: Date?
		let sourceAppDownloadURL: URL?

		init(_ provenance: SourceAppProvenance) {
			sourceRepositoryURL = provenance.sourceRepositoryURL
			sourceRepositoryIdentifier = provenance.sourceRepositoryIdentifier
			sourceRepositoryName = provenance.sourceRepositoryName
			sourceAppIdentifier = provenance.sourceAppIdentifier
			sourceAppName = provenance.sourceAppName
			sourceAppVersion = provenance.sourceAppVersion
			sourceAppVersionDate = provenance.sourceAppVersionDate
			sourceAppDownloadURL = provenance.sourceAppDownloadURL
		}

		var provenance: SourceAppProvenance {
			SourceAppProvenance(
				sourceRepositoryURL: sourceRepositoryURL,
				sourceRepositoryIdentifier: sourceRepositoryIdentifier,
				sourceRepositoryName: sourceRepositoryName,
				sourceAppIdentifier: sourceAppIdentifier,
				sourceAppName: sourceAppName,
				sourceAppVersion: sourceAppVersion,
				sourceAppVersionDate: sourceAppVersionDate,
				sourceAppDownloadURL: sourceAppDownloadURL
			)
		}
	}

	// MARK: State

	/// The run being worked on, or the last one when it ended with something to
	/// say. Nil when there is nothing to show.
	///
	/// Never cleared by the work itself. A run whose rows have all answered is
	/// *over*, and it stays on screen as the report it now is — the strip with
	/// its counts and its Done button — until the person reads it and presses
	/// Done (`dismiss`) or the work was stopped (`cancel`). The old shortcut
	/// that nil'd a clean run the instant its last row settled is what "the
	/// progress disappears the moment the first app installs" was: the run was
	/// gone before anyone could see what it had done.
	@Published private(set) var run: Run?

	/// Imports the run is waiting for, by the transfer that will produce them.
	private var _pending: [String: (runID: String, itemID: String)] = [:]
	/// One continuation per pending transfer: the pump sleeps on the hand-off
	/// instead of polling for it, and wakes the instant the import claims the
	/// package or the transfer dies. A 400 ms poll loop was the old design —
	/// it cost a wake-up a beat for no reason and, worse, it could sleep past
	/// a claim and sit a whole extra cycle on news that had already landed.
	private var _waiters: [String: CheckedContinuation<Void, Never>] = [:]
	private var _pump: Task<Void, Never>?
	/// The run whose completion popup has already been said, so a run that
	/// settles twice — the last job reporting after a cancel — does not earn a
	/// second aggregate alert.
	private var _announcedRunID: String?

	private init() {
		// The persisted run, if the last process died with one on disk. Only
		// the hand-off map is built here: the reconcile below asks the queue,
		// the journal, and the transfer list, and this init can be the very
		// thing those calls lead back through — so the rest of the restore is
		// a task on the main actor, one turn later, when `shared` is fully
		// itself.
		//
		// The map comes first on purpose: a package that lands before the
		// reconcile runs still finds its claim here, and the run still gets
		// the job it was waiting for.
		guard let restored = Self._readPersisted() else { return }
		for item in restored.items where item.stage == .downloading {
			guard let transferID = item.transferID else { continue }
			_pending[transferID] = (runID: restored.id, itemID: item.id)
		}
		run = restored
		let runID = restored.id
		Task { @MainActor in
			BSBulkSign.shared._finishRestore(runID: runID)
		}
	}

	// MARK: Starting a run

	/// Sign apps that are already in the Library, one after another.
	///
	/// Forced, and not gated on the automatic-signing preference: this is work
	/// somebody asked for by name, and a preference about automatic work has no
	/// say in it. Same rule a clone follows.
	@discardableResult
	func sign(_ apps: [any AppInfoPresentable], title: String? = nil, customizations: [String: BSPendingSign.Item] = [:]) -> Int {
		// One run at a time. Starting a second run would orphan the first
		// run's pump and its waiters — the exact leak the continuation
		// hand-off exists to prevent. Whoever asked second waits their turn.
		guard !isRunning else {
			Self.log.notice("bulk: a run is already in progress — refusing to start a second")
			return 0
		}

		// Dedupe, in the run rather than in the screens that ask for one.
		// The Library lists a Signed record and the Imported record it was
		// built from as two rows, and a person ticking both has asked for one
		// app twice: two jobs, two installs, two cards, and a run whose total
		// counts an app that only exists once. The key is the bundle id when
		// the row has one and the uuid when it does not, the earlier row keeps
		// its place, and the Signed one wins when both are offered — the
		// signed record is the one whose files install.
		var order: [String] = []
		var byKey: [String: any AppInfoPresentable] = [:]
		for app in apps {
			guard app.uuid != nil else { continue }
			let customized = customizations[app.uuid!]?.hasCustomization == true
			let key = customized ? "custom:" + app.uuid! : ((app.identifier?.isEmpty == false) ? app.identifier! : app.uuid!)
			if let existing = byKey[key] {
				if !existing.isSigned, app.isSigned { byKey[key] = app }
				continue
			}
			byKey[key] = app
			order.append(key)
		}
		let chosen = order.compactMap { byKey[$0] }
		guard !chosen.isEmpty else { return 0 }
		let droppedDuplicates = apps.count { $0.uuid != nil } - chosen.count
		if droppedDuplicates > 0 {
			Self.log.notice(
				"bulk: dropped \(droppedDuplicates, privacy: .public) duplicate row(s) — the same app was picked more than once"
			)
		}

		var fresh = Run(
			id: UUID().uuidString,
			title: title ?? Self._title(for: chosen.count),
			items: chosen.map {
				Item(id: $0.uuid ?? UUID().uuidString, name: $0.name ?? "App", appUUID: $0.uuid, identifier: $0.identifier, customization: customizations[$0.uuid ?? ""])
			}
		)

		// Persist before the tray releases its only copy of per-import choices.
		guard Self._save(fresh) else { return 0 }

		// One run, one card. The island is told every name the run will
		// address its apps by, before the first of them starts, so the card it
		// puts up is retargeted from app to app instead of being ended and
		// asked for again — which is a blink on the island per app, and a
		// start request per app against a budget that runs out part-way.
		LiveStatus.declareRun(names: chosen.compactMap { $0.identifier })

		var queued = 0
		var handedOff = 0
		for (offset, app) in chosen.enumerated() {
			guard let uuid = app.uuid else { continue }

			// Already on the queue, or in the signer right now. It will be
			// signed — just not by a job this run starts, so this run waits
			// for that job instead of pretending the app is finished. The row
			// settles when the queue reports the job, batch or no batch.
			let customization = fresh.items[offset].customization
			if AutoSignManager.shared.isBusy(uuid) {
				if customization?.hasCustomization == true {
					fresh.items[offset].stage = .failed
					fresh.items[offset].reason = "Another signing request owns this app. Try again when it finishes."
					continue
				}
				fresh.items[offset].stage = .handedOff
				handedOff += 1
				continue
			}

			let batch = AutoSignManager.Batch(
				id: fresh.id,
				title: fresh.title,
				total: fresh.items.count,
				index: offset + 1,
				itemID: fresh.items[offset].id
			)

			if AutoSignManager.shared.enqueue(app: app, reason: customization?.updateContext == nil ? .autoSign : .autoUpdate, options: customization?.options, iconData: customization?.iconData, force: true, batch: batch, updateContext: customization?.updateContext) {
				fresh.items[offset].stage = .signing
				queued += 1
			} else {
				fresh.items[offset].stage = .failed
				fresh.items[offset].reason = "It could not be queued for signing"
			}
		}

		// The run is taken only when there is something in it to wait for.
		// Rows refused outright are failures with no job behind them, and
		// those belong on a strip the person can read — never on a run that
		// would wait for jobs that were never created.
		guard queued > 0 || handedOff > 0 else {
			if fresh.items.contains(where: { $0.stage == .failed }) {
				run = fresh
				_announcedRunID = nil
				_persist()
			}
			return 0
		}

		_announcedRunID = nil
		run = fresh
		_persist()
		Self.log.notice(
			"bulk: run started — \(fresh.title, privacy: .public) (\(queued, privacy: .public) from the Library, \(handedOff, privacy: .public) handed to work already running)"
		)
		return queued + handedOff
	}

	/// Fetch apps from a source and sign each one as its package lands.
	///
	/// The whole point of the run in one call: a source app is not in the Library
	/// yet, and the queue can only sign what is. Each package is fetched, and the
	/// import that follows is claimed by this run and handed straight to the
	/// queue — no second tap, no "now sign it" step in between.
	@discardableResult
	func downloadAndSign(_ items: [BSAppItem], title: String? = nil) -> Int {
		// One run at a time; same rule as `sign`.
		guard !isRunning else {
			Self.log.notice("bulk: a run is already in progress — refusing to start a second")
			return 0
		}
		// The same source app can be picked twice in one run — the same transfer
		// id is the same fetch, and a duplicate row would import and sign the
		// package twice. Dedupe on the transfer id, falling back to the URL
		// when the source named none.
		var seenTransfers = Set<String>()
		var droppedDuplicates = 0
		let rows = items.compactMap { item -> Item? in
			guard let url = item.app.currentDownloadUrl else { return nil }
			let transferID = item.app.currentUniqueId
			let key = transferID.isEmpty ? url.absoluteString : transferID
			guard seenTransfers.insert(key).inserted else {
				droppedDuplicates += 1
				return nil
			}
			return Item(
				id: item.id,
				name: item.app.currentName,
				transferID: transferID,
				downloadURL: url,
				provenance: SourceAppProvenance(
					sourceURL: item.sourceURL,
					repository: item.source,
					app: item.app
				)
			)
		}
		if droppedDuplicates > 0 {
			Self.log.notice(
				"bulk: dropped \(droppedDuplicates, privacy: .public) duplicate row(s) — the same app was picked more than once"
			)
		}
		guard !rows.isEmpty else { return 0 }

		_announcedRunID = nil
		run = Run(
			id: UUID().uuidString,
			title: title ?? Self._title(for: rows.count),
			items: rows
		)
		_persist()

		// A source app is addressed by its transfer until its package lands,
		// and by its bundle id after that. Both names belong to the run; the
		// transfer ids are known now and the bundle ids are registered by the
		// queue as each app starts.
		LiveStatus.declareRun(names: rows.compactMap(\.transferID))

		Self.log.notice(
			"bulk: run started — \(rows.count, privacy: .public) from a source, one transfer at a time"
		)
		_startPump()
		return rows.count
	}

	// MARK: The hand-off in

	/// Whether a run is waiting for this transfer's package.
	///
	/// Asked *before* the arriving-app tray, because the two can want the same
	/// package at the same time: a run the person started by name, and a mode
	/// about arrivals nobody has confirmed yet. The run wins, and it has to win
	/// without consuming the claim — the claim is taken by the import itself.
	func isWaiting(for transferID: String) -> Bool {
		_pending[transferID] != nil
	}

	/// The import for a transfer that belongs to a run has landed.
	///
	/// Consumes the claim, so one transfer can only ever feed one job, and
	/// returns the app's place in the run for the queue to put on the card.
	///
	/// The guards come before the consuming. The old order removed the entry
	/// and woke the pump *first*, so a guard that then failed had already read
	/// the claim as taken: the pump woke into the good path — entry gone means
	/// "the import took it" — and walked on to the next app while the row it
	/// had just left sat at "Downloading" for as long as the app ran. Now the
	/// claim is only consumed once it is known to be ours, and every path
	/// still wakes its waiter: a claim the run cannot honour leaves the entry
	/// in place, and the pump reads that as the hand-off that never came and
	/// settles the row itself.
	func claim(transferID: String) -> (itemID: String, batch: AutoSignManager.Batch)? {
		guard let pending = _pending[transferID] else {
			_wake(transferID)
			return nil
		}
		guard let run, run.id == pending.runID else {
			// Left by a run that is no more; no pump is waiting on it.
			_pending.removeValue(forKey: transferID)
			_wake(transferID)
			return nil
		}
		guard let index = run.items.firstIndex(where: { $0.id == pending.itemID }) else {
			// The run is live and its pump owns this claim, but the row it
			// named is gone. The entry stays — the wake below is what lets the
			// pump see it and answer for the app it is holding.
			_wake(transferID)
			return nil
		}

		_pending.removeValue(forKey: transferID)
		_wake(transferID)
		_set(pending.itemID, stage: .signing)

		return (
			itemID: pending.itemID,
			batch: AutoSignManager.Batch(
				id: run.id,
				title: run.title,
				total: run.total,
				index: index + 1,
				itemID: pending.itemID
			)
		)
	}

	/// Commit the arriving transfer's choices before its journal is replaced by signing.
	func preserveCustomization(itemID: String, uuid: String, options: Options?, iconData: Data?, updateContext: UpdateSigningContext?) -> Bool {
		guard options != nil || iconData != nil || updateContext != nil else { return true }
		guard var next = run, let index = next.items.firstIndex(where: { $0.id == itemID }) else { return false }
		next.items[index].customization = BSPendingSign.Item(uuid: uuid, name: next.items[index].name, identifier: next.items[index].identifier, arrived: Date(), options: options, iconData: iconData, updateContext: updateContext)
		guard Self._save(next) else { return false }
		run = next
		return true
	}

	/// The transfer this run is waiting on has ended without its package
	/// claiming — it failed, was cancelled, or was dropped. Wake the pump so
	/// it can look at what actually happened instead of waiting out the poll.
	func noteTransferEnded(_ transferID: String) {
		_wake(transferID)
	}

	/// Resume and forget the waiter for a transfer, if one is asleep on it.
	private func _wake(_ transferID: String) {
		guard let waiter = _waiters.removeValue(forKey: transferID) else { return }
		waiter.resume()
	}

	/// Sleep until the transfer's package is claimed or the transfer ends.
	/// Returns false when the pump itself has been cancelled or the run is
	/// gone — the caller must re-check before going on.
	private func _awaitHandoff(transferID: String) async -> Bool {
		if _pending[transferID] == nil { return true }
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			_waiters[transferID] = continuation
			// The claim or the drop may have landed between the check above and
			// this registration; re-check so a fast hand-off never strands a
			// continuation nobody will ever resume.
			if _pending[transferID] == nil {
				_waiters.removeValue(forKey: transferID)
				continuation.resume()
			}
		}
		return !Task.isCancelled
	}

	/// An app of a run could not be queued after all. Say so, and keep the run
	/// moving: one app that will not sign is not the other seven's problem.
	func markFailed(_ itemID: String, reason: String) {
		_fail(itemID, reason: reason)
	}

	// MARK: The hand-off back

	/// One app of a run is over, from the queue that signed it.
	func noteFinished(batch: AutoSignManager.Batch, succeeded: Bool) {
		guard let current = run, current.id == batch.id else { return }
		// A row that has already answered does not answer twice: a late report
		// for a row a cancel already settled must not flip "Cancelled" into
		// "Signed" or the other way round.
		guard let item = current.items.first(where: { $0.id == batch.itemID }),
			  !item.stage.isSettled else { return }
		_set(batch.itemID, stage: succeeded ? .done : .failed, reason: nil, failedReason: "It could not be signed")
		_settleIfOver()
	}

	/// A job with no run of its own is over, and the run may still be waiting
	/// on it.
	///
	/// Two jobs carry no batch and both settle rows here: the job a run handed
	/// an app to because the queue was already working on it (`handedOff`), and
	/// the job the journal rebuilt after a kill, which is re-enqueued by the
	/// recovery without one until this file hands it its row back. The uuid is
	/// the Library row; the transfer id covers a source row that never learned
	/// a uuid before the process died.
	func noteJobFinished(uuid: String, succeeded: Bool) {
		guard var current = run else { return }
		guard let index = current.items.firstIndex(where: {
			$0.appUUID == uuid || $0.id == uuid || $0.transferID == uuid
		}) else { return }
		guard !current.items[index].stage.isSettled else { return }
		_set(
			current.items[index].id,
			stage: succeeded ? .done : .failed,
			reason: nil,
			failedReason: "It could not be signed"
		)
		_settleIfOver()
	}

	/// The row's own id for an app, under whichever name it is known.
	///
	/// For callers that need to fail a row with a reason of their own rather
	/// than the queue's: `markFailed` takes the row id, and an app interrupted
	/// by a process death arrives here as a uuid that may never have been
	/// written to its row.
	func itemID(forAnyOf uuid: String) -> String? {
		guard let current = run else { return nil }
		return current.items.first(where: {
			$0.appUUID == uuid || $0.id == uuid || $0.transferID == uuid
		})?.id
	}

	/// A job of this run has been appended to the queue.
	///
	/// The queue learns an app's uuid when it is handed the job — which for a
	/// source row is only at the claim, long after the run built its rows — so
	/// this is where the row is taught the name its completion will arrive
	/// under. Without it, a source app interrupted mid-sign has no uuid on its
	/// row and nothing to match the recovered job against.
	func noteJobAppended(batch: AutoSignManager.Batch, appUUID: String, identifier: String?) {
		guard var current = run, current.id == batch.id,
			  let index = current.items.firstIndex(where: { $0.id == batch.itemID })
		else { return }
		var changed = false
		if current.items[index].appUUID == nil {
			current.items[index].appUUID = appUUID
			changed = true
		}
		if current.items[index].identifier == nil, let identifier, !identifier.isEmpty {
			current.items[index].identifier = identifier
			changed = true
		}
		guard changed else { return }
		run = current
		_persist()
	}

	/// The run's row for this app, as a batch the queue can carry.
	///
	/// Asked by the journal's recovery, which re-signs an interrupted app
	/// without knowing it was ever one of eight: the row is found by uuid, and
	/// the batch it returns is what makes that job report back the way every
	/// other job of the run does. A row that was only waiting on that same job
	/// (`handedOff`) becomes a row of this run proper — the job it waited for
	/// *is* the run's job now.
	func batchForApp(uuid: String) -> AutoSignManager.Batch? {
		guard var current = run,
			  let index = current.items.firstIndex(where: { $0.appUUID == uuid || $0.id == uuid }),
			  !current.items[index].stage.isSettled
		else { return nil }

		if current.items[index].stage == .handedOff {
			_set(current.items[index].id, stage: .signing)
			guard let updated = run else { return nil }
			current = updated
		}

		return AutoSignManager.Batch(
			id: current.id,
			title: current.title,
			total: current.total,
			index: index + 1,
			itemID: current.items[index].id
		)
	}

	// MARK: Control

	/// Whether there is a run with work left in it.
	var isRunning: Bool {
		guard let run else { return false }
		return !run.isOver && !run.isCancelled
	}

	/// Stop the run.
	///
	/// The app being signed is left to finish — signing cannot be stopped
	/// halfway, and a half-written bundle in `Signed/` is worse than a finished
	/// one — and everything not started is dropped: the queued jobs from the
	/// queue, and the transfer in flight from the downloader.
	func cancel() {
		guard var current = run, !current.isOver else { return }
		current.isCancelled = true

		let dropped = AutoSignManager.shared.cancelQueued(batchID: current.id)
		_cancelInFlightTransfer()

		// Every row that no live job owns is settled here, and only those. The
		// one in the signer is not stopped and not reported as stopped — it
		// will finish, and the queue will say so — and neither is a row another
		// live job still answers for. A row whose job was dropped with the run
		// above has nothing left to wait for, and leaving it at "Signing" is
		// the strand that kept the run, and every run after it, alive forever.
		for index in current.items.indices where !current.items[index].stage.isSettled {
			if let uuid = current.items[index].appUUID, AutoSignManager.shared.isBusy(uuid) {
				continue
			}
			if current.items[index].stage == .signing, AutoSignManager.shared.currentJob?.appUUID == current.items[index].appUUID {
				continue
			}
			current.items[index].stage = .failed
			current.items[index].reason = "Cancelled"
		}

		self.run = current
		_persist()
		_pump?.cancel()
		_pump = nil
		for transferID in _pending.keys { _wake(transferID) }
		_pending.removeAll()
		LiveStatus.releaseRun()

		Self.log.notice(
			"bulk: run cancelled — \(dropped, privacy: .public) job(s) dropped"
		)

		// The report is owed the moment everything has actually answered. When
		// a job was left running, this is a no-op and the settle happens when
		// that job reports back.
		_settleIfOver()
	}

	/// Put the run's strip away. The work is not affected: this is the report
	/// being dismissed, not the run being stopped. The only thing that ever
	/// removes a finished run.
	func dismiss() {
		guard run?.isOver ?? false else { return }
		run = nil
		_persist()
	}

	/// Settle any row whose transfer this launch did not bring back.
	///
	/// Asked on the way back to the foreground. A restored run can be waiting
	/// on a transfer that the journal then refused to revive — too many
	/// interruptions, an unreadable url, a package that would not import — and
	/// none of those ends say anything to the run. The transfer list and the
	/// journal between them are the whole truth about whether the package can
	/// still arrive; when it cannot, the row is answered here rather than
	/// holding the run open for a download that is never coming.
	func reconcileTransfers() {
		guard var current = run, !current.isOver, !current.isCancelled else { return }

		var changed = false
		for index in current.items.indices where current.items[index].stage == .downloading {
			guard let transferID = current.items[index].transferID else {
				current.items[index].stage = .failed
				current.items[index].reason = "The download was interrupted"
				changed = true
				continue
			}
			let alive = DownloadManager.shared.downloads.contains { $0.id == transferID }
			let journalled = BSJobJournal.shared.pending?.transferID == transferID
			guard !alive, !journalled else { continue }
			_pending[transferID] = nil
			_wake(transferID)
			current.items[index].stage = .failed
			current.items[index].reason = "The download did not finish"
			changed = true
		}

		guard changed else { return }
		run = current
		_persist()
		_settleIfOver()
	}

	// MARK: - The download funnel

	private func _startPump() {
		_pump?.cancel()
		guard let runID = run?.id else { return }
		_pump = Task { [weak self] in
			await self?._pump(runID: runID)
		}
	}

	/// Feed the transfers, one at a time, until the run has nothing left to
	/// fetch.
	///
	/// Two jobs, in this order: follow whatever is already in flight — a
	/// transfer this pump started, or one a restored run re-registered — to
	/// its claim or its end, and only then start the next row that has not
	/// been fetched yet. The order is what keeps one transfer at a time a fact
	/// about the run rather than a fact about this loop's mood.
	private func _pump(runID: String) async {
		while !Task.isCancelled {
			guard let current = run, current.id == runID, !current.isCancelled, !current.isOver else { return }

			// Something is in flight and this run holds its claim: wait it out.
			if let waiting = current.items.first(where: {
				$0.stage == .downloading && ($0.transferID.map { _pending[$0] != nil } ?? false)
			}), let transferID = waiting.transferID {
				LiveStatus.noteRunCurrent(transferID)

				// Wait for the package to land — or for the transfer to go without
				// one. The claim removes the pending entry, so a wake with the entry
				// gone is the good path; a wake with it still there is the transfer
				// having ended, and the queue is fed by whichever it was.
				guard await _awaitHandoff(transferID: transferID) else { return }
				guard let live = run, live.id == runID, !live.isCancelled else { return }

				if _pending[transferID] != nil {
					_endUnclaimedHandoff(transferID: transferID, itemID: waiting.id)
				}
				continue
			}

			// Nothing in flight: start the next row that is still waiting.
			guard let index = current.items.firstIndex(where: { $0.stage == .waiting }) else {
				// And answer for any row left on "Downloading" with no claim to
				// wait for — a restored run can carry one if its reconcile never
				// ran, and a row nothing is waiting on is a row that can never
				// settle.
				if let stray = current.items.first(where: { $0.stage == .downloading }) {
					_fail(stray.id, reason: "The download did not finish")
					continue
				}
				return
			}

			let item = current.items[index]
			guard let url = item.downloadURL, let transferID = item.transferID else {
				_fail(item.id, reason: "This app has no package to download")
				continue
			}

			_set(item.id, stage: .downloading)
			_pending[transferID] = (runID: runID, itemID: item.id)

			// The card follows the run onto this app. It stays the card it
			// already is; what changes is which app of how many it is about.
			LiveStatus.noteRunCurrent(transferID)

			let download = DownloadManager.shared.startDownload(
				from: url,
				id: transferID,
				sourceProvenance: item.provenance
			)

			// Preserve run position without overwriting a fast transfer callback's
			// first measured value: startDownload resumes URLSession before returning.
			LiveStatus.update(
				phase: .downloading,
				appName: item.name,
				progress: download.transferProgress,
				detail: "\(index + 1) of \(current.total)",
				queued: max(current.total - index - 1, 0),
				progressKnown: download.expectedBytes > 0,
				force: true,
				appID: transferID,
				mode: CompressionMode.stored.label,
				runIndex: index + 1,
				runTotal: current.total
			)
		}
	}

	/// The transfer went without handing over a package. The row it belonged
	/// to is answered, and the claim it was waiting on is released.
	private func _endUnclaimedHandoff(transferID: String, itemID: String) {
		_pending[transferID] = nil
		if !DownloadManager.shared.downloads.contains(where: { $0.id == transferID }) {
			_fail(itemID, reason: "The download did not finish")
		} else {
			// The transfer record is still listed but the hand-off never came —
			// it ended without a package. Failing the row is the only honest
			// answer; leaving it at "Downloading" strands the run one short of
			// over for as long as the app runs.
			_fail(itemID, reason: "The download ended without a package")
		}
	}

	/// Stops the transfer the run is waiting on, if there is one.
	private func _cancelInFlightTransfer() {
		for (transferID, _) in _pending {
			if let download = DownloadManager.shared.downloads.first(where: { $0.id == transferID }) {
				DownloadManager.shared.cancelDownload(download)
			}
		}
	}

	// MARK: - Restoring a run

	/// Finish what the first line of the launch could not: reconcile the
	/// restored rows against what is still alive, and start anything that can
	/// still be started.
	///
	/// Every branch ends with the row either waiting on something real or
	/// settled, because the alternative — a row with nothing behind it — is a
	/// run that never ends and a queue that refuses every later request for as
	/// long as the app runs.
	private func _finishRestore(runID: String) {
		guard var current = run, current.id == runID, !current.isOver, !current.isCancelled else {
			// Over before the app went away: it is shown as the report it is,
			// and there is nothing to revive. Cancelled the same turn it was
			// restored: `cancel` already answered for every row it owned.
			return
		}

		var changed = false
		var needsPump = false

		for index in current.items.indices {
			switch current.items[index].stage {
			case .waiting:
				// The pump starts it again; a package that never began has
				// nothing to reconcile against.
				needsPump = true

			case .downloading:
				// The claim for it was built in `init`, so a package that
				// lands early still finds the run. Here the transfer is checked
				// against the two things that can still deliver it: the
				// transfer list, and the journal's own recovery.
				guard let transferID = current.items[index].transferID else {
					_pending = _pending.filter { $0.value.itemID != current.items[index].id }
					current.items[index].stage = .failed
					current.items[index].reason = "The download was interrupted"
					changed = true
					continue
				}
				let alive = DownloadManager.shared.downloads.contains { $0.id == transferID }
				let journalled = BSJobJournal.shared.pending?.transferID == transferID
				if alive || journalled {
					_pending[transferID] = (runID: runID, itemID: current.items[index].id)
					needsPump = true
				} else {
					_pending[transferID] = nil
					current.items[index].stage = .failed
					current.items[index].reason = "The download was interrupted"
					changed = true
				}

			case .signing, .handedOff:
				// The queue is memory, so the process took its jobs with it —
				// except the one the journal is picking back up, which is
				// either running already or about to be. A row the queue still
				// owns is left alone; its job reports the way it always did.
				guard let uuid = current.items[index].appUUID else {
					current.items[index].stage = .failed
					current.items[index].reason = "Interrupted when BatSign closed"
					changed = true
					continue
				}
				if AutoSignManager.shared.isBusy(uuid) { continue }
				if BSJobJournal.shared.pending?.signingUUID == uuid {
					// The recovery asks for this row's batch as it re-enqueues,
					// which is what ties the rebuilt job back to the run.
					continue
				}

				let batch = AutoSignManager.Batch(
					id: current.id,
					title: current.title,
					total: current.total,
					index: index + 1,
					itemID: current.items[index].id
				)
				if AutoSignManager.shared.enqueueRecovered(uuid: uuid, batch: batch, options: current.items[index].customization?.options, iconData: current.items[index].customization?.iconData, updateContext: current.items[index].customization?.updateContext, reason: current.items[index].customization?.updateContext == nil ? .autoSign : .autoUpdate) {
					current.items[index].stage = .signing
					changed = true
				} else {
					current.items[index].stage = .failed
					current.items[index].reason = "It could not be queued again"
					changed = true
				}

			case .done, .failed:
				break
			}
		}

		if changed {
			run = current
			_persist()
		}

		// The island is told the run is still one thing, under the names its
		// cards answer to, before any of its jobs speak again.
		LiveStatus.declareRun(names: current.items.compactMap { $0.identifier ?? $0.transferID })

		if needsPump { _startPump() }

		// If the reconcile answered for everything that was left, the run is
		// over and says so — once, through the same channel every settle uses.
		_settleIfOver()
	}

	// MARK: - Rows

	/// Move one row, publishing the run once.
	///
	/// The three writes this replaced went through `self.run?.items[index]`
	/// one at a time, and each of them is a write to a published property:
	/// three objectWillChange emissions, three rounds of diffing, three
	/// chances for a view mid-update to see a half-changed row. One copy, one
	/// assignment, one frame.
	private func _set(
		_ itemID: String,
		stage: Stage,
		reason: String? = nil,
		failedReason: String? = nil
	) {
		guard var next = run, let index = next.items.firstIndex(where: { $0.id == itemID }) else { return }
		next.items[index].stage = stage
		next.items[index].reason = stage == .failed ? (reason ?? failedReason) : reason
		if stage == .signing || stage == .done { next.items[index].reason = nil }
		run = next
		_persist()
	}

	private func _fail(_ itemID: String, reason: String) {
		_set(itemID, stage: .failed, reason: reason)
		_settleIfOver()
	}

	/// Whether this bundle id belongs to the run on screen.
	///
	/// Asked by the install and download announcements, which is where the
	/// duplicate popup comes from: a row settles when its package is handed to
	/// iOS, and iOS may finish the install minutes later — after the run has
	/// already given its aggregate answer. A per-app alert in that window is
	/// the storm again, one app at the reader after the summary of all of them.
	/// Matched by bundle id, Library uuid, or the transfer that produced it,
	/// because the three callers name it three different ways.
	func owns(_ id: String) -> Bool {
		guard !id.isEmpty, let run else { return false }
		return run.items.contains {
			$0.identifier == id || $0.appUUID == id || $0.transferID == id
		}
	}

	/// Whether the run is still waiting on this app, and has not been said yet.
	///
	/// Narrower than `owns`, and only for failures: while the row is open the
	/// aggregate will name this app's outcome itself, so a report now is the
	/// same bad news twice. Once the row has answered, anything else that goes
	/// wrong is news the aggregate does not have — an install that failed after
	/// the run called it signed — and swallowing that would be losing it.
	func awaits(_ id: String) -> Bool {
		guard isRunning, !id.isEmpty, let run else { return false }
		return run.items.contains {
			($0.identifier == id || $0.appUUID == id || $0.transferID == id)
				&& !$0.stage.isSettled
		}
	}

	/// The run has nothing left to do.
	///
	/// The strip stays: a finished run is the report the person asked for —
	/// how many signed, which ones did not — and it leaves the screen when
	/// they say so with Done. What ends here is the machinery: the pump, the
	/// waiters, the claims. And the news is said once, as one popup, for the
	/// whole run — the per-app popups were held back for exactly this, and a
	/// run that told its story eight times over would be the thing the strip
	/// exists to replace.
	private func _settleIfOver() {
		guard let finished = run, finished.isOver else { return }

		_pump?.cancel()
		_pump = nil
		for transferID in _pending.keys { _wake(transferID) }
		_pending.removeAll()
		// The run's apps are separate jobs again, so a card left over from it
		// can no longer be claimed by one of them.
		LiveStatus.releaseRun()

		Self.log.notice(
			"bulk: run finished — \(finished.signed, privacy: .public)/\(finished.total, privacy: .public) signed, \(finished.failed, privacy: .public) failed"
		)

		_persist()

		if _announcedRunID != finished.id {
			_announcedRunID = finished.id
			let outcome = Self._outcome(for: finished)
			AutoSignManager.shared.announceRunOutcome(
				title: outcome.title,
				message: outcome.message,
				isFailure: finished.failed > 0
			)
		}
	}

	/// The one sentence the run ends with.
	private static func _outcome(for finished: Run) -> (title: String, message: String) {
		if finished.isCancelled {
			return ("Run stopped", "\(finished.signed) of \(finished.total) signed before it stopped.")
		}
		if finished.failed == 0 {
			return ("All \(finished.total) signed", "They are on their way to your Home Screen.")
		}
		let names = finished.items
			.filter { $0.stage == .failed }
			.map(\.name)
			.joined(separator: ", ")
		return ("\(finished.signed) of \(finished.total) signed", "\(names) could not be signed.")
	}

	// MARK: - Persistence

	/// Write the run, or clear it away when there is none.
	private func _persist() {
		_ = Self._save(run)
	}

	private static func _readPersisted() -> Run? {
		let exists = FileManager.default.fileExists(atPath: _fileURL.path)
		let data: Data?
		if exists {
			guard let size = (try? FileManager.default.attributesOfItem(atPath: _fileURL.path)[.size]) as? NSNumber,
				size.intValue <= BSPendingJob.maximumJournalBytes else { return nil }
			data = try? Data(contentsOf: _fileURL)
		} else {
			data = UserDefaults.standard.data(forKey: _persistKey)
		}
		guard let data, data.count <= BSPendingJob.maximumJournalBytes,
			let decoded = try? JSONDecoder().decode(Run.self, from: data), !decoded.items.isEmpty else { return nil }
		if !exists { _ = _save(decoded) }
		return decoded
	}

	private static func _title(for count: Int) -> String {
		count == 1 ? "Signing 1 app" : "Signing \(count) apps"
	}
}

// MARK: - Item as it is written to disk

extension BSBulkSign.Item {
	private enum CodingKeys: String, CodingKey {
		case id, name, stage, reason, transferID, downloadURL, provenance, appUUID, identifier, customization
	}

	init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		id = try container.decode(String.self, forKey: .id)
		name = try container.decode(String.self, forKey: .name)
		stage = try container.decode(BSBulkSign.Stage.self, forKey: .stage)
		reason = try container.decodeIfPresent(String.self, forKey: .reason)
		transferID = try container.decodeIfPresent(String.self, forKey: .transferID)
		downloadURL = try container.decodeIfPresent(URL.self, forKey: .downloadURL)
		appUUID = try container.decodeIfPresent(String.self, forKey: .appUUID)
		identifier = try container.decodeIfPresent(String.self, forKey: .identifier)
		customization = try container.decodeIfPresent(BSPendingSign.Item.self, forKey: .customization)
		guard customization?.isValid != false else {
			throw DecodingError.dataCorruptedError(forKey: .customization, in: container, debugDescription: "Signing customization exceeds its size limit")
		}
		provenance = try container
			.decodeIfPresent(BSBulkSign.ProvenanceSnapshot.self, forKey: .provenance)?
			.provenance
	}

	func encode(to encoder: any Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)
		try container.encode(id, forKey: .id)
		try container.encode(name, forKey: .name)
		try container.encode(stage, forKey: .stage)
		try container.encodeIfPresent(reason, forKey: .reason)
		try container.encodeIfPresent(transferID, forKey: .transferID)
		try container.encodeIfPresent(downloadURL, forKey: .downloadURL)
		try container.encodeIfPresent(appUUID, forKey: .appUUID)
		try container.encodeIfPresent(identifier, forKey: .identifier)
		try container.encodeIfPresent(customization, forKey: .customization)
		try container.encodeIfPresent(provenance.map(BSBulkSign.ProvenanceSnapshot.init), forKey: .provenance)
	}
}
