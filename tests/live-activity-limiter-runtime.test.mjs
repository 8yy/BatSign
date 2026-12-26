import test, { after } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

// Compile the actual limiter, including its owned state and reset paths. Only
// the clock/sleep and unavailable ActivityKit boundary are replaced; no limiter
// decisions are reimplemented in this harness.
const source = readFileSync(new URL('../BatSign/Backend/LiveActivity/LiveActivityController.swift', import.meta.url), 'utf8');
function between(start, end) {
  const first = source.indexOf(start);
  const last = source.indexOf(end, first);
  assert.ok(first >= 0 && last > first, `production extraction: ${start}`);
  return source.slice(first, last);
}
const ownedState = between('\tprivate var pending:', '\t/// Every name the card currently up answers to.');
const pump = between('\tprivate func enqueue(_ state:', '\t/// Every live state carries the moment it stops being true,');
const takeDown = between('\tprivate func takeDown(', '\t/// Keep the run\'s own card up between its apps.');
const resultReset = between('\t\tactivity = nil\n\t\tlastState = state', '\n\t\t// A previous result goes now rather than at the end of its own hold.');
const gap = between('\tprivate func currentGap()', '\t/// When the last state went out, for the pump\'s rate limit.');
const declarations = ['lastPushedAt', 'lastPushedPhase'].map(name => {
  const line = source.split('\n').find(line => line.includes(`private var ${name}:`));
  assert.ok(line, `production declaration: ${name}`);
  return line;
}).join('\n');
const production = `${ownedState}\n${declarations}\n${gap}\n${pump}\n${takeDown}`
  .replaceAll('Task.sleep(', 'Clock.sleep(')
  .replaceAll('Date()', 'Clock.now');
