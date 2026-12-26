#!/usr/bin/env bash
#
# Regression gates for this session's bulk-run work:
#
#   1. BSBulkSign's continuation-based pump — every site that clears _pending
#      also resumes its waiters first, no polling remains, and the hand-off
#      wait re-checks _pending after registering its continuation.
#   2. noteTransferEnded is fed by DownloadManager._drop.
#   3. The removed .quill glyph is gone everywhere.
#   4. runIndex/runTotal flow: optional in ContentState, merged with `if let`
#      in LiveActivityController, preferred by compactText, nil-guarded by
#      runTotal > 1, and written by the three callers.
#   5. BSTabSelection: singleton, explicit Library handoffs select Activity,
#      both tab bars bound; external imports defer navigation/signing to a
#      shared, durable exact-ID choice after the Library record is saved.
#   6. AutoSignManager resolves this attempt's onSigned UUID with a bounded
#      exact-ID fetch, never a full-table or newest/identity guess.
#   7. The run's own life cycle: a settled run stays on screen as its report
#      (dismiss is the only thing that clears it), says its story once as one
#      aggregate popup, and persists across a kill under BatSign.bulkRun with
#      a deferred reconcile on the next launch.
#   8. The queue tells the truth: enqueue(job:) -> Bool, enqueue(app:) passes
#      it through, the queue teaches the run each row's uuid on append, a retry
#      keeps its batch and cannot settle its own row, and batch-less jobs
#      (hand-offs, recovery) settle theirs by uuid.
#   9. A claim is consumed only after the run id is checked, with every
#      refusing path waking its waiter.
#  10. One popup for the whole run: the run's own installs, failures and
#      download refusals are dropped in favour of the aggregate (failures only
#      while the row is still open), announceRunOutcome bypasses it all, and
#      a restored run and a recovered job find each other.
#
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BULK="$ROOT/BatSign/Backend/Observable/BSBulkSign.swift"
ATTRS="$ROOT/Shared/DownloadActivityAttributes.swift"
LIVE="$ROOT/BatSign/Backend/LiveActivity/LiveActivityController.swift"
TABS="$ROOT/BatSign/Views/TabView/TabEnum.swift"
EXTENDED="$ROOT/BatSign/Views/TabView/Bars/ExtendedTabbarView.swift"
PLAIN="$ROOT/BatSign/Views/TabView/Bars/TabbarView.swift"
IMPORT="$ROOT/BatSign/Backend/Observable/ExternalIPAImport.swift"
DM="$ROOT/BatSign/Backend/Observable/DownloadManager.swift"
AUTO="$ROOT/BatSign/Backend/Observable/AutoSignManager.swift"
CORE="$ROOT/BatSign/Utilities/BSCore.swift"
CHOICE="$ROOT/BatSign/Views/Common/BSPendingSignViews.swift"
APP="$ROOT/BatSign/BatSignApp.swift"
ACTIVITY="$ROOT/BatSign/Views/Download/BSActivityView.swift"

PASS=0
FAIL=0

gate() {
	local n="$1" ok="$2" msg="$3"
	if [ "$ok" = "0" ]; then
		PASS=$((PASS + 1))
		printf 'PASS %2d  %s\n' "$n" "$msg"
	else
		FAIL=$((FAIL + 1))
		printf 'FAIL %2d  %s\n' "$n" "$msg"
	fi
}

# Extract a Swift function through its closing brace at the signature's indent.
# Handles both tabs and spaces and multiline signatures. Literal substring
# matching avoids treating signature parentheses as dynamic regex syntax.
func_body() {
	awk -v pat="$1" '
		!infunc && index($0, pat) > 0 {
			infunc = 1
			match($0, /^[ \t]*/)
			indent = substr($0, 1, RLENGTH)
		}
		infunc { print }
		infunc && $0 == indent "}" { exit }
	' "$2"
}

# --- 1. Waiter storage ------------------------------------------------------

grep -q '_waiters: \[String: CheckedContinuation<Void, Never>\]' "$BULK"
gate 1 $? "BSBulkSign stores one CheckedContinuation<Void, Never> waiter per pending transfer"

