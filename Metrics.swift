import AppKit

struct CPU {
    private var previous: [UInt32]?
    mutating func sample() -> Double? {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: load) / 4)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let t = load.cpu_ticks
        let current = [t.0,t.1,t.2,t.3]
        defer { previous = current }
        guard let previous else { return nil }
        let delta = zip(current,previous).map { Double($0 &- $1) }
        let total = delta.reduce(0,+)
        return total > 0 ? 100 * (1 - delta[Int(CPU_STATE_IDLE)] / total) : nil
    }
}

struct AppUsage: Identifiable {
    let id: pid_t
    let name: String
    let icon: NSImage?
    let bytes: UInt64

    @MainActor static func largest() -> [AppUsage] {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        let roots = Set(apps.map(\.processIdentifier))
        var pids = [pid_t](repeating: 0, count: max(0, Int(proc_listallpids(nil, 0))) + 128)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        var parents = [pid_t:pid_t]()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        for pid in pids.prefix(max(0,Int(count))) where pid > 1 {
            var info = proc_bsdinfo()
            if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size && info.pbi_uid == getuid() {
                parents[pid] = pid_t(info.pbi_ppid)
            }
        }
        var totals = [pid_t:UInt64]()
        for pid in parents.keys {
            var root = pid
            var seen = Set<pid_t>()
            while !roots.contains(root), let parent = parents[root], seen.insert(root).inserted {
                root = parent
            }
            guard roots.contains(root) else { continue }
            var usage = rusage_info_v2()
            let ok = withUnsafeMutablePointer(to: &usage) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, UnsafeMutableRawPointer($0).assumingMemoryBound(to: rusage_info_t?.self))
            }
            if ok == 0 { totals[root, default: 0] += usage.ri_phys_footprint }
        }
        return apps.compactMap { app -> AppUsage? in
            guard let bytes = totals[app.processIdentifier], bytes > 0 else { return nil }
            return AppUsage(id: app.processIdentifier, name: app.localizedName ?? "Unknown app", icon: app.icon, bytes: bytes)
        }.sorted { $0.bytes > $1.bytes }.prefix(3).map { $0 }
    }
}
