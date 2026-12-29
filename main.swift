import SwiftUI
import AppKit
import ServiceManagement

let unit = 1073741824.0
func gb(_ n: Double) -> String { String(format: "%.2f GB", n) }

struct Reading {
    var total, apps, wired, compressed: Double
    var swap: Double?
    var pressure: Int32
    var used: Double { apps + wired + compressed }
    var percent: String { String(format: "%.0f%%", min(100, used / total * 100)) }
    var level: (String,Color) {
        switch pressure {
        case 1: return ("Normal", .green)
        case 2: return ("Elevated", .orange)
        case 4: return ("Critical", .red)
        default: return ("Unavailable", .secondary)
        }
    }

    static func sample() -> Reading? {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let page = Double(getpagesize()) / unit
        var swap = xsw_usage()
        var size = MemoryLayout.size(ofValue: swap)
        let ok = sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0
        var pressure: Int32 = 0
        size = MemoryLayout.size(ofValue: pressure)
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &size, nil, 0) != 0 { pressure = 0 }
        // Exclude reclaimable pages. Count the compressor's physical footprint once.
        return Reading(total: Double(ProcessInfo.processInfo.physicalMemory) / unit,
                       apps: max(0, Double(vm.internal_page_count) - Double(vm.purgeable_count)) * page,
                       wired: Double(vm.wire_count) * page,
                       compressed: Double(vm.compressor_page_count) * page,
                       swap: ok ? Double(swap.xsu_used) / unit : nil, pressure: pressure)
    }
}

@MainActor class Monitor: ObservableObject {
    @MainActor let details = Details()
    @Published var cpu: Double?
    @Published var top: [AppUsage] = []
    @Published var reading = Reading.sample()
}

struct LoginControl: View {
    @State private var status = SMAppService.mainApp.status
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Open at Login")
                Spacer()
                Toggle("Open at Login", isOn: Binding(get: { status == .enabled }, set: { enabled in
                let service = SMAppService.mainApp
                failed = false
                do {
                    if enabled { try service.register() }
                    else { try service.unregister() }
                } catch { failed = true }
                status = service.status
            })).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            if failed || status == .requiresApproval {
                Text(status == .requiresApproval ? "Allow Computa Stats in Login Items." : "macOS couldn’t change this setting. Add or remove Computa Stats in Login Items.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
            }
        }
        .onAppear { status = SMAppService.mainApp.status }
    }
}

struct GlossButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(.white).padding(.horizontal, 13).padding(.vertical, 6)
            .background(Capsule().fill(LinearGradient(colors: [.white.opacity(configuration.isPressed ? 0.32 : 0.17), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.7))
    }
}

struct Panel: View {
    @ObservedObject var monitor: Monitor
    func row(_ name: String, _ value: Double, _ color: Color, _ hint: String) -> some View {
        HStack {
            Circle().fill(color.gradient).frame(width: 9, height: 9).shadow(color: color.opacity(0.45), radius: 3)
            Text(name)
            Spacer()
            Text(gb(value)).monospacedDigit().fontWeight(.medium)
        }.help(hint)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("Computa Stats", systemImage: "memorychip").font(.headline)
                Spacer()
                if let r = monitor.reading {
                    Text(r.percent + " used").monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if let r = monitor.reading {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(gb(r.used)).font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text("of \(Int(r.total.rounded())) GB RAM").foregroundStyle(.secondary)
                }
                GeometryReader { geo in
                    let scale = geo.size.width / max(r.used,r.total)
                    HStack(spacing: 0) {
                        Color.blue.frame(width: scale * r.apps)
                        Color.teal.frame(width: scale * r.wired)
                        Color.purple.frame(width: scale * r.compressed)
                        Color.secondary.opacity(0.16)
                    }.overlay(LinearGradient(colors: [.white.opacity(0.38), .clear, .black.opacity(0.15)], startPoint: .top, endPoint: .bottom))
                    .clipShape(Capsule()).overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.7))
                }.frame(height: 10).accessibilityHidden(true)
                row("App memory", r.apps, .blue, "Estimated RAM in use by apps and processes.")
                row("Wired", r.wired, .teal, "RAM that macOS needs to keep in place.")
                row("Compressed", r.compressed, .purple, "RAM holding compressed data. Already included in the total.")
                Divider()
                HStack {
                    Text("Memory pressure")
                    Spacer()
                    Circle().fill(r.level.1).frame(width: 8, height: 8)
                    Text(r.level.0).fontWeight(.medium)
                }.help("Shows how hard your Mac is working to meet memory demand.")
                HStack {
                    Text("Swap used")
                    Spacer()
                    Text(r.swap.map(gb) ?? "Unavailable").monospacedDigit()
                }.help("Disk space currently used as extra memory.")
            } else {
                Text("Memory readings unavailable. Retrying in a few seconds.").fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Label("CPU usage", systemImage: "cpu").fontWeight(.medium)
                Spacer()
                ProgressView(value: monitor.cpu ?? 0, total: 100).tint(.mint).frame(width: 104)
                Text(monitor.cpu.map { String(format: "%.0f%%", $0) } ?? "…").monospacedDigit().frame(width: 43, alignment: .trailing)
            }
            Divider()
            Text("Top apps by RAM").font(.headline).help("Estimated physical memory including child processes. Some helpers may be counted separately by macOS.")
            VStack(spacing: 8) {
                if monitor.top.isEmpty { Text("App data unavailable").foregroundStyle(.secondary) }
                ForEach(monitor.top) { app in
                    HStack {
                        if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: 21, height: 21) }
                        Text(app.name).lineLimit(1).truncationMode(.tail).help(app.name)
                        Spacer()
                        Text(app.bytes >= 1073741824 ? gb(Double(app.bytes)/unit) : String(format: "%.0f MB", Double(app.bytes)/1048576)).monospacedDigit().fixedSize()
                    }
                }
            }
            Divider()
            LoginControl()
            HStack {
                Button("More…") { monitor.details.show() }
                Button("Activity Monitor") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
            .buttonStyle(GlossButton())
        }.padding(20).frame(width: 330)
        .background {
            ZStack {
                LinearGradient(colors: [Color(red: 0.15, green: 0.18, blue: 0.23), Color(red: 0.055, green: 0.065, blue: 0.085)], startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [.blue.opacity(0.19), .clear], center: .topTrailing, startRadius: 0, endRadius: 205)
                LinearGradient(stops: [.init(color: .white.opacity(0.16), location: 0), .init(color: .white.opacity(0.035), location: 0.24), .init(color: .clear, location: 0.25)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.22)))
        .environment(\.colorScheme, .dark)
    }
}

