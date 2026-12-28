import Foundation
import Darwin
import IOKit
import IOKit.ps
import Metal
import SystemConfiguration
import OpsDeckCore

/// 100% unprivileged Apple Silicon detailed system telemetry collector (zero root, zero powermetrics).
/// Used on-demand only while a System Inspector is open.
public final class DetailTelemetryCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var previousPerCoreTicks: [(user: UInt64, sys: UInt64, idle: UInt64, nice: UInt64)] = []
    private var previousDiskReadBytes: UInt64?
    private var previousDiskWriteBytes: UInt64?
    private var previousDiskSampleTime: Date?
    private var previousNetBytes: [String: (rx: UInt64, tx: UInt64, time: Date)] = [:]
    private var sessionNetBaseline: [String: (rx: UInt64, tx: UInt64)] = [:]
    private var previousProcCPUTime: [Int32: (totalNs: UInt64, time: Date)] = [:]

    public init() {}

    public func sample(
        nodeID: String,
        remoteProcessControlAllowed: Bool = false
    ) -> NodeDetailTelemetrySnapshot {
        let now = Date()
        let hostInfo = LocalHostDetector.detect()
        let cpu = sampleCPU(hostInfo: hostInfo)
        let gpu = sampleGPU(totalMemoryGB: hostInfo.memoryTotalGB)
        let memory = sampleMemory(totalMemoryGB: hostInfo.memoryTotalGB)
        let (disks, readMBps, writeMBps) = sampleDisks(now: now)
        let net = sampleNetwork(now: now)
        let processes = sampleProcesses(now: now)

        return NodeDetailTelemetrySnapshot(
            protocolVersion: 2,
            nodeID: nodeID,
            sampledAt: now,
            cpu: cpu,
            gpu: gpu,
            memory: memory,
            disks: disks,
            diskReadMBps: readMBps,
            diskWriteMBps: writeMBps,
            networkInterfaces: net,
            processes: processes,
            remoteProcessControlAllowed: remoteProcessControlAllowed
        )
    }

    // MARK: - CPU

    private func sampleCPU(hostInfo: LocalHostInfo) -> CPUDetailSnapshot {
        let pCores = readSysctlInt("hw.perflevel0.physicalcpu")
        let eCores = readSysctlInt("hw.perflevel1.physicalcpu")

        var cpuCount: natural_t = 0
        var cpuInfoPtr: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0
        let kr = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &cpuCount,
            &cpuInfoPtr,
            &numCPUInfo
        )

        var perCore: [CoreUsageSample] = []
        var totalUser: Double = 0
        var totalSys: Double = 0
        var totalIdle: Double = 0

        if kr == KERN_SUCCESS, let ptr = cpuInfoPtr {
            defer {
                let size = vm_size_t(Int(numCPUInfo) * MemoryLayout<integer_t>.stride)
                vm_deallocate(mach_task_self_, vm_address_t(bitPattern: ptr), size)
            }

            var currentTicks: [(user: UInt64, sys: UInt64, idle: UInt64, nice: UInt64)] = []
            currentTicks.reserveCapacity(Int(cpuCount))
            for i in 0..<Int(cpuCount) {
                let base = i * Int(CPU_STATE_MAX)
                let u = UInt64(UInt32(bitPattern: ptr[base + Int(CPU_STATE_USER)]))
                let s = UInt64(UInt32(bitPattern: ptr[base + Int(CPU_STATE_SYSTEM)]))
                let id = UInt64(UInt32(bitPattern: ptr[base + Int(CPU_STATE_IDLE)]))
                let n = UInt64(UInt32(bitPattern: ptr[base + Int(CPU_STATE_NICE)]))
                currentTicks.append((u, s, id, n))
            }

            lock.lock()
            let prev = previousPerCoreTicks
            previousPerCoreTicks = currentTicks
            lock.unlock()

            var sumUser: UInt64 = 0
            var sumSys: UInt64 = 0
            var sumIdle: UInt64 = 0
            var sumTotal: UInt64 = 0

            for i in 0..<currentTicks.count {
                let cur = currentTicks[i]
                let du: UInt64
                let ds: UInt64
                let did: UInt64
                let dn: UInt64
                if i < prev.count {
                    du = cur.user >= prev[i].user ? cur.user - prev[i].user : cur.user
                    ds = cur.sys >= prev[i].sys ? cur.sys - prev[i].sys : cur.sys
                    did = cur.idle >= prev[i].idle ? cur.idle - prev[i].idle : cur.idle
                    dn = cur.nice >= prev[i].nice ? cur.nice - prev[i].nice : cur.nice
                } else {
                    du = cur.user
                    ds = cur.sys
                    did = cur.idle
                    dn = cur.nice
                }
                let tot = du + ds + did + dn
                let pct = tot > 0 ? (Double(du + ds + dn) / Double(tot)) * 100.0 : 0.0
                // On Apple Silicon, efficiency cores are typically listed after performance cores (or vice-versa depending on topology;
                // when both counts are known, label the first pCores as P-cores for consistent P/E grouping).
                let isP = pCores > 0 ? (i < pCores) : true
                perCore.append(CoreUsageSample(id: i, isPerformanceCore: isP, usagePercent: pct))
                sumUser += du + dn
                sumSys += ds
                sumIdle += did
                sumTotal += tot
            }

            if sumTotal > 0 {
                totalUser = (Double(sumUser) / Double(sumTotal)) * 100.0
                totalSys = (Double(sumSys) / Double(sumTotal)) * 100.0
                totalIdle = (Double(sumIdle) / Double(sumTotal)) * 100.0
            }
        }

        var loads = [Double](repeating: 0, count: 3)
        _ = getloadavg(&loads, 3)

        let thermal: ThermalLevel
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermal = .nominal
        case .fair: thermal = .fair
        case .serious: thermal = .serious
        case .critical: thermal = .critical
        @unknown default: thermal = .nominal
        }

        let battery = sampleBattery()

        return CPUDetailSnapshot(
            totalPercent: min(100, max(0, totalUser + totalSys)),
            userPercent: totalUser,
            systemPercent: totalSys,
            idlePercent: totalIdle,
            perCore: perCore,
            performanceCoreCount: pCores,
            efficiencyCoreCount: eCores,
            loadAverage1m: loads[0],
            loadAverage5m: loads[1],
            loadAverage15m: loads[2],
            uptimeSeconds: ProcessInfo.processInfo.systemUptime,
            chipName: hostInfo.chipName,
            coreSummary: hostInfo.coreSummary,
            thermal: thermal,
            hasBattery: battery.hasBattery,
            batteryPercent: battery.percent,
            batteryCharging: battery.charging
        )
    }

    private func sampleBattery() -> (hasBattery: Bool, percent: Double?, charging: Bool?) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef],
              !list.isEmpty else {
            return (false, nil, nil)
        }
        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any] else { continue }
            guard (desc[kIOPSTypeKey as String] as? String) == (kIOPSInternalBatteryType as String) else { continue }
            let current = (desc[kIOPSCurrentCapacityKey as String] as? NSNumber)?.doubleValue ?? 0
            let maxCap = (desc[kIOPSMaxCapacityKey as String] as? NSNumber)?.doubleValue ?? 100
            let pct = maxCap > 0 ? min(100, max(0, (current / maxCap) * 100.0)) : 0
            let charging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
            return (true, pct, charging)
        }
        return (false, nil, nil)
    }

    // MARK: - GPU (100% Unprivileged — No Root Helper, No MHz/W)

    private func sampleGPU(totalMemoryGB: Double) -> GPUDetailSnapshot {
        var deviceUtil: Double = 0
        var rendererUtil: Double?
        var tilerUtil: Double?
        var vramUsedBytes: Double = 0

        var iterator: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS {
            defer { IOObjectRelease(iterator) }
            while case let service = IOIteratorNext(iterator), service != 0 {
                defer { IOObjectRelease(service) }
                var props: Unmanaged<CFMutableDictionary>?
                guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                      let dict = props?.takeRetainedValue() as? [String: Any],
                      let perf = dict["PerformanceStatistics"] as? [String: Any] else {
                    continue
                }
                if let val = perf["Device Utilization %"] as? NSNumber {
                    deviceUtil = max(deviceUtil, val.doubleValue)
                }
                if let val = perf["Renderer Utilization %"] as? NSNumber {
                    rendererUtil = max(rendererUtil ?? 0, val.doubleValue)
                }
                if let val = perf["Tiler Utilization %"] as? NSNumber {
                    tilerUtil = max(tilerUtil ?? 0, val.doubleValue)
                }
                if let inUse = perf["In use system memory"] as? NSNumber {
                    vramUsedBytes = max(vramUsedBytes, inUse.doubleValue)
                } else if let alloc = perf["Alloc system memory"] as? NSNumber {
                    vramUsedBytes = max(vramUsedBytes, alloc.doubleValue)
                }
            }
        }

        let device = MTLCreateSystemDefaultDevice()
        let deviceName = device?.name ?? "Apple Silicon GPU"
        let recommendedBytes = Double(device?.recommendedMaxWorkingSetSize ?? 0)
        let vramTotalGB = recommendedBytes > 0
            ? recommendedBytes / 1_073_741_824.0
            : max(1, totalMemoryGB * 0.75)

        if vramUsedBytes <= 0, let device {
            vramUsedBytes = Double(device.currentAllocatedSize)
        }
        let vramUsedGB = vramUsedBytes / 1_073_741_824.0

        if deviceUtil <= 0, let r = rendererUtil {
            deviceUtil = r
        }

        return GPUDetailSnapshot(
            utilizationPercent: min(100, max(0, deviceUtil)),
            rendererPercent: rendererUtil,
            tilerPercent: tilerUtil,
            vramUsedGB: vramUsedGB,
            vramTotalGB: vramTotalGB,
            deviceName: deviceName
        )
    }

    // MARK: - Memory & Swap

    private func sampleMemory(totalMemoryGB: Double) -> MemoryDetailSnapshot {
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        let totalGB = totalBytes > 0 ? totalBytes / 1_073_741_824.0 : totalMemoryGB

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }

        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let ps = Double(pageSize > 0 ? pageSize : 16384)
        let gb: Double = 1_073_741_824.0

        var appGB: Double = 0
        var wiredGB: Double = 0
        var compressedGB: Double = 0
        var cachedGB: Double = 0
        var freeGB: Double = 0

        if kr == KERN_SUCCESS {
            let internalPages = Double(stats.internal_page_count)
            let purgeable = Double(stats.purgeable_count)
            let external = Double(stats.external_page_count)
            appGB = max(0, (internalPages - purgeable) * ps / gb)
            wiredGB = Double(stats.wire_count) * ps / gb
            compressedGB = Double(stats.compressor_page_count) * ps / gb
            cachedGB = (external + purgeable) * ps / gb
            freeGB = Double(stats.free_count) * ps / gb
        }

        let usedGB = min(totalGB, appGB + wiredGB + compressedGB)
        let availableGB = max(0, totalGB - usedGB)

        var swapUsedGB: Double = 0
        var swapTotalGB: Double = 0
        var swapUsage = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.stride
        if sysctlbyname("vm.swapusage", &swapUsage, &swapSize, nil, 0) == 0 {
            swapUsedGB = Double(swapUsage.xsu_used) / gb
            swapTotalGB = Double(swapUsage.xsu_total) / gb
        }

        let pressureRaw = readSysctlInt("kern.memorystatus_vm_pressure_level")
        let pressure: MemoryPressureLevel
        switch pressureRaw {
        case 4: pressure = .critical
        case 2: pressure = .warning
        default: pressure = .normal
        }

        return MemoryDetailSnapshot(
            totalGB: totalGB,
            usedGB: usedGB,
            appGB: appGB,
            wiredGB: wiredGB,
            compressedGB: compressedGB,
            cachedGB: cachedGB,
            availableGB: availableGB,
            freeGB: freeGB,
            swapUsedGB: swapUsedGB,
            swapTotalGB: swapTotalGB,
            pressureLevel: pressure
        )
    }

    // MARK: - Disks & Storage I/O

    private func sampleDisks(now: Date) -> ([DiskVolumeDetail], Double, Double) {
        var totalReadBytes: UInt64 = 0
        var totalWriteBytes: UInt64 = 0

        var iterator: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS {
            defer { IOObjectRelease(iterator) }
            while case let service = IOIteratorNext(iterator), service != 0 {
                defer { IOObjectRelease(service) }
                var props: Unmanaged<CFMutableDictionary>?
                guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                      let dict = props?.takeRetainedValue() as? [String: Any],
                      let stats = dict["Statistics"] as? [String: Any] else {
                    continue
                }
                if let r = stats["Bytes (Read)"] as? NSNumber { totalReadBytes &+= r.uint64Value }
                if let w = stats["Bytes (Write)"] as? NSNumber { totalWriteBytes &+= w.uint64Value }
            }
        }

        var readMBps: Double = 0
        var writeMBps: Double = 0
        lock.lock()
        if let prevR = previousDiskReadBytes, let prevW = previousDiskWriteBytes, let prevT = previousDiskSampleTime {
            let dt = now.timeIntervalSince(prevT)
            if dt > 0.05 {
                let dR = totalReadBytes >= prevR ? totalReadBytes - prevR : 0
                let dW = totalWriteBytes >= prevW ? totalWriteBytes - prevW : 0
                readMBps = Double(dR) / dt / 1_048_576.0
                writeMBps = Double(dW) / dt / 1_048_576.0
            }
        }
        previousDiskReadBytes = totalReadBytes
        previousDiskWriteBytes = totalWriteBytes
        previousDiskSampleTime = now
        lock.unlock()

        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        var volumes: [DiskVolumeDetail] = []
        for (idx, url) in urls.prefix(6).enumerated() {
            guard let vals = try? url.resourceValues(forKeys: Set(keys)),
                  let total = vals.volumeTotalCapacity, total > 0 else { continue }
            let avail = vals.volumeAvailableCapacity ?? 0
            let name = vals.volumeName ?? url.lastPathComponent
            volumes.append(DiskVolumeDetail(
                name: name,
                mountPath: url.path,
                totalGB: Double(total) / 1_000_000_000.0,
                availableGB: Double(avail) / 1_000_000_000.0,
                readMBps: idx == 0 ? readMBps : 0,
                writeMBps: idx == 0 ? writeMBps : 0
            ))
        }
        return (volumes, readMBps, writeMBps)
    }

    // MARK: - Network

    private func sampleNetwork(now: Date) -> [NetworkInterfaceDetail] {
        var hwMap: [String: (type: String, display: String)] = [:]
        if let list = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] {
            for iface in list {
                guard let bsd = SCNetworkInterfaceGetBSDName(iface) as String? else { continue }
                let t = (SCNetworkInterfaceGetInterfaceType(iface) as String?) ?? ""
                let d = (SCNetworkInterfaceGetLocalizedDisplayName(iface) as String?) ?? bsd
                hwMap[bsd.lowercased()] = (t, d)
            }
        }

        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return [] }
        defer { freeifaddrs(first) }

        var results: [NetworkInterfaceDetail] = []
        var seen: Set<String> = []
        var ptr: UnsafeMutablePointer<ifaddrs>? = first

        while let cur = ptr {
            defer { ptr = cur.pointee.ifa_next }
            guard let namePtr = cur.pointee.ifa_name,
                  let addr = cur.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_LINK),
                  let dataPtr = cur.pointee.ifa_data else { continue }
            let name = String(cString: namePtr)
            let lower = name.lowercased()
            if seen.contains(name) || lower.hasPrefix("lo") || lower.hasPrefix("awdl") || lower.hasPrefix("llw") || lower.hasPrefix("anpi") || lower.hasPrefix("ap") {
                continue
            }

            let flags = Int32(cur.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            let ifData = dataPtr.assumingMemoryBound(to: if_data.self).pointee
            let rx = UInt64(ifData.ifi_ibytes)
            let tx = UInt64(ifData.ifi_obytes)

            let linkType = classifyInterface(name: lower, hw: hwMap[lower])
            // Skip inactive non-physical interfaces with zero traffic
            if !isUp && rx == 0 && tx == 0 { continue }
            if linkType == .unknown && rx == 0 && tx == 0 { continue }

            seen.insert(name)
            var dlBps: Double = 0
            var ulBps: Double = 0
            var sessRx: UInt64 = 0
            var sessTx: UInt64 = 0

            lock.lock()
            if let base = sessionNetBaseline[name] {
                sessRx = rx >= base.rx ? rx - base.rx : 0
                sessTx = tx >= base.tx ? tx - base.tx : 0
            } else {
                sessionNetBaseline[name] = (rx, tx)
            }
            if let prev = previousNetBytes[name] {
                let dt = now.timeIntervalSince(prev.time)
                if dt > 0.05 {
                    let dRx = rx >= prev.rx ? rx - prev.rx : 0
                    let dTx = tx >= prev.tx ? tx - prev.tx : 0
                    dlBps = Double(dRx) / dt
                    ulBps = Double(dTx) / dt
                }
            }
            previousNetBytes[name] = (rx, tx, now)
            lock.unlock()

            let display = hwMap[lower]?.display ?? name
            results.append(NetworkInterfaceDetail(
                name: name,
                displayName: display,
                linkType: linkType,
                isUp: isUp,
                downloadBytesPerSec: dlBps,
                uploadBytesPerSec: ulBps,
                sessionDownloadBytes: sessRx,
                sessionUploadBytes: sessTx
            ))
        }

        return results.sorted {
            if $0.isUp != $1.isUp { return $0.isUp && !$1.isUp }
            if $0.linkType.priority != $1.linkType.priority { return $0.linkType.priority < $1.linkType.priority }
            return $0.name < $1.name
        }
    }

    private func classifyInterface(name lower: String, hw: (type: String, display: String)?) -> LinkType {
        if lower.hasPrefix("utun") || lower.hasPrefix("ipsec") || lower.hasPrefix("wg") { return .vpn }
        if let hw {
            let t = hw.type.lowercased()
            let d = hw.display.lowercased()
            if t == (kSCNetworkInterfaceTypeIEEE80211 as String).lowercased() || d.contains("wi-fi") || d.contains("wifi") { return .wifi }
            if d.contains("thunderbolt") { return .thunderbolt }
            if t == "Bridge".lowercased() { return .unknown }
            if t == (kSCNetworkInterfaceTypeEthernet as String).lowercased() || d.contains("ethernet") { return .ethernet }
        }
        if lower.hasPrefix("en") { return .ethernet }
        return .unknown
    }

    // MARK: - Processes

    private func sampleProcesses(now: Date) -> [ProcessEntry] {
        let bufferSize = proc_listallpids(nil, 0)
        guard bufferSize > 0 else { return [] }
        let count = Int(bufferSize) / MemoryLayout<pid_t>.stride + 64
        var pids = [pid_t](repeating: 0, count: count)
        let actualBytes = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard actualBytes > 0 else { return [] }
        let pidCount = Int(actualBytes) / MemoryLayout<pid_t>.stride

        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let nsPerTick = timebase.denom > 0 ? Double(timebase.numer) / Double(timebase.denom) : 1.0

        var userCache: [uid_t: String] = [:]
        var entries: [ProcessEntry] = []
        var nextCPUTime: [Int32: (totalNs: UInt64, time: Date)] = [:]

        lock.lock()
        let prevMap = previousProcCPUTime
        lock.unlock()

        for i in 0..<pidCount {
            let pid = pids[i]
            if pid <= 0 { continue }

            var taskAll = proc_taskallinfo()
            let infoSize = Int32(MemoryLayout<proc_taskallinfo>.stride)
            let ret = proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &taskAll, infoSize)
            guard ret == infoSize else { continue }

            let ppid = Int32(taskAll.pbsd.pbi_ppid)
            let uid = taskAll.pbsd.pbi_uid
            let threads = taskAll.ptinfo.pti_threadnum

            let userName: String
            if let cached = userCache[uid] {
                userName = cached
            } else if let pw = getpwuid(uid), let cName = pw.pointee.pw_name {
                let s = String(cString: cName)
                userCache[uid] = s
                userName = s
            } else {
                let s = "\(uid)"
                userCache[uid] = s
                userName = s
            }

            let rawName = withUnsafeBytes(of: taskAll.pbsd.pbi_comm) { raw -> String in
                let ptr = raw.bindMemory(to: CChar.self).baseAddress!
                return String(cString: ptr)
            }
            var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            let pathLen = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
            let fullPath = pathLen > 0 ? String(cString: pathBuf) : rawName
            let program = rawName.isEmpty ? URL(fileURLWithPath: fullPath).lastPathComponent : rawName

            var memMB = Double(taskAll.ptinfo.pti_resident_size) / 1_048_576.0
            var rusage = rusage_info_v4()
            let ruRet = withUnsafeMutablePointer(to: &rusage) { ptr -> Int32 in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { _ in
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: rusage_info_t?.self))
                }
            }
            if ruRet == 0 && rusage.ri_phys_footprint > 0 {
                memMB = Double(rusage.ri_phys_footprint) / 1_048_576.0
            }

            let totalTicks = taskAll.ptinfo.pti_total_user &+ taskAll.ptinfo.pti_total_system
            let totalNs = UInt64(Double(totalTicks) * nsPerTick)
            nextCPUTime[pid] = (totalNs, now)

            var cpuPct: Double = 0
            if let prev = prevMap[pid] {
                let dt = now.timeIntervalSince(prev.time)
                if dt > 0.05 && totalNs >= prev.totalNs {
                    let deltaSec = Double(totalNs - prev.totalNs) / 1_000_000_000.0
                    cpuPct = (deltaSec / dt) * 100.0
                }
            }

            entries.append(ProcessEntry(
                pid: pid,
                parentPID: ppid,
                program: program,
                command: fullPath,
                threads: threads,
                user: userName,
                memoryMB: memMB,
                cpuPercent: cpuPct
            ))
        }

        lock.lock()
        previousProcCPUTime = nextCPUTime
        lock.unlock()

        entries.sort {
            if abs($0.cpuPercent - $1.cpuPercent) > 0.05 { return $0.cpuPercent > $1.cpuPercent }
            return $0.memoryMB > $1.memoryMB
        }
        return Array(entries.prefix(512))
    }

    // MARK: - Helpers

    private func readSysctlInt(_ name: String) -> Int {
        var val: Int32 = 0
        var size = MemoryLayout<Int32>.stride
        guard sysctlbyname(name, &val, &size, nil, 0) == 0 else { return 0 }
        return Int(val)
    }
}
