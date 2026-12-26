//
//  BSBulkSignViews.swift
//  BatSign
//
//  The three surfaces multi-sign needs and nothing else does: the run's own
//  card inside the app, the one slot that card and the arrival tray share so
//  neither can blink the other out of a list, and the bar that appears under a
//  list while several apps are picked.
//
//  All three are shared rather than written per screen. Library and a source's
//  catalogue are two different lists that answer the same question — "which
//  apps?" — and a person who has used one of them has used the other.
//

import SwiftUI

// MARK: - The slot

/// The one place a list draws "what is happening to my apps" from.
///
/// The run and the tray of arrived-but-unsigned apps answer the same question
/// in the same seat: a run in flight is already saying what it is doing, so
/// the tray steps aside for the length of the job and comes back when there is
/// nothing running. Both strips live in this one container for as long as the
/// list does, so neither can unmount the other — the swap is one child losing
/// its size while the other gains it, in the same frame, with the container's
/// identity and its place in the layout unchanged.
///
/// That container is the whole point. A strip that faded out and a different
/// strip that faded in reads, for one frame, as the progress having vanished;
/// worse, a strip mounted *inside* a list's conditional branches is at the
/// mercy of those branches — a search keystroke, an index rebuild, a spinner
/// that comes back — and the run the person is watching disappears with them.
/// The gate below reads only the two sources the strips themselves read, so a
/// search keystroke or an index rebuild cannot reach it, while a list with
/// nothing to show carries no phantom strip slot at the top.
struct BSSignStripSlot: View {
	@ObservedObject private var _bulk = BSBulkSign.shared
	@ObservedObject private var _pending = BSPendingSign.shared

	var body: some View {
		// Mounted exactly while either strip would say something, and the
		// condition depends on nothing else — every transition that changes
		// it is a transition between two visible states, never one a search
		// field or a rebuild can provoke. The strips keep their own gates
		// inside, so which one speaks is still theirs to decide.
		if _bulk.run != nil || _pending.count > 0 {
			ZStack {
				BSPendingSignStrip()
				BSBulkSignStrip()
			}
		}
	}
}

// MARK: - The run, in the app

/// What a multi-sign run is doing, in the app that started it.
///
/// The island says it outside the app and this says it inside; they are two
/// halves of one job, so this reads from the same run the queue reports to
/// rather than keeping a second opinion of its own.
struct BSBulkSignStrip: View {
	@ObservedObject private var _bulk = BSBulkSign.shared

	var body: some View {
		if let run = _bulk.run {
			_card(run)
		}
	}

	private func _card(_ run: BSBulkSign.Run) -> some View {
		VStack(alignment: .leading, spacing: 12) {
			HStack(spacing: 12) {
				_ring(run)

				VStack(alignment: .leading, spacing: 2) {
					Text(_headline(run))
						.font(.subheadline.weight(.semibold))
						.fixedSize(horizontal: false, vertical: true)

					Text(_subtitle(run))
						.font(.caption)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}

				Spacer(minLength: 8)

				Button {
					BSHaptics.tap()
					if run.isOver {
						_bulk.dismiss()
					} else {
						_bulk.cancel()
					}
				} label: {
					Text(run.isOver ? "Done" : "Stop")
						.font(.caption.weight(.semibold))
						.padding(.horizontal, 14)
						.padding(.vertical, 7)
						.bsGlassCapsule(interactive: true)
				}
				.buttonStyle(.plain)
				.accessibilityLabel(run.isOver ? "Done" : "Stop")
				.accessibilityHint(
					run.isOver
						? "Dismisses this report. What the run signed is already installed."
						: "Stops the run. The app being signed finishes; everything not started is dropped."
				)
			}

			ProgressView(value: run.progress)
				.tint(run.failed > 0 ? BS.warning : BS.accent)
				.accessibilityLabel("Run progress")
				.accessibilityValue("\(Int((run.progress * 100).rounded())) percent")

			// The tally, once there is one to tell. Separate from the
			// headline because a run in flight carries two facts at once —
			// which app is up, and how many have already landed — and
			// neither can stand in for the other.
			if !run.isOver, (run.signed + run.failed) > 0 {
				Text(_tally(run))
					.font(.caption2)
					.foregroundStyle(.secondary)
					.monospacedDigit()
			}

			// The names, and only when they are needed: a run where everything
			// landed has already said so everywhere it matters, and a list of
			// what failed is the one thing the cards cannot tell you at once.
			if run.failed > 0 {
				Text(_failures(run))
					.font(.caption2)
					.foregroundStyle(BS.warning)
					.fixedSize(horizontal: false, vertical: true)
					.accessibilityLabel("Could not be signed: \(_failures(run))")
			}
		}
		.padding(14)
		.frame(maxWidth: .infinity, alignment: .leading)
		.bsCard(cornerRadius: BS.radiusCard)
		.animation(
			UIAccessibility.isReduceMotionEnabled ? nil : .snappy(duration: 0.25),
			value: run.items
		)
		.animation(
			UIAccessibility.isReduceMotionEnabled ? nil : .snappy(duration: 0.25),
			value: run.isOver
		)
	}

