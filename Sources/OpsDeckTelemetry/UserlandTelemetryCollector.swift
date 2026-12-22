import Foundation
import Darwin
import IOKit
import Metal
import OpsDeckCore

public final class UserlandTelemetryCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var prevCPUTicks: [UInt32] = []

    public init() {}

    public func sample() -> NodeTelemetrySnapshot {
        let cpu = sampleCPUPercent()
        let (ramUsed, ramTotal) = sampleMemoryGB()
        let (swapUsed, swapTotal) = sampleSwapGB()
        let gpu = sampleGPUPercent()
        let thermal = mapThermal(ProcessInfo.processInfo.thermalState)
        let uptime = ProcessInfo.processInfo.systemUptime
        let volumes = sampleVolumes()

        return NodeTelemetrySnapshot(
            cpuPercent: cpu,
            ramUsedGB: ramUsed,
            ramTotalGB: ramTotal,
            swapUsedGB: swapUsed,
            swapTotalGB: swapTotal,
            gpuPercent: gpu,
            thermal: thermal,
            uptimeSeconds: uptime,
            volumes: volumes,
            sampledAt: Date()
        )
    }

    private func sampleCPUPercent() -> Double {
        var numCPUsU: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUsU,
            &cpuInfo,
            &numCPUInfo
        )
        guard result == KERN_SUCCESS, let info = cpuInfo else { return 0 }
        defer {
            let size = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        let count = Int(numCPUInfo)
        var current = [UInt32](repeating: 0, count: count)
        for i in 0..<count {
            current[i] = UInt32(bitPattern: info[i])
        }

        lock.lock()
        let previous = prevCPUTicks
        prevCPUTicks = current
        lock.unlock()

        let stride = Int(CPU_STATE_MAX)
        guard previous.count == current.count, stride >= 4 else {
            // Instantaneous snapshot on first call
            var userSys: UInt64 = 0
            var total: UInt64 = 0
            let cpus = Int(numCPUsU)
            for c in 0..<cpus {
                let base = c * stride
                guard base + Int(CPU_STATE_NICE) < count else { break }
                let u = UInt64(current[base + Int(CPU_STATE_USER)])
                let s = UInt64(current[base + Int(CPU_STATE_SYSTEM)])
                let idle = UInt64(current[base + Int(CPU_STATE_IDLE)])
                let nice = UInt64(current[base + Int(CPU_STATE_NICE)])
                userSys += u + s + nice
                total += u + s + idle + nice
            }
            guard total > 0 else { return 0 }
            return min(100, max(0, (Double(userSys) / Double(total)) * 100.0))
        }

        var dActive: UInt64 = 0
        var dTotal: UInt64 = 0
        let cpus = Int(numCPUsU)
        for c in 0..<cpus {
            let base = c * stride
            guard base + Int(CPU_STATE_NICE) < count else { break }
            let du = UInt64(current[base + Int(CPU_STATE_USER)] &- previous[base + Int(CPU_STATE_USER)])
            let ds = UInt64(current[base + Int(CPU_STATE_SYSTEM)] &- previous[base + Int(CPU_STATE_SYSTEM)])
            let di = UInt64(current[base + Int(CPU_STATE_IDLE)] &- previous[base + Int(CPU_STATE_IDLE)])
            let dn = UInt64(current[base + Int(CPU_STATE_NICE)] &- previous[base + Int(CPU_STATE_NICE)])
            dActive += du + ds + dn
            dTotal += du + ds + di + dn
        }
        guard dTotal > 0 else { return 0 }
        return min(100, max(0, (Double(dActive) / Double(dTotal)) * 100.0))
    }

    private func sampleMemoryGB() -> (Double, Double) {
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        let totalGB = max(8.0, totalBytes / 1_073_741_824.0)

        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let res = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard res == KERN_SUCCESS else {
            return (0, totalGB)
        }
        let usedPages = Double(stats.active_count) + Double(stats.wire_count) + Double(stats.compressor_page_count)
        let usedGB = min(totalGB, max(0, (usedPages * Double(pageSize)) / 1_073_741_824.0))
        return (usedGB, totalGB)
    }

    private func sampleSwapGB() -> (Double, Double) {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else {
            return (0, 0)
        }
        let usedGB = Double(usage.xsu_used) / 1_073_741_824.0
        let totalGB = Double(usage.xsu_total) / 1_073_741_824.0
        return (max(0, usedGB), max(0, totalGB))
    }

    private func sampleGPUPercent() -> Double {
        var iterator: io_iterator_t = 0
        let matching = IOServiceMatching("IOAccelerator")
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return fallbackMetalGPU()
        }
        defer { IOObjectRelease(iterator) }

        var maxUtil: Double = 0
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            var propsRef: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = propsRef?.takeRetainedValue() as? [String: Any],
               let perf = dict["PerformanceStatistics"] as? [String: Any] {
                for key in ["Device Utilization %", "Renderer Utilization %", "Tiler Utilization %"] {
                    if let val = perf[key] as? NSNumber {
                        maxUtil = max(maxUtil, val.doubleValue)
                    }
                }
            }
        }
        if maxUtil > 0 {
            return min(100, maxUtil)
        }
        return fallbackMetalGPU()
    }

    private func fallbackMetalGPU() -> Double {
        guard let device = MTLCreateSystemDefaultDevice() else { return 0 }
        let allocated = Double(device.currentAllocatedSize)
        let recommended = Double(max(1, device.recommendedMaxWorkingSetSize))
        return min(100, max(0, (allocated / recommended) * 100.0))
    }

    private func mapThermal(_ state: ProcessInfo.ThermalState) -> ThermalLevel {
        switch state {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .nominal
        }
    }

    private func sampleVolumes() -> [MountedVolumeInfo] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey]
        guard let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) else {
            return []
        }
        var results: [MountedVolumeInfo] = []
        for url in urls {
            guard let vals = try? url.resourceValues(forKeys: Set(keys)),
                  let total = vals.volumeTotalCapacity, total > 0 else { continue }
            let avail = vals.volumeAvailableCapacity ?? 0
            let name = vals.volumeName ?? url.lastPathComponent
            results.append(MountedVolumeInfo(
                name: name,
                mountPath: url.path,
                totalGB: Double(total) / 1_000_000_000.0,
                availableGB: Double(avail) / 1_000_000_000.0
            ))
        }
        return results.prefix(4).map { $0 }
    }
}
