#!/usr/bin/env python3
"""Execute actual watchdog/adoption methods with gated daemon and timer boundaries."""
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / 'BatSign/Backend/Observable/DownloadManager.swift').read_text()


def declaration(marker):
    start = source.index(marker)
    opening = source.index('{', start)
    depth, end = 1, opening + 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]


methods = '\n'.join(declaration(marker) for marker in [
    'private func _armStallCheck(', 'private func _stallCheckFired(',
    'func adoptRunningTransfers()', 'private func _registerRestoredProgress('
])
# Only service boundaries change: virtualize scheduling, daemon task type, and logs.
methods = methods.replace('private func ', 'func ').replace('URLSessionDownloadTask', 'DaemonDownloadTask')
methods = methods.replace('DispatchQueue.main.asyncAfter(deadline: .now() + max(delay, 1), execute: work)',
                          'scheduler.schedule(work, delay: max(delay, 1))')
methods = re.sub(r'^.*Self\.log\.(?:notice|error)\(.*\n', '', methods, flags=re.MULTILINE)
support = r'''
import Foundation

@MainActor final class VirtualScheduler {
 var pending: [(DispatchWorkItem, TimeInterval)] = []
 var delays: [TimeInterval] = []
 func schedule(_ work: DispatchWorkItem, delay: TimeInterval) { pending.removeAll { $0.0.isCancelled }; pending.append((work, delay)); delays.append(delay) }
 func fire() { let (work, _) = pending.removeFirst(); work.perform() }
}
@MainActor final class DaemonDownloadTask {
 enum State { case running, suspended, completed }
 var state: State = .running
 var taskDescription: String?
 var originalRequest: URLRequest?
 var currentRequest: URLRequest? { originalRequest }
 var countOfBytesReceived: Int64 = 0
 var countOfBytesExpectedToReceive: Int64 = 0
 var cancels = 0
 var resumes = 0
 init(_ url: URL, id: String) { originalRequest = URLRequest(url: url); taskDescription = id }
 func cancel() { cancels += 1; state = .completed }
 func resume() { resumes += 1; state = .running }
}
@MainActor final class DaemonSession {
 var tasks: [DaemonDownloadTask] = []
 var polls = 0
 var replacements = 0
 var gated = false
 var gate: CheckedContinuation<Void, Never>?
 var allTasks: [Any] {
  get async {
   polls += 1
   if gated { await withCheckedContinuation { gate = $0 } }
   return tasks
  }
 }
 func release() { gated = false; gate?.resume(); gate = nil }
 func downloadTask(with url: URL) -> DaemonDownloadTask {
  replacements += 1
  let task = DaemonDownloadTask(url, id: "replacement"); tasks.append(task); return task
 }
}
@MainActor final class Download {
 let id: String
 let url: URL
 var bundleID: String?
 var task: DaemonDownloadTask?
 var bytesDownloaded: Int64 = 0
 var totalBytes: Int64 = 0
 var expectedBytes: Int64 { totalBytes }
 var progress: Double = 0
 var transferProgress: Double { progress }
 var cardName: String { id }
 var liveID: String { id }
 var backgroundNoByteChecks = 0
 var didRetryInBackground = false
 init(id: String, url: URL, bundleID: String? = nil, displayName: String? = nil,
      signingOptions: String? = nil, signingIconData: Data? = nil, artworkURL: URL? = nil) {
  self.id = id; self.url = url; self.bundleID = bundleID
 }
}
struct Pending { let transferID: String; let bundleID: String?; let name: String?; let signingOptions: String?; let signingIconData: Data?; let artworkURL: URL? }
struct BSJobJournal {
 static let shared = BSJobJournal()
 func pending(transferID: String?, url: URL) -> Pending? { nil }
}
enum CompressionMode { case stored; var label: String { "stored" } }
enum LiveStatus {
 enum Phase { case downloading }
 static func update(phase: Phase, appName: String, progress: Double, detail: String, progressKnown: Bool = false, force: Bool, appID: String, mode: String) {}
 static func begin(appID: String, appName: String, detail: String, queued: Int, bundleID: String?, mode: String) {}
}
@MainActor final class DownloadManager {
 nonisolated static let stallDeadline: TimeInterval = 60
 var downloads: [Download] = []
 var _stallChecks: [String: DispatchWorkItem] = [:]
 var _lastByteAt: [String: Date] = [:]
 let scheduler = VirtualScheduler()
 let backgroundSession = DaemonSession()
 var sweeps = 0
 var failures = 0
 var dropped = 0
 var registered = 0
 func _ensureStallSweep() { sweeps += 1 }
 func _fail(_ download: Download, reason: String) { failures += 1 }
 func _drop(_ download: Download) { dropped += 1; downloads.removeAll { $0 === download } }
 func register(_ download: Download) { registered += 1 }
 func _updateBackgroundAudioState() {}
 static func transferDetail(_ download: Download) -> String { "bytes" }
PRODUCTION_METHODS
}
@main struct WatchdogTests {
 @MainActor static func until(_ label: String, _ condition: () -> Bool) async {
  for _ in 0..<2000 {
   if condition() { return }
   try? await Task.sleep(nanoseconds: 1_000_000)
  }
  fatalError("Timed out: \(label)")
 }
 @MainActor static func main() async {
  let url = URL(string: "https://local.invalid/package.ipa")!
  let manager = DownloadManager()
  let download = Download(id: "owned", url: url)
  let task = DaemonDownloadTask(url, id: download.id)
  manager.downloads = [download]; manager.backgroundSession.tasks = [task]
  manager._registerRestoredProgress(for: download, task: task)
  precondition(manager.scheduler.delays == [60], "Initial zero-byte attachment must arm")
  manager.backgroundSession.gated = true
  manager.scheduler.fire()
  await until("daemon gate") { manager.backgroundSession.gate != nil }
  precondition(manager.scheduler.pending.isEmpty && task.cancels == 0)
  manager.backgroundSession.release()
  await until("first reconciliation") { download.backgroundNoByteChecks == 1 }
  precondition(manager.scheduler.pending.count == 1, "Reconciliation must schedule exactly one budgeted check")
  for count in 2...7 {
   manager.scheduler.fire()
   await until("reconciliation \(count)") { download.backgroundNoByteChecks == count }
   precondition(manager.scheduler.pending.count == (count <= 6 ? 1 : 0), "Zero-byte watchdog rearmed beyond its six-check budget")
  }
  for count in 8...10 {
   manager._stallCheckFired(id: download.id)
   await until("extra firing \(count)") { download.backgroundNoByteChecks == count }
   precondition(manager.scheduler.pending.isEmpty, "Exhausted diagnostics must not create more timers")
  }
  precondition(manager.scheduler.delays == [60] + Array(repeating: 45.0, count: 6))
  precondition(download.task === task && manager.downloads.first === download)
  precondition(task.cancels == 0 && manager.backgroundSession.replacements == 0 && manager.failures == 0 && manager.dropped == 0)
  print("PASS: gated daemon ownership; >6 zero-byte firings stop scheduling without cancellation, duplicates or dropped rows")

  let adoption = DownloadManager()
  let adoptedTask = DaemonDownloadTask(url, id: "adopted")
  adoption.backgroundSession.tasks = [adoptedTask]
  await adoption.adoptRunningTransfers()
  precondition(adoption.scheduler.delays == [60] && adoption.downloads.count == 1 && adoption.registered == 1)
  precondition(adoption.downloads[0].task === adoptedTask)
  await adoption.adoptRunningTransfers()
  precondition(adoption.downloads.count == 1 && adoption.scheduler.delays == [60, 60])
  print("PASS: new and existing adoption still arm first-byte diagnostics and attach one task")

  let progress = DownloadManager()
  let moving = Download(id: "moving", url: url)
  let movingTask = DaemonDownloadTask(url, id: "moving")
  movingTask.countOfBytesReceived = 25; movingTask.countOfBytesExpectedToReceive = 100
  progress.downloads = [moving]; progress.backgroundSession.tasks = [movingTask]
  progress._stallCheckFired(id: moving.id)
  await until("positive-byte reconciliation") { moving.bytesDownloaded == 25 }
  precondition(moving.totalBytes == 100 && moving.progress == 0.25 && progress._lastByteAt[moving.id] != nil && progress.sweeps == 1)
  precondition(!progress.scheduler.delays.contains(60), "Positive bytes must use the mid-transfer sweep, not implicitly rearm first-byte checks")
  if !progress.scheduler.pending.isEmpty { progress.scheduler.fire() }
  precondition(progress.scheduler.pending.isEmpty && movingTask.cancels == 0 && progress.backgroundSession.replacements == 0)
  print("PASS: reconciled positive bytes seed progress and mid-transfer sweep; later first-byte firing is inert")

  let absent = DownloadManager()
  let orphan = Download(id: "orphan", url: url); absent.downloads = [orphan]
  absent._stallCheckFired(id: orphan.id)
  await until("one missing-daemon replacement") { absent.backgroundSession.replacements == 1 }
  precondition(orphan.didRetryInBackground && orphan.task?.resumes == 1)
  absent.backgroundSession.tasks = []
  absent.scheduler.fire()
  await until("bounded missing-daemon failure") { absent.dropped == 1 }
  precondition(absent.backgroundSession.replacements == 1 && absent.failures == 1 && absent.downloads.isEmpty)
  print("PASS: genuinely missing daemon task retains one replacement then terminal failure")
 }
}
'''
with tempfile.TemporaryDirectory(prefix='batsign-first-byte-') as directory:
    work = Path(directory)
    swift = work / 'WatchdogTests.swift'
    swift.write_text(support.replace('PRODUCTION_METHODS', methods))
    binary = work / 'tests'
    subprocess.run(['swiftc', '-parse-as-library', str(swift), '-o', str(binary)], check=True, timeout=60)
    subprocess.run([str(binary)], check=True, timeout=15)