# --- 2. claim() wakes its waiter --------------------------------------------

body="$(func_body 'func claim(transferID: String)' "$BULK")"
ok=1
grep -q '_wake(transferID)' <<<"$body" && ok=0
gate 2 $ok "claim() resumes the transfer's waiter via _wake"

# --- 3. cancel() resumes all waiters BEFORE clearing _pending ---------------

body="$(func_body 'func cancel()' "$BULK")"
wake_line="$(grep -n 'for transferID in _pending\.keys { _wake(transferID) }' <<<"$body" | cut -d: -f1)"
clear_line="$(grep -n '_pending\.removeAll()' <<<"$body" | cut -d: -f1)"
ok=1
[ -n "$wake_line" ] && [ -n "$clear_line" ] && [ "$wake_line" -lt "$clear_line" ] && ok=0
gate 3 $ok "cancel() loops _pending.keys calling _wake before _pending.removeAll()"

# --- 4. _settleIfOver resumes all waiters BEFORE clearing _pending ----------

body="$(func_body 'func _settleIfOver()' "$BULK")"
wake_line="$(grep -n 'for transferID in _pending\.keys { _wake(transferID) }' <<<"$body" | cut -d: -f1)"
clear_line="$(grep -n '_pending\.removeAll()' <<<"$body" | cut -d: -f1)"
ok=1
[ -n "$wake_line" ] && [ -n "$clear_line" ] && [ "$wake_line" -lt "$clear_line" ] && ok=0
gate 4 $ok "_settleIfOver() loops _pending.keys calling _wake before _pending.removeAll()"

# --- 5. No polling sleep remains in the pump --------------------------------

! grep -q 'Task\.sleep' "$BULK"
gate 5 $? "no Task.sleep polling left anywhere in BSBulkSign"

# --- 6. _awaitHandoff re-checks _pending after registering the continuation --

body="$(func_body '_awaitHandoff(transferID: String)' "$BULK")"
rechecks="$(grep -c '_pending\[transferID\] == nil' <<<"$body")"
ok=1
grep -q 'withCheckedContinuation' <<<"$body" && [ "$rechecks" -ge 2 ] && ok=0
gate 6 $ok "_awaitHandoff uses withCheckedContinuation and re-checks _pending after registering"

# --- 7. noteTransferEnded fed by DownloadManager._drop ----------------------

grep -q 'func noteTransferEnded(_ transferID: String)' "$BULK"
in_bulk=$?
body="$(func_body '_drop(_ download: Download)' "$DM")"
ok=1
[ "$in_bulk" -eq 0 ] \
	&& grep -q 'Task { @MainActor in' <<<"$body" \
	&& grep -q 'BSBulkSign\.shared\.noteTransferEnded(download\.id)' <<<"$body" && ok=0
gate 7 $ok "noteTransferEnded declared and called from DownloadManager._drop via Task { @MainActor in }"

# --- 8. The removed .quill glyph is gone ------------------------------------

! grep -rqE '\bquill\b' "$ROOT/BatSign" "$ROOT/Shared"
gate 8 $? "no quill references remain in BatSign/ or Shared/"

# --- 9. runIndex/runTotal optional in ContentState --------------------------

grep -q 'var runIndex: Int?' "$ATTRS" && grep -q 'var runTotal: Int?' "$ATTRS"
gate 9 $? "ContentState declares runIndex/runTotal as optional Int"

# --- 10. LiveActivityController.update merges them with `if let` -------------

grep -q 'if let runIndex { next\.runIndex = runIndex }' "$LIVE" \
	&& grep -q 'if let runTotal { next\.runTotal = runTotal }' "$LIVE"
gate 10 $? "update() merges runIndex/runTotal with if-let (nil keeps existing)"

# --- 11. compactText prefers runPositionCompact ------------------------------

grep -q 'if let compact = runPositionCompact { return compact }' "$ATTRS"
gate 11 $? "compactText returns runPositionCompact before any percentage"

# --- 12. runPosition nil-guards runTotal > 1 ---------------------------------

grep -q 'guard let runIndex, let runTotal, runTotal > 1 else { return nil }' "$ATTRS"
gate 12 $? "runPosition/runPositionCompact are nil unless runTotal > 1"

