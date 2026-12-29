import SwiftUI
import IOKit.ps

struct Battery {
    var charge = "Unavailable"
    var state = "Unavailable"
    var time = "Unavailable"
    var plugged = false
    static func duration(_ minutes: Int) -> String {
        if minutes < 0 || minutes >= 65535 { return "Calculating…" }
        return minutes < 60 ? "\(minutes) min" : "\(minutes/60) hr \(minutes%60) min"
    }
    init() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [AnyObject] else { return }
        for source in sources {
            guard let d = IOPSGetPowerSourceDescription(info,source)?.takeUnretainedValue() as? [String:Any],
                  d["Type"] as? String == "InternalBattery" else { continue }
            if let value = d["Current Capacity"] as? Int, let max = d["Max Capacity"] as? Int, max > 0 {
                charge = "\(100*value/max)%"
            }
            plugged = d["Power Source State"] as? String == "AC Power"
            let charging = d["Is Charging"] as? Bool == true
            state = charging ? "Charging" : plugged ? (charge == "100%" ? "Fully charged" : "Plugged in, not charging") : "On battery"
            time = plugged && !charging ? "On power adapter" : Self.duration(d[plugged ? "Time to Full Charge" : "Time to Empty"] as? Int ?? -1)
            break
        }
    }
}

struct Health: Sendable {
    var condition = "Unavailable"
    var capacity = "Unavailable"
    var cycles = "Unavailable"
    static func read() -> Health {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        task.arguments = ["SPPowerDataType","-json"]
        task.standardOutput = pipe
        do {
            try task.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String:[[String:Any]]],
                  let d = json["SPPowerDataType"]?.compactMap({ $0["sppower_battery_health_info"] as? [String:Any] }).first else { return Health() }
            let health = d["sppower_battery_health"] as? String ?? "Unavailable"
            return Health(condition: health == "Good" ? "Normal" : health,
                          capacity: d["sppower_battery_health_maximum_capacity"] as? String ?? "Unavailable",
                          cycles: (d["sppower_battery_cycle_count"] as? NSNumber)?.stringValue ?? "Unavailable")
        } catch { return Health() }
    }
}

struct Network {
    typealias Counters = (down: UInt64, up: UInt64)
    var previous = [UInt32:Counters]()
    var last = ProcessInfo.processInfo.systemUptime
    var down = "Measuring…", up = "Measuring…"
    static func rate(_ bytes: UInt64, _ seconds: Double) -> String {
        let speed = Double(bytes) / seconds
        if speed >= 1e6 { return String(format: "%.2f MB/s",speed/1e6) }
        if speed >= 1000 { return String(format: "%.1f KB/s",speed/1000) }
        return String(format: "%.0f B/s",speed)
    }
    mutating func update() {
        var mib: [Int32] = [CTL_NET,PF_ROUTE,0,0,NET_RT_IFLIST2,0]
        var length = 0
        guard sysctl(&mib,6,nil,&length,nil,0) == 0 else { down = "Unavailable"; up = down; return }
        var data = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib,6,&data,&length,nil,0) == 0 else { down = "Unavailable"; up = down; return }
        var current = [UInt32:Counters]()
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset + 4 <= length {
                let size = Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                guard size >= 4, offset+size <= length else { break }
                defer { offset += size }
                guard raw[offset+3] == RTM_IFINFO2, size >= MemoryLayout<if_msghdr2>.size else { continue }
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                let index = UInt32(header.ifm_index)
                var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                guard let ptr = if_indextoname(index,&name), String(cString: ptr).hasPrefix("en") else { continue }
                current[index] = (header.ifm_data.ifi_ibytes,header.ifm_data.ifi_obytes)
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        defer { previous = current; last = now }
        guard !current.isEmpty else { down = "Unavailable"; up = down; return }
        guard !previous.isEmpty, now > last else { return }
        var rx: UInt64 = 0, tx: UInt64 = 0
        for (key,value) in current {
            guard let old = previous[key] else { continue }
            if value.down >= old.down { rx += value.down - old.down }
            if value.up >= old.up { tx += value.up - old.up }
        }
        down = Self.rate(rx,now-last)
        up = Self.rate(tx,now-last)
    }
}

