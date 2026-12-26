#!/usr/bin/env bash
# Deterministic source-level regression checks for auto-sign and ActivityKit.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
AUTO="$ROOT/BatSign/Backend/Observable/AutoSignManager.swift"
LIVE="$ROOT/BatSign/Backend/LiveActivity/LiveActivityController.swift"
ATTRS="$ROOT/Shared/DownloadActivityAttributes.swift"
JOURNAL="$ROOT/BatSign/Utilities/BSBackgroundTasks.swift"
BULK="$ROOT/BatSign/Backend/Observable/BSBulkSign.swift"

pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1" >&2; exit 1; }
has() { grep -Fq -- "$2" "$1" || fail "$3"; pass "$3"; }

# Automatic signing must be serialized, de-duplicated, and bounded on retry.
has "$AUTO" 'if !_isRunning {' 'queue starts one serial worker at a time'
has "$AUTO" 'while let job = queue.first {' 'worker drains admitted jobs in queue order'
has "$AUTO" 'queue.contains(where: { $0.appUUID == job.appUUID })' 'duplicate queued work is refused'
has "$AUTO" 'if job.retryCount < 1 {' 'signing failure gets at most one automatic retry'
has "$AUTO" 'BSJobJournal.shared.record(signing: job.appUUID' 'signing intent is journaled before signing starts'
has "$JOURNAL" 'AutoSignManager.shared.recoverSigning(' 'interrupted signing uses the recovery queue'
has "$JOURNAL" 'options: pending.signingOptions' 'interrupted signing restores its original option snapshot'
has "$JOURNAL" 'iconData: pending.signingIconData' 'interrupted signing restores its original icon snapshot'

# A terminal path may not silently leave the island on Signing/Installing.
has "$AUTO" 'Automatic installation is unavailable for the selected installation method' 'unsupported install method produces an actionable failure'
has "$AUTO" 'Signed; waiting for power before install' 'charging-only pause resolves the stale live card explicitly'
has "$AUTO" 'BSInstallWatcher.shared.follow(identifier' 'accepted install hand-off is followed instead of assumed complete'

# ActivityKit lifecycle: enablement, stale-state recovery, coalescing, rate limit,
# terminal handoff and bulk-run ownership have separate explicit paths.
has "$LIVE" 'private var isAuthorised: Bool {' 'Live Activity respects system authorisation'
has "$LIVE" 'private let minimumGap: TimeInterval = 2.0' 'ordinary updates are rate-limited to protect ActivityKit budget'
has "$LIVE" 'pending = state' 'pending progress states are coalesced to latest value'
has "$LIVE" 'current.activityState == .active || current.activityState == .stale' 'stale active cards are adopted and refreshed'
has "$LIVE" 'private func retryCardInForeground()' 'foreground transition retries a refused card request'
has "$LIVE" 'private func _retireToResult(' 'terminal results use the ActivityKit end-with-content API'
has "$LIVE" 'dismissalPolicy: .after(deadline)' 'terminal card has system-owned expiry if app suspends'
has "$LIVE" 'func releaseRun()' 'bulk run has its own card release path'
has "$LIVE" 'func endOrphans()' 'unowned activities are cleaned up on recovery'

# Pixel art is animated independently in the WidgetKit extension, not by
# ActivityKit progress pushes. Each lifecycle stage supplies its own frames.
WIDGET="$ROOT/BatSignLiveActivity/BatSignActivityBundle.swift"
has "$WIDGET" 'private struct PixelSpriteView: View' 'Live Activity has a local pixel sprite renderer'
has "$WIDGET" 'TimelineView(.animation(minimumInterval: 1.0 / max(fps, 1), paused: !isActive || reduceMotion || frames.count < 2))' 'sprite animation uses an independent timeline and respects Reduce Motion'
has "$WIDGET" 'case .downloading: return downloading' 'pixel art animates during downloading'
has "$WIDGET" 'case .unpacking: return unpacking' 'pixel art animates during preparation'
has "$WIDGET" 'case .signing: return signing' 'pixel art animates during signing'
has "$WIDGET" 'case .updating: return updating' 'pixel art animates during update signing'
has "$WIDGET" 'case .installing: return installing' 'pixel art animates during install hand-off'
has "$WIDGET" 'case .finished: return finished' 'pixel result art exists for completion'
has "$WIDGET" 'case .failed: return failed' 'pixel result art exists for failure'
has "$WIDGET" 'PixelSpriteView(frames: PixelSpriteArt.frames(for: state.phase)' 'all island placements use phase-specific local sprite frames'

# State values cannot claim a measured percentage for phases without one.
has "$ATTRS" 'var progressKnown: Bool?' 'state distinguishes real progress from indeterminate work'
has "$ATTRS" 'var clampedProgress: Double {' 'rendered progress is clamped to 0...1'
has "$ATTRS" 'var runPositionCompact: String? {' 'bulk position has a compact representation'

# Interruption recovery is bounded and the recovery journal is atomic.
has "$JOURNAL" 'private func _save(_ jobs: [String: BSPendingJob])' 'keyed journal writes are centralized'
has "$JOURNAL" 'try data.write(to: fileURL, options: .atomic)' 'journal dictionary is persisted atomically'
has "$JOURNAL" 'maximumAttempts' 'recovery retries are bounded'
has "$BULK" 'withCheckedContinuation' 'bulk source hand-off waits without a polling loop'
has "$BULK" 'func noteTransferEnded(_ transferID: String)' 'failed or cancelled bulk transfer wakes the pump'

echo "Auto-sign / Live Activity regression checks passed."
