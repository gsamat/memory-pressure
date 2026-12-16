import Foundation
import Darwin

struct Usage {
    let pid: pid_t
    let parent: pid_t
    let bytes: UInt64

    static func sample() -> [Usage] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var ids = [pid_t](repeating: 0, count: Int(count) + 128)
        let size = Int32(ids.count * MemoryLayout<pid_t>.stride)
        let n = proc_listallpids(&ids, size)
        return ids.prefix(max(0, Int(n))).compactMap { pid in
            var info = proc_bsdshortinfo()
            let length = Int32(MemoryLayout.size(ofValue: info))
            guard pid > 0, proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, length) == length,
                  info.pbsi_uid == getuid() else { return nil }
            var usage = rusage_info_v2()
            let result = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
                }
            }
            guard result == 0 else { return nil }
            return Usage(pid: pid, parent: pid_t(info.pbsi_ppid), bytes: usage.ri_phys_footprint)
        }
    }

    static func ranked(_ rows: [Usage], apps: Set<pid_t>) -> [UsageTotal] {
        let parents = Dictionary(rows.map { ($0.pid, $0.parent) }, uniquingKeysWith: { _, last in last })
        var totals = [pid_t: UsageTotal]()
        for row in rows {
            var id = row.pid
            var visited = Set<pid_t>()
            while !apps.contains(id), let parent = parents[id], visited.insert(id).inserted {
                id = parent
            }
            guard apps.contains(id) else { continue }
            totals[id, default: UsageTotal(pid: id)].add(row.bytes)
        }
        return totals.values.sorted { $0.bytes > $1.bytes }
    }
}

struct UsageTotal {
    let pid: pid_t
    var bytes: UInt64 = 0
    var count = 0
    mutating func add(_ value: UInt64) {
        bytes += value
        count += 1
    }
    var formatted: String {
        bytes >= 1 << 30 ? String(format: "%.2f GB", locale: Locale(identifier: "ru_RU"), Double(bytes) / 1073741824)
                          : String(format: "%.0f MB", Double(bytes) / 1048576)
    }
}