struct Disk {
    var total: Int64 = 0, free: Int64 = 0
    init() {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        if let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey,.volumeAvailableCapacityKey]),
           let capacity = values.volumeTotalCapacity, let available = values.volumeAvailableCapacity {
            total = Int64(capacity)
            free = Int64(available)
        }
    }
    func format(_ value: Int64) -> String { total > 0 ? String(format:"%.1f GB",Double(value)/1e9) : "Unavailable" }
}

@MainActor
final class Details: ObservableObject {
    @Published var tab = "Battery"
    @Published var battery = Battery()
    @Published var health: Health?
    @Published var network = Network()
    @Published var disk = Disk()
    private var timer: Timer?
    lazy var window: NSWindow = {
        let w = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 420,height: 330), styleMask: [.titled,.closable,.miniaturizable], backing: .buffered, defer: false)
        w.title = "Computa Stats"
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: DetailsView(model: self))
        w.center()
        return w
    }()
    func show() {
        tab = "Battery"
        battery = Battery()
        disk = Disk()
        network = Network()
        network.update()
        Task {
            health = await Task.detached(priority: .utility) { Health.read() }.value
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(timeInterval: 1, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    @objc func tick() {
        guard window.isVisible else { timer?.invalidate(); return }
        if tab == "Network" { network.update() }
        if tab == "Battery" { battery = Battery() }
        if tab == "Storage" { disk = Disk() }
    }
}

struct DetailsView: View {
    @ObservedObject var model: Details
    func line(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit().fontWeight(.medium)
        }
    }
    func hero(_ symbol: String, _ text: String, _ tint: Color) -> some View {
        HStack {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).monospacedDigit()
        }.font(.system(size: 25, weight: .semibold, design: .rounded))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Category", selection: $model.tab) {
                ForEach(["Battery","Network","Storage"], id: \.self) { Text($0) }
            }.labelsHidden().pickerStyle(.segmented)
                .onChange(of: model.tab) { _, tab in
                    if tab == "Network" { model.network = Network(); model.network.update() }
                }
            switch model.tab {
            case "Battery":
                let b = model.battery
                HStack {
                    hero(b.plugged ? "powerplug.fill" : "bolt.fill", b.charge, .mint)
                    Spacer()
                    Text(b.state)
                }
                line(b.plugged ? "Time to full" : "Estimated time left", b.time)
                Divider()
                line("Battery health", model.health?.condition ?? "Checking…")
                line("Maximum capacity", model.health?.capacity ?? "Checking…")
                line("Cycle count", model.health?.cycles ?? "Checking…")
                Text("Time estimates change with your workload.").font(.callout).foregroundStyle(.secondary)
            case "Network":
                Text("Download").font(.headline)
                hero("arrow.down.circle.fill",model.network.down,.cyan)
                Divider()
                Text("Upload").font(.headline)
                hero("arrow.up.circle.fill",model.network.up,.mint)
                Text("Live Wi-Fi and Ethernet traffic in bytes per second.").font(.callout).foregroundStyle(.secondary)
            default:
                let disk = model.disk
                Text("Startup disk").font(.headline)
                hero("internaldrive.fill", disk.total > 0 ? disk.format(disk.free) + " free" : "Unavailable", .cyan)
                if disk.total > 0 {
                    ProgressView(value: Double(disk.total-disk.free), total: Double(disk.total))
                    line("Used", disk.format(disk.total-disk.free))
                    line("Total capacity", disk.format(disk.total))
                    Text("Free space excludes storage macOS could reclaim.").font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }.padding(22).frame(width: 420, height: 330, alignment: .topLeading)
        .background(LinearGradient(colors: [Color(red: 0.14,green: 0.18,blue: 0.24), Color(red: 0.055,green: 0.065,blue: 0.085)], startPoint: .topLeading,endPoint: .bottomTrailing))
        .environment(\.colorScheme,.dark)
    }
}