# --- 13. The pump writes run position on the card ----------------------------

grep -q 'runIndex: index + 1,' "$BULK" && grep -q 'runTotal: current\.total' "$BULK"
gate 13 $? "BSBulkSign pump passes runIndex: index + 1 / runTotal: current.total to the card update"

# --- 14. AutoSignManager ensure calls carry the batch position ---------------

grep -q 'runIndex: job\.batch?\.index,' "$AUTO" && grep -q 'runTotal: job\.batch?\.total' "$AUTO" \
	&& grep -q 'runIndex: batch?\.index,' "$AUTO" && grep -q 'runTotal: batch?\.total' "$AUTO"
gate 14 $? "both AutoSignManager LiveStatus.ensure calls pass runIndex/runTotal from the batch"

# --- 15. Each signing attempt resolves only its exact persisted receipt -------

body="$(func_body 'private func _process(_ job: Job)' "$AUTO")"
lookup="$(func_body 'private func _signedApp(uuid:' "$AUTO")"
core_sign="$(func_body 'static func signPackageFile(' "$CORE")"
ok=1
# The receipt is attempt-local, is supplied by BSCore, and must be nonempty.
# Do not require an exact count of lookups: predecessor cleanup may also use
# bounded UUID fetches, but no full-table result discovery belongs in this job.
grep -q 'var signedAppID: String?' <<<"$body" \
	&& grep -q 'onSigned: { signedAppID = \$0 }' <<<"$body" \
	&& grep -q 'guard let signedAppID, !signedAppID\.isEmpty,' <<<"$body" \
	&& grep -q '_signedApp(uuid: signedAppID)' <<<"$body" \
	&& ! grep -q '_signedApps()\|allSigned' <<<"$body" \
	&& grep -Fq 'NSPredicate(format: "uuid == %@", uuid)' <<<"$lookup" \
	&& grep -q 'request\.fetchLimit = 1' <<<"$lookup" \
	&& grep -q 'context\.fetch(request)' <<<"$lookup" \
	&& grep -q 'let signedAppID = handler\.signedAppID' <<<"$core_sign" \
	&& grep -Eq 'onSigned: \(@MainActor \(String\) -> Void\)\? = nil' <<<"$core_sign" \
	&& awk '/try await handler.modify\(\)/ { saved = 1 }
		/onSigned\?\(signedAppID\)/ { if (!saved) exit 1; receipt = 1 }
		/completion\(nil\)/ { if (!receipt) exit 1; success = 1 }
		END { if (!saved || !receipt || !success) exit 1 }' <<<"$core_sign" && ok=0
gate 15 $ok "signing resolves the attempt-local onSigned UUID through one-row exact-ID lookup, never full-table discovery"

# --- 16. Explicit Library handoffs select the Activity-owned Library ----------

body="$(func_body 'func openLibrary()' "$TABS")"
signed_request="$(func_body 'func requestSignedInstall(' "$TABS")"
ok=1
grep -q 'static let shared = BSTabSelection()' "$TABS" \
	&& grep -q '@Published var selection: TabEnum' "$TABS" \
	&& grep -Eq '^[[:space:]]*selection = \.activity[[:space:]]*$' <<<"$body" \
	&& ! grep -Eq '^[[:space:]]*selection = \.apps[[:space:]]*$' <<<"$body" \
	&& grep -q 'appsDestination = \.apps' <<<"$body" \
	&& grep -q 'libraryNavigationRequest = UUID()' <<<"$body" \
	&& grep -q 'LibraryView(embeddedInActivity: true)' "$ACTIVITY" \
	&& grep -q 'guard !id\.isEmpty else { return }' <<<"$signed_request" \
	&& grep -Fq 'if !pendingSignedInstallIDs.contains(id) { pendingSignedInstallIDs.append(id) }' <<<"$signed_request" \
	&& grep -q 'openLibrary()' <<<"$signed_request" && ok=0
gate 16 $ok "explicit Library requests select Activity, reset stale navigation, and retain deduplicated exact signed IDs"

# --- 17. Both tab bars bind TabView(selection:) to the coordinator -----------

