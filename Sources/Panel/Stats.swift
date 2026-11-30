import AppKit
import IOKit.ps

/// The panel reads a published snapshot. Kernel, sensor, and process calls run away from its input and animation thread.
@Observable final class Stats {
    private var gauges = Gauges()
    var mem: Double { gauges.mem }
    var cpu: Double { gauges.cpu }
    var temp: Double? { gauges.temp }
    var fan: Double { gauges.fan }
    var swap: Double { gauges.swap }
    var battery: Double? { gauges.battery }
    var charging: Bool { gauges.charging }
    var pressure: Int { gauges.pressure }
    private(set) var apps: [(app: NSRunningApplication, gb: Double)] = []
    private(set) var hasAppReadings = false
    var open = false {
        didSet {
            guard oldValue != open else { return }
            revision += 1
            tick = 0
            if open { refresh(); look() } else { setMemoryListVisible(false) }
            schedule()
        }
    }
    /// TRANSCRIBE stays visible even when its companion app is missing, so it can explain what is needed.
    func available(_ part: String) -> Bool {
        switch part {
        case "TEMP": temp != nil
        case "BAT": battery != nil
        default: !lacking.contains(part)
        }
    }

    private var lacking: Set<String> = []
    @ObservationIgnored private let gaugeQueue = DispatchQueue(label: "notch.gauges", qos: .userInitiated)
    @ObservationIgnored private let memoryQueue = DispatchQueue(label: "notch.memory-list", qos: .utility)
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var checkingHardware = false
    @ObservationIgnored private var hidden = Prefs.switchedOff(UserDefaults.standard.string(forKey: Prefs.hidden) ?? "")
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var tick = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var memoryList: AppMemory?
    @ObservationIgnored private var readingApps = false
    @ObservationIgnored private var quitting: Set<NSRunningApplication> = []

    init() {
        refresh()
        schedule()
    }

    deinit { timer?.invalidate() }

    func setHidden(_ parts: Set<String>) {
        guard hidden != parts else { return }
        hidden = parts
        revision += 1
        tick = 0
        refresh()
        if open { look() }
        schedule()
    }

    private var needsGauges: Bool {
        let parts = open ? Parts.gauges : ["MEM", "CPU", "TEMP", "BAT"]
        return parts.contains { !hidden.contains($0) }
    }

    private var fast: Bool { open && (!hidden.contains("MEM") || !hidden.contains("CPU")) }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard needsGauges || (open && memoryList != nil) else { return }
        let interval = open ? (fast ? 0.25 : 1) : 2
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = interval / 10
    }

    private func refresh() {
        let second = !fast || tick % 4 == 0
        if open, second { readApps() }
        guard needsGauges else { return }
        guard !refreshing else { return }   // never build a backlog if the Mac is busy
        refreshing = true
        let expanded = open, rapid = fast, currentTick = tick, version = revision, previous = gauges, disabled = hidden
        tick += 1
        gaugeQueue.async { [weak self] in
            var readings = previous
            readings.read(open: expanded, tick: currentTick, fast: rapid, hidden: disabled)
            DispatchQueue.main.async { [weak self, readings] in
                guard let self else { return }
                self.refreshing = false
                guard self.revision == version else { return self.refresh() }
                self.gauges = readings
            }
        }
    }

    /// Looks when the panel opens. A slow device discovery from the previous opening cannot replace a newer result.
    private func look() {
        guard !checkingHardware else { return }
        checkingHardware = true
        let version = revision, disabled = hidden
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var lacking: Set<String> = []
            if !disabled.contains("DICT") {
                let apple = DictationModel(saved: UserDefaults.standard.string(forKey: Prefs.dictationModel)) == .apple
                if !Hardware.hasMicrophone || (apple && !Hardware.canDictate) { lacking.insert("DICT") }
            }
            if !disabled.contains("CAM"), !Hardware.hasCamera { lacking.insert("CAM") }
            DispatchQueue.main.async { [weak self, lacking] in
                guard let self else { return }
                self.checkingHardware = false
                guard self.open else { return }
                guard self.revision == version else { return self.look() }
                if self.lacking != lacking { self.lacking = lacking }
            }
        }
    }

    /// Only FREE shows the app rankings. Closing it drops its results and helper-process cache.
    func setMemoryListVisible(_ visible: Bool) {
        if visible {
            guard memoryList == nil else { return }
            memoryList = AppMemory()
            readApps()
        } else {
            guard memoryList != nil else { return }
            memoryList = nil
            hasAppReadings = false
            quitting.removeAll()
            if !apps.isEmpty { apps = [] }
        }
        if !needsGauges { schedule() }
    }

    func quit(_ app: NSRunningApplication) {
        guard app.forceTerminate() else { return }
        quitting.insert(app)
        apps.removeAll { $0.app == app }
        readApps()
    }

    private func readApps() {
        guard open, let list = memoryList, !readingApps else { return }
        readingApps = true
        memoryQueue.async { [weak self] in
            let bytes = list.footprints()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.readingApps = false
                guard self.memoryList === list else { return self.readApps() }   // closed or reopened during the scan
                self.quitting = self.quitting.filter { !$0.isTerminated }
                let ranked = NSWorkspace.shared.runningApplications
                    .filter { $0.activationPolicy == .regular && !self.quitting.contains($0) }
                    .compactMap { app -> (app: NSRunningApplication, gb: Double)? in
                        guard let footprint = bytes[app.processIdentifier], footprint > 0 else { return nil }
                        return (app, Double(footprint) / 1e9)
                    }
                self.apps = Array(ranked.sorted { $0.gb > $1.gb }.prefix(4))
                if !self.hasAppReadings { self.hasAppReadings = true }
            }
        }
    }
}

