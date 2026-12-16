import Darwin
import Foundation

enum PressureSnapshot {
    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Memory Pressure", isDirectory: true)
    static let latest = directory.appendingPathComponent("Latest.txt")

    static func capture(_ level: PressureLevel, at date: Date, in directory: URL) throws {
        let timestamp = ISO8601DateFormatter().string(from: date)
        let swap = describeSwap()
        let processes = collectProcesses()
        let report = """
            \(timestamp) | \(String(describing: level).uppercased())
            \(swap)

            \(processes)
            """
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try report.write(to: directory.appendingPathComponent(latest.lastPathComponent),
                         atomically: true, encoding: .utf8)
    }

    private static func describeSwap() -> String {
        var swap = xsw_usage()
        var size = MemoryLayout.size(ofValue: swap)
        guard sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 else {
            return "Swap: unavailable"
        }
        let gibibyte = Double(1 << 30)
        return String(format: "Swap: %.1f GiB used / %.1f GiB allocated",
                      Double(swap.xsu_used) / gibibyte, Double(swap.xsu_total) / gibibyte)
    }

    private static func collectProcesses() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/top")
        process.arguments = ["-l", "1", "-n", "15", "-o", "mem",
                             "-stats", "pid,command,mem", "-ncols", "120"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        do {
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        } catch {
            return "Process snapshot unavailable: \(error.localizedDescription)"
        }
    }
}
