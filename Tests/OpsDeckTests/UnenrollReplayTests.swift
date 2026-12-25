
import Foundation
import Network
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink
@testable import OpsDeckNode

private final class UnConn: @unchecked Sendable {
    let conn: NWConnection
    init(port: UInt16) { conn = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: try! OpsDeckLinkService.rawTestClientTLSParameters()) }

    func open() async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.stateUpdateHandler = { state in
                if case .ready = state { cont.resume() }
                if case .failed(let e) = state { cont.resume(throwing: e) }
            }
            conn.start(queue: .global())
        }
    }

    func send(_ message: OpsDeckWireMessage) async throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let body = try encoder.encode(message)
        var length = UInt32(body.count).bigEndian
        var framed = Data(bytes: &length, count: 4)
        framed.append(body)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.send(content: framed, completion: .contentProcessed { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            })
        }
    }

    func receiveExact(_ count: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            conn.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if let error { cont.resume(throwing: error) }
                else if let data, data.count == count { cont.resume(returning: data) }
                else { cont.resume(throwing: OpsDeckPairingError.connectionFailed("EOF")) }
            }
        }
    }

    func receive() async throws -> OpsDeckWireMessage {
        let header = try await receiveExact(4)
        let length = header.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian }
        let body = try await receiveExact(Int(length))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(OpsDeckWireMessage.self, from: body)
    }
}

private func fetchStatusForUnenroll(port: UInt16) async throws -> SignedStatusEnvelope<NodeTelemetrySnapshot>? {
    let c = UnConn(port: port)
    defer { c.conn.cancel() }
    try await c.open()
    try await c.send(OpsDeckWireMessage(kind: .statusRequest, nodeID: UUID().uuidString))
    return try await c.receive().signedStatus
}

/// Sends an unenroll notice carrying a captured signed status, with no pairing code.
private func sendUnenrollWithStatus(_ status: SignedStatusEnvelope<NodeTelemetrySnapshot>, claimedID: String, port: UInt16) async throws {
    let c = UnConn(port: port)
    defer { c.conn.cancel() }
    try await c.open()
    try await c.send(OpsDeckWireMessage(kind: .unenrollNotice, nodeID: claimedID, tlsFingerprint: status.tlsFingerprint,
                                        publicKeyBase64: status.signerPublicKeyBase64, reason: "Removed from fleet",
                                        signedStatus: status))
    try await Task.sleep(for: .seconds(1))
}

@Suite("Unenroll notices need a dedicated statement", .serialized)
@MainActor
struct UnenrollReplayTests {
    private func makeStateFolder() -> URL {
        URL(fileURLWithPath: "/tmp/od-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(condition())
    }

    @Test("A captured signed status replayed as an unenroll notice does not remove a linked Mac, and a genuine unenroll still does")
    func testReplayedStatusUnenrollRejected() async throws {
        let folders = [makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let desk = FleetNodeController(stateDirectory: folders[0], preferredPort: 49431)
        let windowed = FleetNodeController(stateDirectory: folders[1], preferredPort: 49432)
        let windowedID = windowed.localNodeID
        try desk.start(enableBonjour: false)
        try windowed.start(enableBonjour: false)
        defer {
            desk.stop()
            windowed.stop()
        }
        try await waitUntil { desk.isListening && windowed.isListening }
        try await windowed.link(host: "127.0.0.1", port: 49431, code: desk.pairingCode, expectedFingerprint: nil)
        try await waitUntil { desk.nodes.contains { $0.id == windowedID } }
        let epochBefore = desk.fleetEpoch

        let captured = try #require(try await fetchStatusForUnenroll(port: 49432))
        #expect(captured.signerNodeID == windowedID || captured.verify())
        try await Task.sleep(for: .seconds(1))
        try await sendUnenrollWithStatus(captured, claimedID: windowedID, port: 49431)
        try await Task.sleep(for: .seconds(1))
        #expect(desk.nodes.contains { $0.id == windowedID })
        #expect(desk.nodes.count == 2)
        #expect(desk.fleetEpoch == epochBefore)
        #expect(!desk.unenrolledIDs.contains(windowedID))

        // A genuine unenroll by the linked Mac still removes it from the desk.
        windowed.removeNode(try #require(windowed.nodes.first { $0.id == desk.localNodeID }))
        try await waitUntil { !desk.nodes.contains { $0.id == windowedID } }
        #expect(!desk.nodes.contains { $0.id == windowedID })
    }
}