const directory = mkdtempSync(join(tmpdir(), 'batsign-live-limiter-'));
after(() => rmSync(directory, { recursive: true, force: true }));
const fixture = `import Foundation

struct DownloadActivityAttributes {
 struct ContentState {
  enum Phase: String { case downloading, unpacking, signing, installing, finished, failed
   var isActive: Bool { self != .finished && self != .failed }
  }
  var phase: Phase = .downloading
  var progress: Double = 0
  var progressKnown: Bool? = true
  var wave: Double? = 0
  var detail: String = ""
 }
}
typealias State = DownloadActivityAttributes.ContentState

// A virtual deadline queue, not a wall-clock speedup. Each call parks until the
// test advances the clock or production cancels the owning Swift task.
@MainActor enum Clock {
 static var now = Date(timeIntervalSinceReferenceDate: 1000)
 struct Wait { let deadline: Date; let continuation: CheckedContinuation<Void, Error> }
 static var waits: [UUID: Wait] = [:]
 static var requests = 0
 static var timerWakes = 0
 static var cancellations = 0
 static func sleep(nanoseconds: UInt64) async throws {
  let id = UUID()
  requests += 1
  try await withTaskCancellationHandler {
   try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
    if Task.isCancelled { cancellations += 1; continuation.resume(throwing: CancellationError()); return }
    waits[id] = Wait(deadline: now.addingTimeInterval(Double(nanoseconds) / 1_000_000_000), continuation: continuation)
   }
  } onCancel: {
   Task { @MainActor in
    if let wait = waits.removeValue(forKey: id) {
     cancellations += 1
     wait.continuation.resume(throwing: CancellationError())
    }
   }
  }
 }
 static func advance(to date: Date) {
  now = date
  let ready = waits.filter { $0.value.deadline <= now }
  for (id, wait) in ready {
   waits.removeValue(forKey: id)
   timerWakes += 1
   wait.continuation.resume()
  }
 }
 static func nextDeadline() -> Date? { waits.values.map(\\.deadline).min() }
}

@MainActor final class Activity<Attributes> {
 enum Status { case active, stale, ended }
 var activityState = Status.active
 var updates: [State] = []
 var holdUpdate = false
 var held: CheckedContinuation<Void, Never>?
 var inFlight = 0
 var maxInFlight = 0
 var ended = false
 var callsAfterEnd = 0
 func update(_ state: State) async {
  if ended { callsAfterEnd += 1 }
  updates.append(state)
  inFlight += 1
  maxInFlight = max(maxInFlight, inFlight)
  if holdUpdate { await withCheckedContinuation { held = $0 } }
  inFlight -= 1
 }
 func releaseUpdate() { holdUpdate = false; held?.resume(); held = nil }
}

@MainActor final class Pump {
 var activity: Activity<DownloadActivityAttributes>?
 var lastState: State?
 var jobStartedAt: Date?
 var lastMeasuredAt: Date?
 var jobIsActive = true
 var reviveAttemptedPhase: State.Phase?
 var aliases: Set<String> = []
 var beatStopped = false
 func content(_ state: State) -> State { state }
 func stopBeat() { beatStopped = true }
 func end(_ current: Activity<DownloadActivityAttributes>, immediately: Bool) { current.ended = true }
 ${production.replaceAll('private ', '')}
 func retireForTest(_ current: Activity<DownloadActivityAttributes>, state: State) {
  ${resultReset}
  current.ended = true
 }
}

struct Failure: Error, CustomStringConvertible { let description: String }
@MainActor func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
 if !condition() { throw Failure(description: message) }
}
@MainActor func until(_ label: String, _ condition: () -> Bool) async throws {
 for _ in 0..<10000 {
  if condition() { return }
  await Task.yield()
 }
 throw Failure(description: "scheduler did not reach " + label)
}
@MainActor func settle() async { for _ in 0..<150 { await Task.yield() } }
@MainActor func ready(age: TimeInterval = 0) -> (Pump, Activity<DownloadActivityAttributes>) {
 let pump = Pump(), card = Activity<DownloadActivityAttributes>()
 pump.activity = card
 pump.jobStartedAt = Clock.now.addingTimeInterval(-age)
 pump.lastPushedAt = Clock.now
 pump.lastPushedPhase = .downloading
 return (pump, card)
}
@MainActor func park(_ pump: Pump, progress: Double = 0.1) async throws {
 pump.enqueue(State(progress: progress))
 try await until("one parked deadline") { !Clock.waits.isEmpty }
}
@MainActor func cleanup(_ pump: Pump, _ card: Activity<DownloadActivityAttributes>) async throws {
 pump.takeDown(card)
 try await until("cancelled teardown") { !pump.isPushing && Clock.waits.isEmpty }
}

@main struct Tests {
 @MainActor static func run(_ scenario: String) async throws {
  switch scenario {
  case "cadence":
   for age in [0.0, 121.0, 601.0] {
    let (pump, card) = ready(age: age)
    let startRequests = Clock.requests, startWakes = Clock.timerWakes
    let start = Clock.now
    let expected = pump.currentGap()
    try await park(pump)
    pump.enqueue(State(progress: 0.5))
    pump.enqueue(State(progress: 0.9))
    for _ in 0..<200 {
     if !card.updates.isEmpty { break }
     guard let deadline = Clock.nextDeadline() else { await settle(); continue }
     Clock.advance(to: deadline.addingTimeInterval(0.000001))
     await settle()
    }
    try expect(card.updates.count == 1 && card.updates[0].progress == 0.9, "deadline must push the latest reading exactly once")
    let count = Clock.requests - startRequests, wakes = Clock.timerWakes - startWakes
    print("gap=\\(expected)s sleep requests=\\(count) timer wakes=\\(wakes)")
    try expect(count == 1 && wakes == 1, "expected one deadline sleep/wake for \\(expected)s gap, got \\(count)/\\(wakes)")
    try expect(Clock.now.timeIntervalSince(start) >= expected, "progress bypassed cadence")
    try await cleanup(pump, card)
   }
  case "phase", "result", "force":
   let (pump, card) = ready(age: 601)
   try await park(pump)
   Clock.advance(to: Clock.now.addingTimeInterval(0.025))
   let moment = Clock.now
   let phase: State.Phase = scenario == "phase" ? .signing : (scenario == "result" ? .finished : .downloading)
   pump.enqueue(State(phase: phase, progress: 0.7), urgent: scenario == "force")
   try await until("urgent update without advancing cadence") { card.updates.count == 1 }
   try expect(card.updates[0].phase == phase, "urgent phase/result was not sent")
   try expect(Clock.now == moment && Clock.timerWakes == 0, "urgent update waited on cadence timer")
   try expect(Clock.cancellations == 1 && Clock.waits.isEmpty, "urgent update left a deadline sleeper behind")
   try await cleanup(pump, card)
  case "latched":
   let (pump, card) = ready(age: 601)
   try await park(pump)
   pump.enqueue(State(phase: .signing, progress: 0.2))
   // An ordinary latest-state reading cannot clear the batch's urgency.
   pump.enqueue(State(phase: .downloading, progress: 0.8))
   try await until("latched urgent latest reading") { card.updates.count == 1 }
   try expect(card.updates[0].progress == 0.8 && Clock.timerWakes == 0, "urgency was not inherited by latest state")
   try await cleanup(pump, card)
  case "birth":
   let pump = Pump(), card = Activity<DownloadActivityAttributes>()
   pump.activity = card
   card.holdUpdate = true
   pump.enqueue(State(progress: 0))
   try await until("birth in flight") { card.held != nil }
   pump.enqueue(State(progress: 0.65))
   card.releaseUpdate()
   try await until("first content free") { card.updates.count == 2 && !pump.isPushing }
   try expect(Clock.requests == 0 && card.updates[1].progress == 0.65, "birth or first reading was throttled")
   try expect(!pump.firstContentIsFree && card.maxInFlight == 1, "first-content exemption or single drain broken")
   try await park(pump, progress: 0.8)
   try await cleanup(pump, card)
  case "teardown", "replacement", "retire":
   let (pump, old) = ready(age: 601)
   try await park(pump)
   if scenario == "retire" { pump.retireForTest(old, state: State(phase: .finished)) }
   else { pump.takeDown(old) }
   let replacement = Activity<DownloadActivityAttributes>()
   if scenario == "replacement" {
    pump.activity = replacement
    pump.enqueue(State(phase: .installing, progress: 0.4))
   }
   try await until("generation wake/handoff") { !pump.isPushing && Clock.waits.isEmpty }
   try expect(Clock.timerWakes == 0 && Clock.cancellations == 1, "generation reset did not cancel deadline")
   try expect(old.updates.isEmpty && old.callsAfterEnd == 0, "stale generation touched old card")
   if scenario == "replacement" {
    try expect(replacement.updates.count == 1 && replacement.updates[0].phase == .installing, "replacement pending state stranded")
    try await cleanup(pump, replacement)
   }
  case "inflight":
   let (pump, old) = ready()
   old.holdUpdate = true
   pump.enqueue(State(phase: .signing))
   try await until("old update suspended") { old.held != nil }
   pump.takeDown(old)
   let replacement = Activity<DownloadActivityAttributes>()
   pump.activity = replacement
   pump.enqueue(State(phase: .installing, progress: 0.9))
   await settle()
   try expect(replacement.updates.isEmpty, "replacement started a concurrent drain")
   old.releaseUpdate()
   try await until("replacement drains after old flight") { !pump.isPushing && replacement.updates.count == 1 }
   try expect(old.updates.count == 1 && old.callsAfterEnd == 0 && old.maxInFlight == 1, "stale drain pushed again")
   try await cleanup(pump, replacement)
  case "phase-finish":
   let (pump, card) = ready(age: 601)
   try await park(pump)
   card.holdUpdate = true
   pump.enqueue(State(phase: .installing))
   try await until("phase delivered before finish") { card.held != nil }
   pump.retireForTest(card, state: State(phase: .finished))
   card.releaseUpdate()
   try await until("finished drain exits") { !pump.isPushing && Clock.waits.isEmpty }
   try expect(card.updates.map(\\.phase) == [.installing] && card.callsAfterEnd == 0, "phase lost before terminal reset or stale touch after finish")
   try expect(pump.lastState?.phase == .finished && Clock.timerWakes == 0, "terminal result overwritten or cadence awaited")
  case "gap-change":
   let (pump, card) = ready(age: 119)
   try await park(pump)
   Clock.advance(to: Clock.nextDeadline()!)
   try await until("widened deadline") { !Clock.waits.isEmpty && Clock.requests == 2 }
   try expect(card.updates.isEmpty && pump.currentGap() == 5, "gap not re-evaluated after job aged while asleep")
   Clock.advance(to: Clock.nextDeadline()!)
   try await until("widened progress") { card.updates.count == 1 && !pump.isPushing }
   try expect(Clock.timerWakes == 2, "gap change caused polling")
   try await cleanup(pump, card)
  case "stale-ended":
   let (pump, card) = ready()
   card.activityState = .stale
   pump.enqueue(State(phase: .signing))
   try await until("stale card refreshed") { !pump.isPushing && card.updates.count == 1 }
   pump.enqueue(State(phase: .signing, progress: 0.1))
   try await until("stale card deadline") { !Clock.waits.isEmpty }
   card.activityState = .ended
   Clock.advance(to: Clock.nextDeadline()!)
   try await until("ended card dropped") { !pump.isPushing }
   try expect(pump.activity == nil && card.updates.count == 1, "ended card received a stale push")
  default: throw Failure(description: "unknown scenario")
  }
 }
 @MainActor static func main() async {
  do { try await run(CommandLine.arguments[1]); print("PASS: " + CommandLine.arguments[1]) }
  catch { print("FAIL: " + String(describing: error)); exit(1) }
 }
}
`;
const file = join(directory, 'limiter.swift'), binary = join(directory, 'limiter');
writeFileSync(file, fixture);
const build = spawnSync('swiftc', ['-parse-as-library', '-swift-version', '6', file, '-o', binary], { encoding: 'utf8', timeout: 60000 });
assert.equal(build.status, 0, build.stderr);

for (const scenario of ['cadence', 'phase', 'result', 'force', 'latched', 'birth', 'teardown', 'replacement', 'retire', 'inflight', 'phase-finish', 'gap-change', 'stale-ended']) {
  test(`extracted production limiter: ${scenario}`, () => {
    const run = spawnSync(binary, [scenario], { encoding: 'utf8', timeout: 15000 });
    assert.equal(run.status, 0, run.stdout + run.stderr);
    console.log(run.stdout.trim());
  });
}