private struct Gauges {
    var mem = 0.0, cpu = 0.0, fan = 0.0, swap = 0.0
    var temp: Double?, battery: Double?
    var charging = false, pressure = 1
    private var lastTicks: (natural_t, natural_t, natural_t, natural_t) = (0, 0, 0, 0)

    mutating func read(open: Bool, tick: Int, fast: Bool, hidden: Set<String>) {
        let second = !open || !fast || tick % 4 == 0

        if !hidden.contains("MEM") {
            if open, let vm = host(HOST_VM_INFO64, vm_statistics64()) {
                let pages = (vm.internal_page_count > vm.purgeable_count ? vm.internal_page_count - vm.purgeable_count : 0) + vm.wire_count + vm.compressor_page_count
                mem = Double(pages) * Double(vm_kernel_page_size) / Double(ProcessInfo.processInfo.physicalMemory) * 100
            }
            if second { pressure = Int(sysctl("kern.memorystatus_vm_pressure_level", Int32(1))) }
        }

        if !hidden.contains("CPU"), let t = host(HOST_CPU_LOAD_INFO, host_cpu_load_info())?.cpu_ticks {
            // Each kernel counter is 32-bit and rolls independently on long-running machines.
            let busy = Double(t.0 &- lastTicks.0) + Double(t.1 &- lastTicks.1) + Double(t.3 &- lastTicks.3)
            let total = busy + Double(t.2 &- lastTicks.2)
            if total >= 50 {
                cpu = busy / total * 100
                lastTicks = t
            }
        }

        if hidden.contains("TEMP") { temp = nil }
        else if open ? second : tick % 5 == 0 { temp = SMC.found.compactMap(SMC.shared.read).max() }

        if open, second, !hidden.contains("FAN") {
            fan = SMC.fans.compactMap(SMC.shared.read).max() ?? 0
            if fan <= 0 { swap = Double(sysctl("vm.swapusage", xsw_usage()).xsu_used) / 1e9 }
        }

        if !hidden.contains("BAT"), !open || tick % (fast ? 8 : 2) == 0 { readBattery() }
    }

    private mutating func readBattery() {
        let power = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        for source in IOPSCopyPowerSourcesList(power).takeRetainedValue() as [CFTypeRef] {
            guard let info = IOPSGetPowerSourceDescription(power, source)?.takeUnretainedValue() as? [String: Any],
                  let now = info[kIOPSCurrentCapacityKey] as? Double,
                  let full = info[kIOPSMaxCapacityKey] as? Double, full > 0 else { continue }
            battery = now / full * 100
            charging = info[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            return
        }
        battery = nil
        charging = false
    }
}

/// One FREE session's process cache, accessed only on its serial sampling queue.
private final class AppMemory {
    private var owners: [pid_t: (start: UInt64, app: pid_t)] = [:]
    private var pids = [pid_t](repeating: 0, count: 4096)

    func footprints() -> [pid_t: UInt64] {
        var count: Int
        while true {
            let capacity = pids.count
            count = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride)))
            if count < capacity { break }
            pids.append(contentsOf: repeatElement(0, count: capacity))
        }
        var bytes: [pid_t: UInt64] = [:], live: [pid_t: (start: UInt64, app: pid_t)] = [:]
        var usage = rusage_info_v4()
        for pid in pids.prefix(max(count, 0)) {
            let ok = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            } == 0
            guard ok else { continue }
            let start = usage.ri_proc_start_abstime
            let app: pid_t
            if let previous = owners[pid], previous.start == start { app = previous.app }
            else { app = PrivateCalls.owner(of: pid) }
            live[pid] = (start, app)
            bytes[app, default: 0] += usage.ri_phys_footprint
        }
        owners = live
        return bytes
    }
}

/// Keep one send right to the host instead of acquiring another each time a gauge ticks.
private let hostPort = mach_host_self()

private func host<T>(_ flavor: Int32, _ empty: T) -> T? {
    var value = empty
    var count = mach_msg_type_number_t(MemoryLayout<T>.size / MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to: &value) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(hostPort, flavor, $0, &count)
        }
    }
    return status == KERN_SUCCESS ? value : nil
}

private func sysctl<T>(_ name: String, _ empty: T) -> T {
    var value = empty
    var size = MemoryLayout<T>.size
    withUnsafeMutablePointer(to: &value) { _ = sysctlbyname(name, $0, &size, nil, 0) }
    return value
}
