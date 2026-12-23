
import Foundation
import Testing
@testable import OpsDeckCore
@testable import OpsDeckLink
@testable import OpsDeckNode

@Suite("Signed node kind on fleet cards", .serialized)
@MainActor
struct SignedNodeKindTests {
    private func makeStateFolder() -> URL {
        URL(fileURLWithPath: "/tmp/od-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }

    private func remote(_ id: String, verified: Bool?, runsHeadless: Bool?) -> FleetNode {
        FleetNode(id: id, displayName: id, chipName: "M1", memoryTotalGB: 16, isLocal: false,
                  runsHeadless: runsHeadless, kindVerified: verified)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(condition())
    }

    @Test("A changed unsigned nodeKind does not change the card label")
    func testUnsignedKindIsNotTrusted() throws {
        let peer = NodeIdentity()
        let signed = try peer.sign(NodeKindStatement(nodeKind: "windowed"))
        // The signed statement says windowed; the unsigned field says headless.
        let message = OpsDeckWireMessage(kind: .statusResponse, nodeID: peer.nodeID, tlsFingerprint: peer.tlsFingerprint,
                                         nodeKind: "headless", signedNodeKind: signed)
        let verified = FleetNode.verifiedHeadless(from: message.signedNodeKind, peerID: peer.nodeID, fingerprint: peer.tlsFingerprint)
        #expect(verified == false)
        var node = remote("w", verified: verified == nil ? nil : true, runsHeadless: verified)
        #expect(node.cardKindLabel == nil)
        // Only the unsigned field, changed to headless: nothing is confirmed.
        let unsignedOnly = OpsDeckWireMessage(kind: .statusResponse, nodeID: peer.nodeID, tlsFingerprint: peer.tlsFingerprint,
                                              nodeKind: "headless")
        let none = FleetNode.verifiedHeadless(from: unsignedOnly.signedNodeKind, peerID: peer.nodeID, fingerprint: peer.tlsFingerprint)
        #expect(none == nil)
        node = remote("u", verified: nil, runsHeadless: FleetNode.headlessFlag(fromReported: unsignedOnly.nodeKind))
        #expect(node.cardKindLabel == "KIND UNKNOWN")
    }

    @Test("A valid signed headless kind shows HEADLESS, a valid signed windowed kind does not")
    func testValidSignedKinds() throws {
        let peer = NodeIdentity()
        let headless = try peer.sign(NodeKindStatement(nodeKind: "headless"))
        let windowed = try peer.sign(NodeKindStatement(nodeKind: "windowed"))
        let h = FleetNode.verifiedHeadless(from: headless, peerID: peer.nodeID, fingerprint: peer.tlsFingerprint)
        let w = FleetNode.verifiedHeadless(from: windowed, peerID: peer.nodeID, fingerprint: peer.tlsFingerprint)
        #expect(h == true)
        #expect(w == false)
        #expect(remote("h", verified: true, runsHeadless: h).cardKindLabel == "HEADLESS")
        #expect(remote("w", verified: true, runsHeadless: w).cardKindLabel == nil)
    }

    @Test("A missing or invalid kind signature shows KIND UNKNOWN on a linked Mac")
    func testMissingOrInvalidSignature() throws {
        let peer = NodeIdentity()
        let other = NodeIdentity()
        #expect(FleetNode.verifiedHeadless(from: nil, peerID: peer.nodeID, fingerprint: peer.tlsFingerprint) == nil)

        // Signed by another identity.
        let forged = try other.sign(NodeKindStatement(nodeKind: "headless"))
        #expect(FleetNode.verifiedHeadless(from: forged, peerID: peer.nodeID, fingerprint: peer.tlsFingerprint) == nil)

        // Payload changed after signing.
        let good = try peer.sign(NodeKindStatement(nodeKind: "windowed"))
        let tampered = SignedStatusEnvelope(signerNodeID: good.signerNodeID, signerPublicKeyBase64: good.signerPublicKeyBase64,
                                            tlsFingerprint: good.tlsFingerprint, signedAt: good.signedAt,
                                            payload: NodeKindStatement(nodeKind: "headless"), signatureBase64: good.signatureBase64)
        #expect(FleetNode.verifiedHeadless(from: tampered, peerID: peer.nodeID, fingerprint: peer.tlsFingerprint) == nil)

        // A signature made for another purpose.
        let wrongPurpose = try peer.sign(NodeKindStatement(nodeKind: "headless", purpose: "something-else"))
        #expect(FleetNode.verifiedHeadless(from: wrongPurpose, peerID: peer.nodeID, fingerprint: peer.tlsFingerprint) == nil)

        // The peer's status signature is not a kind statement.
        let status = try peer.sign(NodeTelemetrySnapshot())
        let reused = SignedStatusEnvelope(signerNodeID: status.signerNodeID, signerPublicKeyBase64: status.signerPublicKeyBase64,
                                          tlsFingerprint: status.tlsFingerprint, signedAt: status.signedAt,
                                          payload: NodeKindStatement(nodeKind: "headless"), signatureBase64: status.signatureBase64)
        #expect(FleetNode.verifiedHeadless(from: reused, peerID: peer.nodeID, fingerprint: peer.tlsFingerprint) == nil)

        #expect(remote("m", verified: nil, runsHeadless: nil).cardKindLabel == "KIND UNKNOWN")
        // An unsigned kind saved by 3c53d69 is not treated as confirmed.
        #expect(remote("s", verified: nil, runsHeadless: true).cardKindLabel == "KIND UNKNOWN")
    }

    @Test("This Mac's own card knows its kind and is never KIND UNKNOWN")
    func testLocalCard() {
        var local = FleetNode(id: "me", displayName: "Me", chipName: "M1", memoryTotalGB: 16, isLocal: true, runsHeadless: false)
        #expect(local.cardKindLabel == nil)
        local.runsHeadless = true
        #expect(local.cardKindLabel == "HEADLESS")
    }

    @Test("The status signature covers the same bytes as before, so older and newer builds still verify each other")
    func testOlderSignatureCompatibility() throws {
        let peer = NodeIdentity()
        let snap = NodeTelemetrySnapshot(cpuPercent: 12, ramUsedGB: 4, ramTotalGB: 16)
        let signed = try peer.sign(snap)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let payloadJSON = String(decoding: try encoder.encode(snap), as: UTF8.self)
        #expect(!payloadJSON.contains("nodeKind"))
        #expect(!payloadJSON.contains("Kind"))

        // A new build's message carries the separate signed kind; the status inside still verifies.
        let message = OpsDeckWireMessage(kind: .statusResponse, nodeID: peer.nodeID, tlsFingerprint: peer.tlsFingerprint,
                                         signedStatus: signed, nodeKind: "headless",
                                         signedNodeKind: try peer.sign(NodeKindStatement(nodeKind: "headless")))
        let wireEncoder = JSONEncoder()
        wireEncoder.dateEncodingStrategy = .iso8601
        let wire = try wireEncoder.encode(message)
        #expect(String(decoding: wire, as: UTF8.self).contains("signedNodeKind"))

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // An older build ignores fields it does not know and reads the same signed status.
        struct OlderWireMessage: Decodable {
            var signedStatus: SignedStatusEnvelope<NodeTelemetrySnapshot>?
        }
        let older = try decoder.decode(OlderWireMessage.self, from: wire)
        #expect(try #require(older.signedStatus).verify(expectedFingerprint: peer.tlsFingerprint))

        // An older build's message has no signed kind; a new build verifies its status and leaves the kind unknown.
        var oldObject = try #require(JSONSerialization.jsonObject(with: try wireEncoder.encode(
            OpsDeckWireMessage(kind: .statusResponse, nodeID: peer.nodeID, tlsFingerprint: peer.tlsFingerprint, signedStatus: signed)
        )) as? [String: Any])
        oldObject.removeValue(forKey: "signedNodeKind")
        oldObject.removeValue(forKey: "nodeKind")
        let oldWire = try JSONSerialization.data(withJSONObject: oldObject)
        let decoded = try decoder.decode(OpsDeckWireMessage.self, from: oldWire)
        #expect(decoded.signedNodeKind == nil)
        #expect(FleetNode.verifiedHeadless(from: decoded.signedNodeKind, peerID: peer.nodeID, fingerprint: peer.tlsFingerprint) == nil)
    }

    @Test("Linked nodes confirm their kind with a signature; the label survives a relaunch only as a verified kind")
    func testLiveSignedKinds() async throws {
        let folders = [makeStateFolder(), makeStateFolder(), makeStateFolder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        var desk = FleetNodeController(stateDirectory: folders[0], preferredPort: 47973)
        let headless = FleetNodeController(stateDirectory: folders[1], preferredPort: 47974, nodeKind: .headless)
        let windowed = FleetNodeController(stateDirectory: folders[2], preferredPort: 47975)
        let deskID = desk.localNodeID
        let headlessID = headless.localNodeID
        let windowedID = windowed.localNodeID
        try desk.start(enableBonjour: false)
        try headless.start(enableBonjour: false)
        try windowed.start(enableBonjour: false)
        defer {
            desk.stop()
            headless.stop()
            windowed.stop()
        }
        try await waitUntil { desk.isListening && headless.isListening && windowed.isListening }
        try await desk.link(host: "127.0.0.1", port: 47974, code: headless.pairingCode, expectedFingerprint: nil)
        try await windowed.link(host: "127.0.0.1", port: 47973, code: desk.pairingCode, expectedFingerprint: nil)
        try await waitUntil { desk.nodes.contains { $0.id == windowedID } }
        for _ in 0..<3 {
            await desk.checkFleet()
            await headless.checkFleet()
            await windowed.checkFleet()
        }
        try await waitUntil {
            desk.nodes.first { $0.id == headlessID }?.kindVerified == true
                && desk.nodes.first { $0.id == windowedID }?.kindVerified == true
        }
        #expect(desk.nodes.first { $0.id == headlessID }?.cardKindLabel == "HEADLESS")
        #expect(desk.nodes.first { $0.id == windowedID }?.cardKindLabel == nil)
        #expect(desk.nodes.first { $0.id == deskID }?.cardKindLabel == nil)
        #expect(headless.nodes.first { $0.id == deskID }?.cardKindLabel == nil)
        #expect(windowed.nodes.first { $0.id == deskID }?.cardKindLabel == nil)
        #expect(windowed.nodes.first { $0.id == headlessID }?.cardKindLabel == "HEADLESS") // learned through the roster and checks

        desk.stop()
        desk = FleetNodeController(stateDirectory: folders[0], preferredPort: 47973)
        #expect(desk.nodes.first { $0.id == headlessID }?.cardKindLabel == "HEADLESS")
        #expect(desk.nodes.first { $0.id == windowedID }?.cardKindLabel == nil)
    }

    @Test("A kind saved by 3c53d69 without the verified mark is not restored")
    func testSavedUnsignedKindNotRestored() throws {
        let folder = makeStateFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = FleetPersistenceStore(directoryURL: folder)
        var state = store.load()
        let localID = store.loadOrCreateIdentity().nodeID
        var record = PersistedPeerRecord(id: "old-peer", displayName: "Old", chipName: "M1", memoryTotalGB: 16,
                                         hostAddress: "127.0.0.1", port: 47999, linkType: .loopback,
                                         tlsFingerprint: "fp", publicKeyBase64: "", fleetPSK: "")
        record.runsHeadless = true // as 3c53d69 saved it, from the unsigned field
        record.kindVerified = nil
        state.peers = [record]
        try store.save(state)
        let node = FleetNodeController(stateDirectory: folder, preferredPort: 47976)
        let peer = try #require(node.nodes.first { $0.id == "old-peer" })
        #expect(peer.runsHeadless == nil)
        #expect(peer.cardKindLabel == "KIND UNKNOWN")
        #expect(node.nodes.first { $0.id == localID }?.cardKindLabel == nil)
    }
}
