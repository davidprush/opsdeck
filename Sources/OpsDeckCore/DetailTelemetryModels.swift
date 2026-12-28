import Foundation

public enum InspectorRefreshInterval: String, Codable, CaseIterable, Identifiable, Sendable {
    case ms500 = "500ms"
    case s1 = "1s"
    case s2 = "2s"
    case s5 = "5s"

    public var id: String { rawValue }

    public var seconds: TimeInterval {
        switch self {
        case .ms500: return 0.5
        case .s1: return 1.0
        case .s2: return 2.0
        case .s5: return 5.0
        }
    }
}

public struct CoreUsageSample: Codable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var isPerformanceCore: Bool
    public var usagePercent: Double

    public init(id: Int, isPerformanceCore: Bool, usagePercent: Double) {
        self.id = id
        self.isPerformanceCore = isPerformanceCore
        self.usagePercent = min(100, max(0, usagePercent))
    }
}

public struct CPUDetailSnapshot: Codable, Equatable, Sendable {
    public var totalPercent: Double
    public var userPercent: Double
    public var systemPercent: Double
    public var idlePercent: Double
    public var perCore: [CoreUsageSample]
    public var performanceCoreCount: Int
    public var efficiencyCoreCount: Int
    public var loadAverage1m: Double
    public var loadAverage5m: Double
    public var loadAverage15m: Double
    public var uptimeSeconds: TimeInterval
    public var chipName: String
    public var coreSummary: String
    public var thermal: ThermalLevel
    public var hasBattery: Bool
    public var batteryPercent: Double?
    public var batteryCharging: Bool?

    public init(
        totalPercent: Double = 0,
        userPercent: Double = 0,
        systemPercent: Double = 0,
        idlePercent: Double = 100,
        perCore: [CoreUsageSample] = [],
        performanceCoreCount: Int = 0,
        efficiencyCoreCount: Int = 0,
        loadAverage1m: Double = 0,
        loadAverage5m: Double = 0,
        loadAverage15m: Double = 0,
        uptimeSeconds: TimeInterval = 0,
        chipName: String = "Apple Silicon",
        coreSummary: String = "",
        thermal: ThermalLevel = .nominal,
        hasBattery: Bool = false,
        batteryPercent: Double? = nil,
        batteryCharging: Bool? = nil
    ) {
        self.totalPercent = min(100, max(0, totalPercent))
        self.userPercent = min(100, max(0, userPercent))
        self.systemPercent = min(100, max(0, systemPercent))
        self.idlePercent = min(100, max(0, idlePercent))
        self.perCore = perCore
        self.performanceCoreCount = max(0, performanceCoreCount)
        self.efficiencyCoreCount = max(0, efficiencyCoreCount)
        self.loadAverage1m = max(0, loadAverage1m)
        self.loadAverage5m = max(0, loadAverage5m)
        self.loadAverage15m = max(0, loadAverage15m)
        self.uptimeSeconds = max(0, uptimeSeconds)
        self.chipName = chipName
        self.coreSummary = coreSummary
        self.thermal = thermal
        self.hasBattery = hasBattery
        self.batteryPercent = batteryPercent.map { min(100, max(0, $0)) }
        self.batteryCharging = batteryCharging
    }
}

/// 100% unprivileged Apple Silicon GPU snapshot (zero root helper, cleanly omits MHz/W).
public struct GPUDetailSnapshot: Codable, Equatable, Sendable {
    public var utilizationPercent: Double
    public var rendererPercent: Double?
    public var tilerPercent: Double?
    public var vramUsedGB: Double
    public var vramTotalGB: Double
    public var deviceName: String

    public init(
        utilizationPercent: Double = 0,
        rendererPercent: Double? = nil,
        tilerPercent: Double? = nil,
        vramUsedGB: Double = 0,
        vramTotalGB: Double = 16,
        deviceName: String = "Apple GPU"
    ) {
        self.utilizationPercent = min(100, max(0, utilizationPercent))
        self.rendererPercent = rendererPercent.map { min(100, max(0, $0)) }
        self.tilerPercent = tilerPercent.map { min(100, max(0, $0)) }
        self.vramUsedGB = max(0, vramUsedGB)
        self.vramTotalGB = max(0.1, vramTotalGB)
        self.deviceName = deviceName
    }

