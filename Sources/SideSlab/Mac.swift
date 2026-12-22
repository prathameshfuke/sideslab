import IOKit
import SwiftUI

/// One look at how hard the Mac is working. Anything this Mac can't report is nil and stays off screen.
struct Vitals: Equatable {
    var cpu: Double?
    var gpu: Double?
    var memory: Double?
    var memoryUsed: UInt64 = 0
    var diskFree: Int64?
    var disk: Double?
    var chip: Double? // Celsius
    var watts: Double?
    var battery: Int?
    var isCharging = false
    var isPluggedIn = false
    var minutesLeft: Int?

    struct Ticks { var busy: UInt64; var total: UInt64 }

    /// CPU use is the change between two looks.
    static func read(since last: Ticks?) -> (Vitals, Ticks?) {
        var now = Vitals()
        let ticks = cpuTicks()
        if let last, let ticks, ticks.total > last.total { now.cpu = Double(ticks.busy - last.busy) / Double(ticks.total - last.total) }
        now.gpu = services("IOAccelerator").compactMap { ($0["PerformanceStatistics"] as? [String: Any])?["Device Utilization %"] as? Int }
            .max().map { Double($0) / 100 }
        readMemory(&now)
        if let free = freeSpace(), let total = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeTotalCapacityKey]).volumeTotalCapacity, total > 0 {
            now.diskFree = free
            now.disk = 1 - Double(free) / Double(total)
        }
        now.chip = Thermometer.chip()
        if let battery = services("AppleSmartBattery").first { now.readBattery(battery) }
        return (now, ticks)
    }

    static func freeSpace() -> Int64? {
        // A fresh URL each time, because one keeps its answers.
        try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
    }

    mutating func readBattery(_ info: [String: Any]) {
        guard info["BatteryInstalled"] as? Bool != false, let charge = info["CurrentCapacity"] as? Int, let full = info["MaxCapacity"] as? Int, full > 0 else { return }
        battery = charge * 100 / full
        isCharging = info["IsCharging"] as? Bool == true
        isPluggedIn = info["ExternalConnected"] as? Bool == true
        // 65535 means it's still working it out.
        minutesLeft = (info["TimeRemaining"] as? Int).flatMap { (1..<6000).contains($0) ? $0 : nil }
        if let load = (info["PowerTelemetryData"] as? [String: Any])?["SystemLoad"] as? Int, load > 0 { watts = Double(load) / 1000 }
    }

    private static func cpuTicks() -> Ticks? {
        var info = host_cpu_load_info(), count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / 4)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        let (user, system, idle, nice) = info.cpu_ticks
        let busy = UInt64(user) + UInt64(system) + UInt64(nice)
        return Ticks(busy: busy, total: busy + UInt64(idle))
    }

    /// Counts memory the way Activity Monitor does: apps, wired and compressed.
    private static func readMemory(_ now: inout Vitals) {
        var info = vm_statistics64(), count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / 4)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return }
        let apps = UInt64(info.internal_page_count) - min(UInt64(info.purgeable_count), UInt64(info.internal_page_count))
        now.memoryUsed = (apps + UInt64(info.wire_count) + UInt64(info.compressor_page_count)) * UInt64(getpagesize())
        now.memory = min(1, Double(now.memoryUsed) / Double(ProcessInfo.processInfo.physicalMemory))
    }

    private static func services(_ name: String) -> [[String: Any]] {
        var list: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &list) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(list) }
        var all: [[String: Any]] = []
        while case let service = IOIteratorNext(list), service != 0 {
            var found: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &found, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let info = found?.takeRetainedValue() as? [String: Any] { all.append(info) }
            IOObjectRelease(service)
        }
        return all
    }
}

/// Apple has no public way to read the chip's temperature, so this looks up the calls monitoring apps rely on.
/// If a macOS update removes them, the reading disappears and nothing else changes.
private enum Thermometer {
    private typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias Match = @convention(c) (AnyObject, CFDictionary) -> Int32
    private typealias Services = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias Property = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?
    private typealias Event = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias Value = @convention(c) (AnyObject, Int32) -> Double

    private static func find<T>(_ name: String, _ type: T.Type) -> T? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) } // -2 searches everything loaded
    }

    private static let client: AnyObject? = {
        guard let create = find("IOHIDEventSystemClientCreate", Create.self), let match = find("IOHIDEventSystemClientSetMatching", Match.self),
              let client = create(nil)?.takeRetainedValue() else { return nil }
        _ = match(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary) // temperature sensors
        return client
    }()

    /// The hottest spot on the chip.
    static func chip() -> Double? {
        guard let client, let services = find("IOHIDEventSystemClientCopyServices", Services.self),
              let property = find("IOHIDServiceClientCopyProperty", Property.self),
              let event = find("IOHIDServiceClientCopyEvent", Event.self), let value = find("IOHIDEventGetFloatValue", Value.self),
              let all = services(client)?.takeRetainedValue() as? [AnyObject] else { return nil }
        return all.compactMap { sensor -> Double? in
            guard let name = property(sensor, "Product" as CFString)?.takeRetainedValue() as? String, name.contains("tdie"),
                  let reading = event(sensor, 15, 0, 0)?.takeRetainedValue() else { return nil }
            let degrees = value(reading, 15 << 16)
            return (1...130).contains(degrees) ? degrees : nil
        }.max()
    }
}

struct BusyApp: Identifiable, Equatable {
    var name: String
    var cpu: Double
    var memory: Int // kilobytes
    var id: String { name }

