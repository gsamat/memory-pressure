import Darwin
import Dispatch

enum PressureLevel {
    case normal, warning, critical

    init?(flags: DispatchSource.MemoryPressureEvent, current: () -> Self? = { nil }) {
        switch flags {
        case .normal: self = .normal
        case .warning: self = .warning
        case .critical: self = .critical
        case []: return nil
        default:
            if let level = current() {
                self = level
            } else if flags.contains(.critical) {
                self = .critical
            } else if flags.contains(.warning) {
                self = .warning
            } else if flags.contains(.normal) {
                self = .normal
            } else {
                return nil
            }
        }
    }

    static func current() -> Self? {
        // XNU exposes the same NOTE_MEMORYSTATUS_PRESSURE_* flags via this sysctl.
        var flags: UInt32 = 0
        var size = MemoryLayout.size(ofValue: flags)
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &flags, &size, nil, 0) == 0 else {
            return nil
        }
        return Self(flags: .init(rawValue: UInt(flags)))
    }
}

struct PressureState {
    private(set) var level: PressureLevel?
    private var episodePeak: PressureLevel = .normal

    mutating func update(_ level: PressureLevel) -> Bool {
        self.level = level
        switch level {
        case .normal:
            episodePeak = .normal
            return false
        case .warning where episodePeak == .normal, .critical where episodePeak != .critical:
            episodePeak = level
            return true
        default:
            return false
        }
    }
}

// XNU doc/vm/memorystatus_notify.md: falling warning threshold = 1.2 × 0.5.
// This is the gap in non-compressed memory, not a sum of process footprints.
struct RecoveryEstimate {
    static func gap(nonCompressed: UInt64, compressor: UInt64, pageSize: UInt64) -> UInt64 {
        let target = ((nonCompressed + compressor) * 3 + 4) / 5
        return (max(target, nonCompressed) - nonCompressed) * pageSize
    }

    let freeBytes: UInt64
    let gapBytes: UInt64

    static func current() -> Self? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: stats) / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        // HOST_VM_INFO64 already includes speculative pages in free_count.
        let pages = UInt64(stats.active_count) + UInt64(stats.inactive_count) + UInt64(stats.free_count)
        let pageSize = UInt64(vm_kernel_page_size)
        // Match vm_stat's "Pages free", excluding speculative cache.
        let free = stats.free_count - min(stats.free_count, stats.speculative_count)
        return Self(freeBytes: UInt64(free) * pageSize,
                    gapBytes: gap(nonCompressed: pages, compressor: UInt64(stats.compressor_page_count),
                                  pageSize: pageSize))
    }
}