    public var vramUsedPercent: Double {
        guard vramTotalGB > 0 else { return 0 }
        return min(100, max(0, (vramUsedGB / vramTotalGB) * 100.0))
    }
}

public enum MemoryPressureLevel: String, Codable, Equatable, Sendable {
    case normal
    case warning
    case critical

    public var label: String {
        switch self {
        case .normal: return "Normal"
        case .warning: return "Warning"
        case .critical: return "Critical"
        }
    }
}

public struct MemoryDetailSnapshot: Codable, Equatable, Sendable {
    public var totalGB: Double
    public var usedGB: Double
    public var appGB: Double
    public var wiredGB: Double
    public var compressedGB: Double
    public var cachedGB: Double
    public var availableGB: Double
    public var freeGB: Double
    public var swapUsedGB: Double
    public var swapTotalGB: Double
    public var pressureLevel: MemoryPressureLevel

    public init(
        totalGB: Double = 16,
        usedGB: Double = 0,
        appGB: Double = 0,
        wiredGB: Double = 0,
        compressedGB: Double = 0,
        cachedGB: Double = 0,
        availableGB: Double = 0,
        freeGB: Double = 0,
        swapUsedGB: Double = 0,
        swapTotalGB: Double = 0,
        pressureLevel: MemoryPressureLevel = .normal
    ) {
        self.totalGB = max(1, totalGB)
        self.usedGB = max(0, usedGB)
        self.appGB = max(0, appGB)
        self.wiredGB = max(0, wiredGB)
        self.compressedGB = max(0, compressedGB)
        self.cachedGB = max(0, cachedGB)
        self.availableGB = max(0, availableGB)
        self.freeGB = max(0, freeGB)
        self.swapUsedGB = max(0, swapUsedGB)
        self.swapTotalGB = max(0, swapTotalGB)
        self.pressureLevel = pressureLevel
    }

    public var usedPercent: Double {
        guard totalGB > 0 else { return 0 }
        return min(100, max(0, (usedGB / totalGB) * 100.0))
    }

    public var swapPercent: Double {
        guard swapTotalGB > 0 else { return 0 }
        return min(100, max(0, (swapUsedGB / swapTotalGB) * 100.0))
    }
}

public struct DiskVolumeDetail: Codable, Equatable, Identifiable, Sendable {
    public var id: String { mountPath }
    public var name: String
    public var mountPath: String
    public var totalGB: Double
    public var availableGB: Double
    public var readMBps: Double
    public var writeMBps: Double

    public init(
        name: String,
        mountPath: String,
        totalGB: Double,
        availableGB: Double,
        readMBps: Double = 0,
        writeMBps: Double = 0
    ) {
        self.name = name
        self.mountPath = mountPath
        self.totalGB = max(0, totalGB)
        self.availableGB = max(0, availableGB)
        self.readMBps = max(0, readMBps)
        self.writeMBps = max(0, writeMBps)
    }

    public var usedGB: Double { max(0, totalGB - availableGB) }
    public var usedPercent: Double {
        guard totalGB > 0 else { return 0 }
        return min(100, max(0, (usedGB / totalGB) * 100.0))
    }
}

public struct NetworkInterfaceDetail: Codable, Equatable, Identifiable, Sendable {
    public var id: String { name }
    public var name: String
    public var displayName: String
    public var linkType: LinkType
    public var isUp: Bool
    public var downloadBytesPerSec: Double
    public var uploadBytesPerSec: Double
    public var sessionDownloadBytes: UInt64
    public var sessionUploadBytes: UInt64

    public init(
        name: String,
        displayName: String,
        linkType: LinkType,
        isUp: Bool,
        downloadBytesPerSec: Double = 0,
        uploadBytesPerSec: Double = 0,
        sessionDownloadBytes: UInt64 = 0,
        sessionUploadBytes: UInt64 = 0
    ) {
        self.name = name
        self.displayName = displayName
        self.linkType = linkType
        self.isUp = isUp
        self.downloadBytesPerSec = max(0, downloadBytesPerSec)
        self.uploadBytesPerSec = max(0, uploadBytesPerSec)
        self.sessionDownloadBytes = sessionDownloadBytes
        self.sessionUploadBytes = sessionUploadBytes
    }
}

