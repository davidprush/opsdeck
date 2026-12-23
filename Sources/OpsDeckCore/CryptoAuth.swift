import Foundation
import CryptoKit

public typealias Ed25519Signer = Curve25519.Signing.PrivateKey

public struct NodeIdentity: Sendable {
    public let nodeID: String
    public let signer: Ed25519Signer
    public let publicKeyBase64: String
    public let tlsFingerprint: String

    public init(nodeID: String = UUID().uuidString, signer: Ed25519Signer = Ed25519Signer()) {
        self.nodeID = nodeID
        self.signer = signer
        let pubRaw = signer.publicKey.rawRepresentation
        self.publicKeyBase64 = pubRaw.base64EncodedString()
        let digest = SHA256.hash(data: pubRaw)
        self.tlsFingerprint = digest.map { String(format: "%02x", $0) }.joined()
    }

    public var shortFingerprint: String {
        String(tlsFingerprint.prefix(16))
    }

    public var formattedFingerprint: String {
        let prefix = tlsFingerprint.prefix(24)
        var groups: [String] = []
        var idx = prefix.startIndex
        while idx < prefix.endIndex {
            let next = prefix.index(idx, offsetBy: 4, limitedBy: prefix.endIndex) ?? prefix.endIndex
            groups.append(String(prefix[idx..<next]).uppercased())
            idx = next
        }
        return groups.joined(separator: ":")
    }

    public func sign<T: Encodable>(_ payload: T) throws -> SignedStatusEnvelope<T> {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let payloadData = try encoder.encode(payload)
        let timestamp = Date()
        var message = Data()
        message.append(payloadData)
        message.append(Data(SignedTimestamp.wireString(from: timestamp).utf8))
        let signature = try signer.signature(for: message)
        return SignedStatusEnvelope(
            signerNodeID: nodeID,
            signerPublicKeyBase64: publicKeyBase64,
            tlsFingerprint: tlsFingerprint,
            signedAt: timestamp,
            payload: payload,
            signatureBase64: signature.base64EncodedString()
        )
    }
}

public struct SignedStatusEnvelope<T: Codable & Sendable>: Codable, Sendable {
    public let signerNodeID: String
    public let signerPublicKeyBase64: String
    public let tlsFingerprint: String
    public let signedAt: Date
    public let payload: T
    public let signatureBase64: String

    public init(
        signerNodeID: String,
        signerPublicKeyBase64: String,
        tlsFingerprint: String,
        signedAt: Date,
        payload: T,
        signatureBase64: String
    ) {
        self.signerNodeID = signerNodeID
        self.signerPublicKeyBase64 = signerPublicKeyBase64
        self.tlsFingerprint = tlsFingerprint
        self.signedAt = signedAt
        self.payload = payload
        self.signatureBase64 = signatureBase64
    }

    public func verify(expectedFingerprint: String? = nil, maxClockSkewSeconds: TimeInterval = 90) -> Bool {
        guard abs(Date().timeIntervalSince(signedAt)) <= maxClockSkewSeconds else { return false }
        guard let pubData = Data(base64Encoded: signerPublicKeyBase64),
              let sigData = Data(base64Encoded: signatureBase64),
              let pubKey = try? Curve25519.Signing.PublicKey(rawRepresentation: pubData) else {
            return false
        }
        let computedFP = SHA256.hash(data: pubData).map { String(format: "%02x", $0) }.joined()
        guard computedFP == tlsFingerprint else { return false }
        if let expected = expectedFingerprint, !expected.isEmpty, expected != computedFP {
            return false
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let payloadData = try? encoder.encode(payload) else { return false }
        var message = Data()
        message.append(payloadData)
        message.append(Data(SignedTimestamp.wireString(from: signedAt).utf8))
        return pubKey.isValidSignature(sigData, for: message)
    }
}

/// Proof that a pairing party holds its identity key for this one pairing exchange.
/// The signature covers the server's fresh challenge nonce, both fingerprints and the sender's role,
/// so a signed status copied from an earlier exchange cannot stand in for it.
public enum PairingBinding {
    public static func message(role: String, nonce: String, clientFingerprint: String, serverFingerprint: String) -> Data {
        Data("opsdeck-pair-bind-v1|\(role)|\(nonce)|\(clientFingerprint.lowercased())|\(serverFingerprint.lowercased())".utf8)
    }
}

extension NodeIdentity {
    public func signPairingBinding(role: String, nonce: String, clientFingerprint: String, serverFingerprint: String) -> String? {
        let data = PairingBinding.message(role: role, nonce: nonce, clientFingerprint: clientFingerprint, serverFingerprint: serverFingerprint)
        return (try? signer.signature(for: data))?.base64EncodedString()
    }

    /// True when the signature was made by the key behind publicKeyBase64 over this exchange's binding message.
    public static func verifyPairingBinding(
        _ signatureBase64: String?,
        publicKeyBase64: String,
        role: String,
        nonce: String,
        clientFingerprint: String,
        serverFingerprint: String
    ) -> Bool {
        guard let signatureBase64, !nonce.isEmpty,
              let pubData = Data(base64Encoded: publicKeyBase64),
              let sig = Data(base64Encoded: signatureBase64),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: pubData) else { return false }
        return key.isValidSignature(sig, for: PairingBinding.message(role: role, nonce: nonce, clientFingerprint: clientFingerprint, serverFingerprint: serverFingerprint))
    }
}

public enum PairingCodeAuth {
    public static func generateSixDigitCode() -> String {
        let value = Int.random(in: 0..<1_000_000)
        return String(format: "%06d", value)
    }

    public static func isValidSixDigitCode(_ code: String) -> Bool {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count == 6 && trimmed.allSatisfy(\.isNumber)
    }

    public static func generateNonce() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
        return Data(bytes).base64EncodedString()
    }

    public static func generateFleetPSK() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
        return Data(bytes).base64EncodedString()
    }

    public static func computeProof(code: String, nonce: String, clientFingerprint: String, serverFingerprint: String) -> String {
        let key = SymmetricKey(data: Data(code.utf8))
        let material = "\(nonce)|\(clientFingerprint)|\(serverFingerprint)"
        let mac = HMAC<SHA256>.authenticationCode(for: Data(material.utf8), using: key)
        return Data(mac).map { String(format: "%02x", $0) }.joined()
    }

    public static func verifyProof(
        _ proof: String,
        code: String,
        nonce: String,
        clientFingerprint: String,
        serverFingerprint: String
    ) -> Bool {
        let expected = computeProof(
            code: code,
            nonce: nonce,
            clientFingerprint: clientFingerprint,
            serverFingerprint: serverFingerprint
        )
        return constantTimeEqual(proof, expected)
    }

    private static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        guard aBytes.count == bBytes.count else { return false }
        var diff: UInt8 = 0
        for i in aBytes.indices { diff |= aBytes[i] ^ bBytes[i] }
        return diff == 0
    }
}

/// The timestamp text that a signature covers.
/// It is exactly the text the wire format carries for that date: whole seconds, truncated.
/// ISO8601DateFormatter rounds to the nearest second, so a date in the last half millisecond of a second
/// was signed as the next second but sent as the current one, and the signature failed after the round trip.
enum SignedTimestamp {
    static func wireString(from date: Date) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(date), let text = String(data: data, encoding: .utf8) else { return "" }
        return text.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }
}