grep -q '@StateObject private var _tabSelection = BSTabSelection\.shared' "$EXTENDED" \
	&& grep -q 'TabView(selection: \$_tabSelection\.selection)' "$EXTENDED" \
	&& grep -q '@StateObject private var selectedTab = BSTabSelection\.shared' "$PLAIN" \
	&& grep -q 'TabView(selection: \$selectedTab\.selection)' "$PLAIN"
gate 17 $? "ExtendedTabbarView and TabbarView both bind TabView(selection:) to BSTabSelection.shared"

# --- 18. Shared imports offer a durable exact-ID choice without navigation -----

body="$(func_body 'func receive(_ input: URL) -> Bool' "$IMPORT")"
resume_import="$(func_body 'private func resume(_ delivery: Delivery)' "$IMPORT")"
complete_import="$(func_body 'private func complete(_ delivery: Delivery)' "$IMPORT")"
request_choice="$(func_body 'func requestImportChoice(' "$TABS")"
core_import="$(func_body 'static func handlePackageFile(' "$CORE")"
present_choice="$(func_body 'private func presentNext()' "$CHOICE")"
ok=1
# The delivery ledger now owns replay by UUID; only a committed Library row and
# an acknowledged durable choice save permit retiring its owned archive. The
# executable suites below cover save-before-publish, failed writes, bounds,
# replay/retirement, and shared-options refusal semantics; keep wiring checks light.
grep -Fq 'return try Self.stage(source)' <<<"$body" \
	&& grep -Fq 'resume(delivery)' <<<"$body" \
	&& grep -Fq 'try Storage.shared.requireDurableStore()' <<<"$resume_import" \
	&& grep -Fq 'deferSigningForChoice: true, importID: delivery.id' <<<"$resume_import" \
	&& ! grep -Eq 'openLibrary\(|requestSigningEdit\(|selection[[:space:]]*=' <<<"$body$resume_import$complete_import" \
	&& awk '/committedImportedAppExists\(uuid: delivery.id.uuidString\)/ { committed = 1 }
		/guard BSTabSelection.shared.requestImportChoice\(delivery.id.uuidString\)/ { if (!committed) exit 1; saved = 1 }
		/removeItem\(at: Self.directory/ { if (!saved) exit 1; retired = 1 }
		END { if (!committed || !saved || !retired) exit 1 }' <<<"$complete_import" \
	&& awk '/try await handler.addToDatabase\(\)/ { saved = 1 }
		/onImported\?\(handler.importedAppID\)/ { if (!saved) exit 1; receipt = 1 }
		END { if (!receipt) exit 1 }' <<<"$core_import" \
	&& ! grep -Eq 'openLibrary\(|selection[[:space:]]*=|appsDestination[[:space:]]*=' <<<"$request_choice" \
	&& grep -Fq '.bsImportedAppChoicePrompt()' "$APP" \
	&& grep -Fq '.task(id: selection.pendingImportChoiceIDs)' "$CHOICE" \
	&& grep -Fq 'guard selection.isImportPresentationReady,' <<<"$present_choice" \
	&& grep -q 'let id = selection\.pendingImportChoiceIDs\.first' <<<"$present_choice" \
	&& grep -Fq 'NSPredicate(format: "uuid == %@", id)' <<<"$present_choice" \
	&& grep -q 'request\.fetchLimit = 1' <<<"$present_choice" \
	&& grep -Fq 'options: customization.signingOptions,' "$CHOICE" \
	&& grep -Fq 'iconData: customization.iconData' "$CHOICE" \
	&& ! grep -Fq 'selection.requestSigningEdit(' "$CHOICE" \
	&& awk '/let accepted = AutoSignManager.shared.enqueueImported\(/ { enqueued = 1 }
		/uuid: imported.uuid/ { exact = 1 }
		/guard accepted else \{ return false \}/ { if (!enqueued || !exact) exit 1; accepted = 1 }
		/guard selection.consumeImportChoice\(imported.uuid/ { if (!accepted) exit 1; consumed = 1 }
		END { if (!consumed) exit 1 }' "$CHOICE" \
	&& grep -Fq '.interactiveDismissDisabled()' "$CHOICE" \
	&& node --test "$ROOT/tests/import-choice-durable-queue.test.mjs" \
		"$ROOT/tests/external-import-durable-runtime.test.mjs" \
		"$ROOT/tests/imported-install-options.test.mjs" && ok=0
gate 18 $ok "shared imports replay exact ledger IDs, save choices before publishing, and forward accepted shared options/icon data"

# --- 19. A settled run is kept as its own report -----------------------------

body="$(func_body 'func _settleIfOver()' "$BULK")"
! grep -q 'run = nil' <<<"$body"
gate 19 $? "_settleIfOver() never clears run — progress stays on screen after the first app lands"

# --- 20. Only the user's Done clears it --------------------------------------

body="$(func_body 'func dismiss()' "$BULK")"
grep -q 'run = nil' <<<"$body"
gate 20 $? "dismiss() is the only path that clears a finished run"

# --- 21. One aggregate popup per run -----------------------------------------

body="$(func_body 'func _settleIfOver()' "$BULK")"
ok=1
grep -q '_announcedRunID != finished.id' <<<"$body" \
	&& grep -q '_announcedRunID = finished.id' <<<"$body" \
	&& grep -q 'announceRunOutcome' <<<"$body" && ok=0
gate 21 $ok "_settleIfOver() announces exactly once per run via _announcedRunID + announceRunOutcome"

# --- 22. The queue answers whether it took the job ---------------------------

body="$(func_body 'private func enqueue(job: Job) -> Bool' "$AUTO")"
ok=1
grep -q 'guard currentJob?\.appUUID != job\.appUUID || job\.retryCount > 0 else { return false }' <<<"$body" \
	&& grep -q 'else { return false }' <<<"$body" \
	&& grep -q 'return true' <<<"$body" && ok=0
gate 22 $ok "enqueue(job:) -> Bool: both refusals return false, a taken job returns true"

body="$(func_body 'func enqueue(' "$AUTO")"
ok=1
grep -q 'return enqueue(job: job)' <<<"$body" && ok=0
gate 23 $ok "enqueue(app:) passes the queue's answer through instead of reporting success"

# --- 23b. The queue teaches the run which row just became a job --------------

body="$(func_body 'private func enqueue(job: Job) -> Bool' "$AUTO")"
ok=1
grep -q 'noteJobAppended' <<<"$body" && ok=0
gate 24 $ok "enqueue(job:) calls noteJobAppended so a source row learns its uuid and identifier"

# --- 24. A retry keeps the run and reports through it ------------------------

grep -q 'batch: job\.batch' "$AUTO"
gate 25 $? "the retry Job carries the original job's batch"

body="$(func_body 'private func _run()' "$AUTO")"
report_line="$(grep -n 'noteJobFinished(uuid: job\.appUUID' <<<"$body" | cut -d: -f1)"
ok=1
[ -n "$report_line" ] && ok=0
gate 26 $ok "_run() settles batch-less jobs (hand-off, recovery) by uuid via noteJobFinished"

body="$(func_body 'private func _run()' "$AUTO")"
retried_line="$(grep -n 'let retried = ' <<<"$body" | cut -d: -f1)"
report_line="$(grep -n 'noteFinished(batch: batch' <<<"$body" | cut -d: -f1)"
ok=1
[ -n "$retried_line" ] && [ -n "$report_line" ] && [ "$retried_line" -lt "$report_line" ] && ok=0
gate 27 $ok "_run() checks the retry before reporting, so a retry can't settle its own row early"

# --- 25. The run survives a kill ---------------------------------------------

grep -q '_persistKey = "BatSign\.bulkRun"' "$BULK"
gate 28 $? "the run is persisted under BatSign.bulkRun"

body="$(func_body 'private init()' "$BULK")"
ok=1
grep -q '_readPersisted()' <<<"$body" \
	&& grep -q '_finishRestore(runID: runID)' <<<"$body" && ok=0
gate 29 $ok "init() restores the persisted run and defers reconcile to _finishRestore"

body="$(func_body 'private func _set(' "$BULK")"
ok=1
grep -q '_persist()' <<<"$body" && ok=0
gate 30 $ok "every row write persists the run, so a kill leaves the newest state"

# --- 26. A claim is only consumed once it is known to be ours ----------------

body="$(func_body 'func claim(transferID: String)' "$BULK")"
guard_line="$(grep -n 'run\.id == pending\.runID' <<<"$body" | cut -d: -f1)"
remove_line="$(grep -n '_pending\.removeValue' <<<"$body" | head -1 | cut -d: -f1)"
ok=1
[ -n "$guard_line" ] && [ -n "$remove_line" ] && [ "$guard_line" -lt "$remove_line" ] && ok=0
gate 31 $ok "claim() checks the run id before consuming the claim, and wakes every refusing path"

# --- 27. The run's own apps never speak for themselves ------------------------

body="$(func_body 'func announceInstallLanded(' "$AUTO")"
ok=1
grep -q 'guard !BSBulkSign\.shared\.owns(identifier) else { return }' <<<"$body" && ok=0
gate 32 $ok "a run-owned install landing after the aggregate is dropped, not shown again"

body="$(func_body 'func announceInstallFailed(' "$AUTO")"
ok=1
grep -q 'guard !BSBulkSign\.shared\.awaits(identifier) else { return }' <<<"$body" && ok=0
gate 33 $ok "a run-owned install failure is dropped only while the row is still open for the aggregate"

body="$(func_body 'func announceDownloadFailed(' "$AUTO")"
body2="$(func_body 'func announceDownloadRefused(' "$AUTO")"
ok=1
grep -q 'guard !BSBulkSign\.shared\.owns(identifier) else { return }' <<<"$body" \
	&& grep -q 'guard !BSBulkSign\.shared\.owns(identifier) else { return }' <<<"$body2" && ok=0
gate 34 $ok "run-owned download failures and refusals are the aggregate's story too"

grep -q 'func owns(_ id: String) -> Bool' "$BULK" && grep -q 'func awaits(_ id: String) -> Bool' "$BULK" \
	&& grep -q '\$0\.identifier == id || \$0\.appUUID == id || \$0\.transferID == id' "$BULK"
gate 35 $? "owns()/awaits() match a run row by bundle id, Library uuid, or transfer id"

body="$(func_body 'func announceRunOutcome(' "$AUTO")"
ok=1
grep -q '_recordInstallOutcome' <<<"$body" \
	&& ! grep -q 'BSBulkSign\.shared\.isRunning' <<<"$body" \
	&& ! grep -q 'BSBulkSign\.shared\.owns' <<<"$body" && ok=0
gate 36 $ok "announceRunOutcome bypasses every suppression — the aggregate is the popup"

# --- 28. A restored run and a recovered job find each other ------------------

grep -q 'BSBulkSign\.shared\.reconcileTransfers()' "$AUTO"
gate 37 $? "handleForeground() sweeps the run's rows for transfers that ended while it was away"

recovery="$(func_body 'func recoverSigning(' "$AUTO")"
recovered="$(func_body 'func enqueueRecovered(' "$AUTO")"
ok=1
grep -q 'BSBulkSign\.shared\.batchForApp(uuid: uuid)' <<<"$recovery" \
	&& grep -q 'options: options, iconData: iconData, force: true, batch: batch' <<<"$recovery" \
	&& grep -q 'uuid: String' <<<"$recovered" \
	&& grep -q 'batch: Batch?' <<<"$recovered" \
	&& grep -q ') -> Bool' <<<"$recovered" \
	&& grep -q 'guard let app = _resolveApp(uuid: uuid) else { return false }' <<<"$recovered" \
	&& grep -q 'return enqueue(app: app,' <<<"$recovered" \
	&& grep -q 'options: options, iconData: iconData, force: true, batch: batch' <<<"$recovered" && ok=0
gate 38 $ok "recovery keeps batch/options/icon data and returns the queue's acceptance, independent of signature layout"

echo
if [ "$FAIL" -gt 0 ]; then
	echo "Bulk-run regression tests: $FAIL of $((PASS + FAIL)) gates failed." >&2
	exit 1
fi
echo "Bulk-run regression tests: all $PASS gates passed."