public struct ProcessEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: Int32 { pid }
    public var pid: Int32
    public var parentPID: Int32
    public var program: String
    public var command: String
    public var threads: Int32
    public var user: String
    public var memoryMB: Double
    public var cpuPercent: Double

    public init(
        pid: Int32,
        parentPID: Int32 = 0,
        program: String,
        command: String,
        threads: Int32 = 1,
        user: String = "",
        memoryMB: Double = 0,
        cpuPercent: Double = 0
    ) {
        self.pid = pid
        self.parentPID = parentPID
        self.program = program
        self.command = command
        self.threads = max(0, threads)
        self.user = user
        self.memoryMB = max(0, memoryMB)
        self.cpuPercent = max(0, cpuPercent)
    }
}

public struct NodeDetailTelemetrySnapshot: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var nodeID: String
    public var sampledAt: Date
    public var cpu: CPUDetailSnapshot
    public var gpu: GPUDetailSnapshot
    public var memory: MemoryDetailSnapshot
    public var disks: [DiskVolumeDetail]
    public var diskReadMBps: Double
    public var diskWriteMBps: Double
    public var networkInterfaces: [NetworkInterfaceDetail]
    public var processes: [ProcessEntry]
    public var remoteProcessControlAllowed: Bool

    public init(
        protocolVersion: Int = 2,
        nodeID: String,
        sampledAt: Date = Date(),
        cpu: CPUDetailSnapshot = CPUDetailSnapshot(),
        gpu: GPUDetailSnapshot = GPUDetailSnapshot(),
        memory: MemoryDetailSnapshot = MemoryDetailSnapshot(),
        disks: [DiskVolumeDetail] = [],
        diskReadMBps: Double = 0,
        diskWriteMBps: Double = 0,
        networkInterfaces: [NetworkInterfaceDetail] = [],
        processes: [ProcessEntry] = [],
        remoteProcessControlAllowed: Bool = false
    ) {
        self.protocolVersion = protocolVersion
        self.nodeID = nodeID
        self.sampledAt = sampledAt
        self.cpu = cpu
        self.gpu = gpu
        self.memory = memory
        self.disks = disks
        self.diskReadMBps = max(0, diskReadMBps)
        self.diskWriteMBps = max(0, diskWriteMBps)
        self.networkInterfaces = networkInterfaces
        self.processes = processes
        self.remoteProcessControlAllowed = remoteProcessControlAllowed
    }
}

public enum ProcessSignal: String, Codable, Equatable, Sendable {
    case terminate
    case kill

    public var posixSignal: Int32 {
        switch self {
        case .terminate: return SIGTERM
        case .kill: return SIGKILL
        }
    }

    public var label: String {
        switch self {
        case .terminate: return "Terminate (SIGTERM)"
        case .kill: return "Force Kill (SIGKILL)"
        }
    }
}

public struct ProcessActionRequest: Codable, Equatable, Sendable {
    public var pid: Int32
    public var signal: ProcessSignal
    public var nonce: String
    public var timestamp: Date

    public init(pid: Int32, signal: ProcessSignal, nonce: String = UUID().uuidString, timestamp: Date = Date()) {
        self.pid = pid
        self.signal = signal
        self.nonce = nonce
        self.timestamp = timestamp
    }
}

public struct ProcessActionResponse: Codable, Equatable, Sendable {
    public var pid: Int32
    public var accepted: Bool
    public var reason: String?

    public init(pid: Int32, accepted: Bool, reason: String? = nil) {
        self.pid = pid
        self.accepted = accepted
        self.reason = reason
    }
}

public enum DetailTelemetryFetchResult: Sendable {
    case snapshot(NodeDetailTelemetrySnapshot)
    case unsupportedPeer(String)
    case unavailable(String)
}
