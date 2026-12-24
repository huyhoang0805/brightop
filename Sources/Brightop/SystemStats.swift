import Darwin
import Foundation

struct SystemSnapshot {
    var cpuUser = 0.0, cpuSystem = 0.0
    var cores: [Double] = []
    var loadAverage = 0.0
    var memoryUsed: UInt64 = 0, memoryTotal: UInt64 = 0, swapUsed: UInt64 = 0
    var memoryPressure = 1
    var diskFree: Int64 = 0, diskTotal: Int64 = 0
    var downloadRate = 0.0, uploadRate = 0.0

    var cpu: Double { cpuUser + cpuSystem }
    var memory: Double { memoryTotal == 0 ? 0 : Double(memoryUsed) / Double(memoryTotal) }
    var disk: Double { diskTotal == 0 ? 0 : 1 - Double(diskFree) / Double(diskTotal) }
}

/// Rates are differences between two calls, so the first sample reports zero CPU and network.
final class SystemSampler {
    private var s = SystemSnapshot()
    private var lastTicks: [[UInt32]] = []
    private var lastDisk: TimeInterval?
    private var lastBytes: (received: UInt64, sent: UInt64, at: TimeInterval)?

    /// Without `detailed`, disk and network keep their last values; only the panel shows them.
    func sample(detailed: Bool) -> SystemSnapshot {
        sampleCPU()
        sampleMemory()
        if detailed {
            sampleDisk()
            sampleNetwork()
        }
        return s
    }

    /// Restart the network rate, so it is not averaged over the time nobody was looking.
    func resetNetwork() {
        lastBytes = nil
        (s.downloadRate, s.uploadRate) = (0, 0)
        sampleNetwork()
    }

    private func sampleCPU() {
        var coreCount: natural_t = 0, infoCount: mach_msg_type_number_t = 0
        var info: processor_info_array_t?
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &coreCount, &info, &infoCount)
            == KERN_SUCCESS, let info else { return }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        let states = Int(CPU_STATE_MAX)
        let ticks = (0..<Int(coreCount)).map { core in
            (0..<states).map { UInt32(bitPattern: info[core * states + $0]) }
        }
        if lastTicks.count == ticks.count {
            var user = 0.0, system = 0.0, total = 0.0
            s.cores = []
            for (now, before) in zip(ticks, lastTicks) {
                let d = zip(now, before).map { Double($0 &- $1) }
                let all = d.reduce(0, +)
                let u = d[Int(CPU_STATE_USER)] + d[Int(CPU_STATE_NICE)], y = d[Int(CPU_STATE_SYSTEM)]
                s.cores.append(all > 0 ? (u + y) / all : 0)
                user += u; system += y; total += all
            }
            if total > 0 { s.cpuUser = user / total; s.cpuSystem = system / total }
        }
        lastTicks = ticks
        var load = [0.0]
        if getloadavg(&load, 1) == 1 { s.loadAverage = load[0] }
    }

    private func sampleMemory() {
        s.memoryTotal = ProcessInfo.processInfo.physicalMemory
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if status == KERN_SUCCESS {
            // Activity Monitor's "Memory Used": app memory + wired + compressed.
            let app = UInt64(vm.internal_page_count) - min(UInt64(vm.purgeable_count), UInt64(vm.internal_page_count))
            let pages = app + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)
            s.memoryUsed = min(pages * UInt64(vm_kernel_page_size), s.memoryTotal)
        }
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 { s.swapUsed = swap.xsu_used }
        var level: Int32 = 1
        size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 {
            s.memoryPressure = Int(level)
        }
    }

    private func sampleDisk() {
        // Asking for purgeable space is expensive and it changes slowly.
        let now = ProcessInfo.processInfo.systemUptime
        if let lastDisk, now - lastDisk < 30 { return }
        // A fresh URL each time: URL caches resource values.
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: keys) else { return }
        s.diskFree = values.volumeAvailableCapacityForImportantUsage ?? 0
        s.diskTotal = Int64(values.volumeTotalCapacity ?? 0)
        lastDisk = now
    }

    private func sampleNetwork() {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, 6, nil, &length, nil, 0) == 0 else { return }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 6, &buffer, &length, nil, 0) == 0 else { return }

        var received: UInt64 = 0, sent: UInt64 = 0
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= length {
                    let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    // Ethernet/Wi-Fi only: VPN tunnels carry the same bytes a second time.
                    if message.ifm_data.ifi_type == UInt8(IFT_ETHER), Self.isPhysical(UInt32(message.ifm_index)) {
                        received += message.ifm_data.ifi_ibytes
                        sent += message.ifm_data.ifi_obytes
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastBytes, now > last.at {
            s.downloadRate = received >= last.received ? Double(received - last.received) / (now - last.at) : 0
            s.uploadRate = sent >= last.sent ? Double(sent - last.sent) / (now - last.at) : 0
        }
        lastBytes = (received, sent, now)
    }

    private static func isPhysical(_ index: UInt32) -> Bool {
        var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
        return if_indextoname(index, &name) != nil && String(cString: name).hasPrefix("en")
    }
}

struct CPUPoint {
    let at: TimeInterval   // system uptime
    let value: Double
}

final class SystemStore: ObservableObject {
    static let historyWindow = 180.0

    @Published private(set) var now = SystemSnapshot()
    private(set) var cpuHistory: [CPUPoint] = []
    private let sampler = SystemSampler()
    private let queue = DispatchQueue(label: "brightop.system", qos: .utility)
    private lazy var timer = DispatchSource.makeTimerSource(queue: queue)
    private var isPanelOpen = false   // only touched on `queue`

    func start() {
        queue.async { [sampler] in _ = sampler.sample(detailed: true) }
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let snapshot = self.sampler.sample(detailed: self.isPanelOpen)
            let point = CPUPoint(at: ProcessInfo.processInfo.systemUptime, value: snapshot.cpu)
            DispatchQueue.main.async {
                self.cpuHistory.removeAll { point.at - $0.at > Self.historyWindow }
                self.cpuHistory.append(point)
                self.now = snapshot
            }
        }
        schedule(after: 1)
        timer.resume()
    }

    func setPanelOpen(_ isOpen: Bool) {
        queue.async {
            self.isPanelOpen = isOpen
            if isOpen { self.sampler.resetNetwork() }
            self.schedule(after: isOpen ? 0.5 : 5)
        }
    }

    private func schedule(after delay: Double) {
        timer.schedule(deadline: .now() + delay, repeating: isPanelOpen ? 2 : 5,
                       leeway: .milliseconds(isPanelOpen ? 200 : 1000))
    }
}
