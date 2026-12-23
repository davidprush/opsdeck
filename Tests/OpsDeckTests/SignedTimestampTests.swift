
import Foundation
import Testing
@testable import OpsDeckCore

@Suite("Signed timestamps")
struct SignedTimestampTests {
    private func fraction(_ date: Date) -> Double {
        date.timeIntervalSince1970 - date.timeIntervalSince1970.rounded(.down)
    }

    private func roundTrip<T: Codable & Sendable>(_ env: SignedStatusEnvelope<T>) throws -> SignedStatusEnvelope<T> {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(SignedStatusEnvelope<T>.self, from: encoder.encode(env))
    }

    /// An envelope whose signedAt is the given date, signed the way NodeIdentity.sign signs.
    private func envelopeSignedLikeTheApp(at date: Date, identity: NodeIdentity, payload: NodeTelemetrySnapshot) throws -> SignedStatusEnvelope<NodeTelemetrySnapshot> {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        var message = try encoder.encode(payload)
        message.append(Data(SignedTimestamp.wireString(from: date).utf8))
        let signature = try identity.signer.signature(for: message)
        return SignedStatusEnvelope(
            signerNodeID: identity.nodeID,
            signerPublicKeyBase64: identity.publicKeyBase64,
            tlsFingerprint: identity.tlsFingerprint,
            signedAt: date,
            payload: payload,
            signatureBase64: signature.base64EncodedString()
        )
    }

    @Test("A signature made at a fixed time ending in .9997 s still verifies after it is sent and received")
    func testTimestampEndingIn9997() throws {
        let identity = NodeIdentity()
        let now = Date().timeIntervalSince1970
        let fixed = Date(timeIntervalSince1970: now.rounded(.down) - 10 + 0.9997)
        #expect(fraction(fixed) > 0.9995)
        let env = try envelopeSignedLikeTheApp(at: fixed, identity: identity, payload: NodeTelemetrySnapshot())
        #expect(env.verify())
        let received = try roundTrip(env)
        #expect(received.verify())
    }

    @Test("Signatures verify after a round trip wherever in the second they were made")
    func testRoundTripAnywhereInSecond() throws {
        let identity = NodeIdentity()
        var checked = 0
        var late = 0
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline && late < 2 {
            let env = try identity.sign(NodeTelemetrySnapshot())
            let f = fraction(env.signedAt)
            if f >= 0.9995 { late += 1 }
            let received = try roundTrip(env)
            #expect(received.verify(), "signed at fraction \(f)")
            checked += 1
        }
        #expect(checked > 0)
        print("timestamp round trips checked=\(checked) in last 0.5 ms=\(late)")
    }
}