    /// Reads `ps -Aceo pcpu,rss,comm` and adds an app's helpers to the app.
    static func parse(_ text: String) -> [BusyApp] {
        var all: [String: BusyApp] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let cpu = Double(parts[0].replacingOccurrences(of: ",", with: ".")), let memory = Int(parts[1]) else { continue }
            let full = parts[2].trimmingCharacters(in: .whitespaces)
            let name = full.components(separatedBy: " Helper")[0]
            all[name, default: BusyApp(name: name, cpu: 0, memory: 0)].cpu += cpu
            all[name]?.memory += memory
        }
        return all.values.sorted { ($0.cpu, $0.memory, $1.name) > ($1.cpu, $1.memory, $0.name) }
    }
}

@MainActor
final class MacStore: ObservableObject {
    @Published private(set) var now = Vitals()
    @Published private(set) var busy: [BusyApp] = []
    private var last: Vitals.Ticks?
    private var isLow = false

    /// Runs for as long as the tab is on screen.
    func watch() async {
        var round = 0
        while !Task.isCancelled {
            let last = last
            let (now, ticks) = await Task.detached(priority: .utility) { Vitals.read(since: last) }.value
            self.last = ticks
            if round % 3 == 0, let text = try? await Shell.run("/bin/ps", ["-Aceo", "pcpu=,rss=,comm="]) { busy = Array(BusyApp.parse(text).prefix(4)) }
            withAnimation(.snappy(duration: 0.4)) { self.now = now }
            round += 1
            // The second look comes quickly, because CPU use needs two.
            try? await Task.sleep(for: .seconds(round == 1 ? 0.6 : 2))
        }
    }

    /// Speaks up once, then again only after there has been room.
    func checkDisk() {
        guard Prefs.shared.alertDisk, let free = Vitals.freeSpace() else { return }
        if free < 10_000_000_000, !isLow {
            isLow = true
            Notifier.post("Your disk is almost full", "\(free.formatted(.byteCount(style: .file))) left.")
        } else if free > 15_000_000_000 { isLow = false }
    }
}

struct MacPage: View {
    @ObservedObject var store: MacStore
    @ObservedObject var local: LocalStore

    var body: some View {
        let now = store.now
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), alignment: .leading, spacing: 10) {
                if let cpu = now.cpu { Gauge(name: "CPU", value: cpu.percent, level: cpu) } else { Gauge(name: "CPU", value: "–", level: 0) }
                if let gpu = now.gpu { Gauge(name: "GPU", value: gpu.percent, level: gpu) }
                if let memory = now.memory {
                    Gauge(name: "Memory", value: memory.percent, level: memory).help("\(Int64(now.memoryUsed).formatted(.byteCount(style: .memory))) in use")
                }
                if let chip = now.chip {
                    Gauge(name: "Chip", value: Measurement(value: chip, unit: UnitTemperature.celsius)
                        .formatted(.measurement(width: .narrow, numberFormatStyle: .number.precision(.fractionLength(0)))), level: (chip - 30) / 75)
                        .help("The hottest part of the chip")
                }
                if let battery = now.battery {
                    Gauge(name: now.isCharging ? "Charging" : now.isPluggedIn ? "Plugged in" : "Battery", value: "\(battery)%", level: Double(battery) / 100)
                        .help(now.minutesLeft.map { "\((Double($0) * 60).short) until \(now.isCharging ? "full" : "empty")" } ?? "")
                }
                if let disk = now.disk, let free = now.diskFree {
                    Gauge(name: "Disk free", value: free.formatted(.byteCount(style: .file, allowedUnits: [.gb, .tb], spellsOutZero: false)), level: disk)
                }
            }
            // Appears all at once. Rows added above others later would leave the list scrolled down.
            if now.memory != nil { Rows {
                if let watts = now.watts {
                    MacRow(title: "Power", detail: watts.formatted(.number.precision(.fractionLength(1))) + " W")
                }
                ForEach(store.busy) { app in
                    MacRow(title: app.name, detail: "\(Int(app.cpu))% CPU, \(Int64(app.memory * 1024).formatted(.byteCount(style: .memory)))")
                }
                if !local.ports.isEmpty {
                    Text("Dev servers").font(.system(size: 11, weight: .semibold)).padding(.top, 8).accessibilityAddTraits(.isHeader)
                }
                ForEach(local.ports) { port in
                    HStack(spacing: 8) {
                        Button { NSWorkspace.shared.open(URL(string: "http://localhost:\(port.number)")!) } label: {
                            HStack(spacing: 6) {
                                Text("localhost:\(String(port.number))").lineLimit(1)
                                Text(port.count > 1 ? "\(port.process), \(port.count) ports" : port.process).font(.system(size: 12)).foregroundStyle(Color.soft).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(Press())
                        if port.count == 1, port.pid != nil {
                            ConfirmButton(title: "Stop", confirm: "Stop it?") { Task { await local.stop(port) } }
                        }
                    }
                    .frame(height: 30)
                }
            } }
        }
        .task { await store.watch() }
    }
}

private extension Double {
    var percent: String { "\(Int((self * 100).rounded()))%" }
}

private struct Gauge: View {
    let name: String
    let value: String
    let level: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.system(size: 11)).foregroundStyle(Color.soft)
            // No rolling digits: macOS keeps memory for every number it rolls, which adds up when they change all the time.
            Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Meter(value: min(1, max(0, level)), height: 5)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct MacRow: View {
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 8) {
            Text(title).lineLimit(1)
            Spacer(minLength: 4)
            Text(detail).font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.soft).lineLimit(1).layoutPriority(1)
        }
        .frame(height: 24)
        .accessibilityElement(children: .combine)
    }
}