final class StatsWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
    override func resignKey() {
        super.resignKey()
        orderOut(nil)
    }
}

@MainActor
class Controller: NSObject {
    let monitor = Monitor()
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let panel = StatsWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
    var timer: Timer?
    var sampler = CPU()
    override init() {
        super.init()
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.level = .popUpMenu
        panel.collectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: Panel(monitor: monitor))
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "memorychip", accessibilityDescription: "Computa Stats")
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.target = self
            button.action = #selector(toggle)
        }
        refresh()
        let t = Timer(timeInterval: 3, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
        t.tolerance = 0.4
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    @objc func refresh() {
        monitor.reading = Reading.sample()
        if let value = sampler.sample() { monitor.cpu = value }
        if panel.isVisible { monitor.top = AppUsage.largest() }
        let r = monitor.reading
        item.button?.title = " " + (r?.percent ?? "?")
        item.button?.toolTip = r.map { "Computa Stats • \(gb($0.used)) used • \(gb($0.compressed)) compressed" } ?? "Computa Stats"
    }
    @objc func toggle() {
        if panel.isVisible { panel.orderOut(nil); return }
        guard let bar = item.button?.window, let screen = bar.screen, let view = panel.contentView else { return }
        refresh()
        monitor.top = AppUsage.largest()
        let bounds = screen.visibleFrame
        let size = view.fittingSize
        let x = min(max(bar.frame.midX - size.width/2, bounds.minX+8), bounds.maxX-size.width-8)
        let y = min(bar.frame.minY, bounds.maxY) - 8
        panel.setFrame(NSRect(x: x.rounded(), y: y-size.height, width: size.width, height: size.height), display: true)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = Controller()
if CommandLine.arguments.contains("--check") {
    app.finishLaunching()
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    let live = controller.monitor.reading!
    print(live, live.percent, gb(live.used), "login enabled", SMAppService.mainApp.status == .enabled)
    controller.item.button!.performClick(nil)
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    print("opened",controller.panel.isVisible)
    let w = controller.panel
    print("cpu",controller.monitor.cpu as Any, "app totals",controller.monitor.top.map(\.bytes))
    if let screen = w.screen, let bar = controller.item.button?.window {
        print("screen",screen.frame,"visible",screen.visibleFrame,"bar",bar.frame,"panel",w.frame,"gap",bar.frame.minY - w.frame.maxY)
    }
    controller.toggle()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    print("closed",!controller.panel.isVisible)
    let details = controller.monitor.details
    details.show()
    RunLoop.main.run(until: Date().addingTimeInterval(0.6))
    for tab in ["Battery","Network","Storage"] {
        details.tab = tab
        RunLoop.main.run(until: Date().addingTimeInterval(tab == "Network" ? 1.4 : 0.15))
        let view = details.window.contentView!
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments.last! + "/" + tab + ".png"))
    }
    print(details.battery, details.health as Any,details.network.down,details.network.up,details.disk)
    details.window.close()
    for (i, sample) in [live, Reading(total: 32, apps: 20, wired: 4, compressed: 8, swap: nil, pressure: 4), nil].enumerated() {
        let model = controller.monitor
        model.reading = sample
        let view = NSHostingView(rootView: Panel(monitor: model))
        view.appearance = NSAppearance(named: i == 1 ? .darkAqua : .aqua)
        view.setFrameSize(view.fittingSize)
        let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        window.display()
        view.layoutSubtreeIfNeeded()
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = bitmap.representation(using: .png, properties: [:])!
        try data.write(to: URL(fileURLWithPath: CommandLine.arguments.last! + "/test\(i).png"))
    }
} else {
    app.run()
}