	private func _ring(_ run: BSBulkSign.Run) -> some View {
		ZStack {
			Circle()
				.stroke(Color.primary.opacity(0.12), lineWidth: 3)

			Circle()
				.trim(from: 0, to: max(run.progress, 0.03))
				.stroke(
					run.failed > 0 ? BS.warning : BS.accent,
					style: StrokeStyle(lineWidth: 3, lineCap: .round)
				)
				.rotationEffect(.degrees(-90))

			if run.isOver {
				Image(systemName: run.failed == 0 ? "checkmark" : "exclamationmark")
					.font(.system(size: 11, weight: .bold))
					.foregroundStyle(run.failed == 0 ? BS.success : BS.warning)
			}
		}
		.frame(width: 26, height: 26)
		// The bar under it says the same fraction in the language VoiceOver
		// reads best; a second spoken progress would only say it twice.
		.accessibilityHidden(true)
	}

	private func _headline(_ run: BSBulkSign.Run) -> String {
		guard run.isOver else { return run.title }
		if run.isCancelled { return "Run stopped" }
		if run.failed == 0 { return "All \(run.total) signed" }
		return "\(run.signed) of \(run.total) signed"
	}

	/// Where the run is and what it is on. The queue owns `Stage` and grows
	/// it as the pipeline grows — a hand-off stage can land while this card
	/// is already in the field — so the words come from a `default:` rather
	/// than an exhaustive switch: a strip that refuses to compile because the
	/// engine gained a case is worse than one that says something neutral
	/// until it is taught the new word.
	private func _subtitle(_ run: BSBulkSign.Run) -> String {
		guard let current = run.current else {
			return run.failed == 0 ? "Nothing left to do" : "See what went wrong below"
		}
		return "\(current.name) — \(_stageLabel(current.stage)) · \(run.position)"
	}

	private func _stageLabel(_ stage: BSBulkSign.Stage) -> String {
		switch stage {
		case .waiting:		return "Waiting"
		case .downloading:	return "Downloading"
		case .signing:		return "Signing"
		case .handedOff:	return "Waiting on the job already signing it"
		case .done:			return "Signed"
		case .failed:		return "Could not be signed"
		default:			return "Working"
		}
	}

	private func _tally(_ run: BSBulkSign.Run) -> String {
		let signed = run.signed == 1 ? "1 signed" : "\(run.signed) signed"
		let failed = run.failed == 1 ? "1 failed" : "\(run.failed) failed"
		return "\(signed) · \(failed)"
	}

	private func _failures(_ run: BSBulkSign.Run) -> String {
		let names = run.items
			.filter { $0.stage == .failed }
			.map { "\($0.name) (\($0.note.lowercased()))" }
		return names.joined(separator: " · ")
	}
}

// MARK: - Choosing several

/// The bar under a list while apps are being picked for one run.
///
/// It is the whole of the mode: how many are picked, one button that starts the
/// work, one that picks the lot, and a way out. Everything else about the screen
/// is unchanged, so a person who wanted one app never has to look at it.
struct BSBulkActionBar: View {
	let count: Int
	/// The primary button's own words — "Sign 3 Apps", "Download & Sign 3".
	let title: String
	let action: () -> Void
	let selectAll: () -> Void
	let cancel: () -> Void

	var body: some View {
		VStack(spacing: 10) {
			HStack(spacing: 12) {
				VStack(alignment: .leading, spacing: 1) {
					Text(count == 1 ? "1 app selected" : "\(count) apps selected")
						.font(.subheadline.weight(.semibold))
						.monospacedDigit()
					Text(count == 0 ? "Tap apps to add them" : "Signed one after another")
						.font(.caption)
						.foregroundStyle(.secondary)
				}

				Spacer(minLength: 8)

				Button {
					BSHaptics.tap()
					selectAll()
				} label: {
					Text("All")
						.font(.subheadline.weight(.semibold))
						.padding(.horizontal, 14)
						.padding(.vertical, 8)
						.bsGlassCapsule(interactive: true)
				}
				.buttonStyle(.plain)
				.accessibilityLabel("Select every app")

				Button {
					BSHaptics.tap()
					cancel()
				} label: {
					Text("Cancel")
						.font(.subheadline.weight(.semibold))
						.foregroundStyle(.primary)
						.padding(.horizontal, 14)
						.padding(.vertical, 8)
						.bsGlassCapsule(interactive: true)
				}
				.buttonStyle(.plain)
			}

			Button {
				BSHaptics.tap()
				action()
			} label: {
				Text(title)
			}
			.buttonStyle(BSPrimaryButtonStyle())
			.disabled(count == 0)
			.opacity(count == 0 ? 0.45 : 1)
		}
		.padding(.horizontal, 16)
		.padding(.top, 12)
		.padding(.bottom, 10)
		.background(.bar)
		.overlay(alignment: .top) {
			Rectangle()
				.fill(BS.strokeSoft.opacity(0.4))
				.frame(height: 0.5)
		}
		.transition(.move(edge: .bottom))
	}
}
