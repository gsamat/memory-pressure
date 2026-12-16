import Foundation

import Dispatch
import Darwin

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        print("FAIL: \(message)")
        exit(EXIT_FAILURE)
    }
}

expect(PressureLevel(flags: .normal) == .normal, "normal clears the alert")
expect(PressureLevel(flags: .warning) == .warning, "warning selects the yellow alert")
expect(PressureLevel(flags: .critical) == .critical, "critical selects the red alert")
expect(PressureLevel(flags: []) == nil, "an empty notification does not clear the last known state")
expect(PressureLevel(flags: [.warning, .critical], current: { .warning }) == .warning,
       "a coalesced notification uses the current kernel level")
expect(PressureLevel(flags: [.warning, .critical]) == .critical,
       "without a kernel reading a coalesced alert keeps its highest severity")

var state = PressureState()
expect(!state.update(.normal), "starting healthy does not take a snapshot")
expect(state.update(.warning), "entering warning takes a snapshot")
expect(state.level == .warning, "entering warning updates the indicator")
expect(!state.update(.warning), "repeated warnings do not take more snapshots")
expect(state.update(.critical), "escalation takes a new snapshot")
expect(!state.update(.warning), "recovery through warning preserves the critical snapshot")
expect(state.level == .warning, "partial recovery updates the indicator")
expect(!state.update(.normal), "recovery does not overwrite the snapshot")
expect(state.level == .normal, "recovery clears the indicator")
expect(state.update(.warning), "a new episode takes a fresh snapshot")

print("Pressure tests passed")

let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: directory) }
let eventTime = Date(timeIntervalSince1970: 1_700_000_000)
try PressureSnapshot.capture(.warning, at: eventTime, in: directory)
let report = directory.appendingPathComponent("Latest.txt")
expect(FileManager.default.fileExists(atPath: report.path), "an alert writes a snapshot")

let warning = try String(contentsOf: report, encoding: .utf8)
expect(warning.contains("2023-11-14T22:13:20Z"), "the snapshot records when the episode was detected")
expect(warning.contains("WARNING"), "the snapshot records the pressure level")
expect(warning.contains("PhysMem:") && warning.contains("PID") && warning.contains("MEM"),
       "the snapshot contains system memory and process footprints")
try PressureSnapshot.capture(.critical, at: eventTime, in: directory)
let critical = try String(contentsOf: report, encoding: .utf8)
expect(critical.contains("CRITICAL") && !critical.contains("WARNING"),
       "escalation replaces the older snapshot")
print("Snapshot tests passed")

let totals = Usage.ranked([
    Usage(pid: 2, parent: 1, bytes: 10), Usage(pid: 3, parent: 2, bytes: 20),
    Usage(pid: 4, parent: 3, bytes: 30), Usage(pid: 5, parent: 2, bytes: 40),
    Usage(pid: 6, parent: 1, bytes: 90), Usage(pid: 7, parent: 7, bytes: 100)
], apps: [2, 5])
expect(totals.count == 2 && totals[0].pid == 2 && totals[0].bytes == 60 &&
       totals[0].count == 3 && totals[1].bytes == 40, "group by nearest app, skip cycles and orphans")
expect(Usage.sample().contains { $0.pid == getpid() && $0.bytes > 0 }, "sample own footprint")
print("Usage tests passed")

expect(RecoveryEstimate.gap(nonCompressed: 50, compressor: 50, pageSize: 16384) == 163840, "warning recovery deficit")
expect(RecoveryEstimate.gap(nonCompressed: 60, compressor: 40, pageSize: 4096) == 0, "at recovery threshold")
expect(RecoveryEstimate.gap(nonCompressed: 80, compressor: 20, pageSize: 4096) == 0, "above threshold")
expect(RecoveryEstimate.current() != nil, "read VM counters")
print("Recovery tests passed")
