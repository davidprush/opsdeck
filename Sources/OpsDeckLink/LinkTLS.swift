import Foundation
import Security
import CryptoKit
import Network
import OpsDeckCore

// MARK: - Minimal DER

enum LinkDER {
    static func length(_ n: Int) -> Data {
        if n < 0x80 { return Data([UInt8(n)]) }
        var v = n
        var bytes: [UInt8] = []
        while v > 0 { bytes.insert(UInt8(v & 0xff), at: 0); v >>= 8 }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }
    static func tlv(_ tag: UInt8, _ body: Data) -> Data {
        var d = Data([tag]); d.append(length(body.count)); d.append(body); return d
    }
    static func sequence(_ parts: [Data]) -> Data { tlv(0x30, parts.reduce(Data(), +)) }
    static func set(_ parts: [Data]) -> Data { tlv(0x31, parts.reduce(Data(), +)) }
    static func integer(_ bytes: Data) -> Data {
        var b = [UInt8](bytes)
        while b.count > 1 && b[0] == 0 && b[1] < 0x80 { b.removeFirst() }
        if let first = b.first, first >= 0x80 { b.insert(0, at: 0) }
        return tlv(0x02, Data(b))
    }
    static func oid(_ body: [UInt8]) -> Data { tlv(0x06, Data(body)) }
    static let sha256WithRSA = sequence([oid([0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x0b]), tlv(0x05, Data())])
    static func utf8(_ s: String) -> Data { tlv(0x0c, Data(s.utf8)) }
    static func utcTime(_ date: Date) -> Data {
        let f = DateFormatter()
        f.dateFormat = "yyMMddHHmmss'Z'"
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        return tlv(0x17, Data(f.string(from: date).utf8))
    }
    static func bitString(_ d: Data) -> Data { var b = Data([0]); b.append(d); return tlv(0x03, b) }
    static func octetString(_ d: Data) -> Data { tlv(0x04, d) }
}

struct LinkTLV { var tag: UInt8; var body: Data; var full: Data }

enum LinkDERReader {
    static func read(_ d: Data, at i: inout Int) -> LinkTLV? {
        let b = [UInt8](d)
        let start = i
        guard i < b.count else { return nil }
        let tag = b[i]; i += 1
        guard i < b.count else { return nil }
        var l = Int(b[i]); i += 1
        if l & 0x80 != 0 {
            let n = l & 0x7f
            guard n > 0, n <= 4, i + n <= b.count else { return nil }
            l = 0
            for _ in 0..<n { l = (l << 8) | Int(b[i]); i += 1 }
        }
        guard i + l <= b.count else { return nil }
        let body = Data(b[i..<(i + l)])
        i += l
        return LinkTLV(tag: tag, body: body, full: Data(b[start..<i]))
    }

    static func children(_ d: Data) -> [LinkTLV] {
        var out: [LinkTLV] = []
        var i = 0
        while i < d.count {
            guard let t = read(d, at: &i) else { return [] }
            out.append(t)
        }
        return out
    }
}

// MARK: - TLS identity bound to the Ed25519 identity

/// The TLS certificate uses its own RSA key, because the platform TLS stack cannot use the Ed25519 identity key.
/// A private certificate extension carries the Ed25519 public key and that key's signature over the TLS public key,
/// so a peer can check that the certificate belongs to the Ed25519 identity it paired with.
enum LinkTLSBinding {
    /// 1.3.6.1.4.1.99999.1
    static let oid: [UInt8] = [0x2b, 0x06, 0x01, 0x04, 0x01, 0x86, 0x8d, 0x1f, 0x01]
    static let prefix = Data("opsdeck-tls-binding-v1".utf8)
    static let rsaEncryptionOID: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01]

    /// The Ed25519 public key that signed this certificate's TLS key, or nil when the certificate carries no valid binding.
    /// An unsigned certificate, or one whose binding signature does not verify, is never treated as bound.
    static func boundIdentityKey(certificateDER: Data) -> Data? {
        var i = 0
        guard let cert = LinkDERReader.read(certificateDER, at: &i), cert.tag == 0x30 else { return nil }
        guard let tbs = LinkDERReader.children(cert.body).first, tbs.tag == 0x30 else { return nil }
        let parts = LinkDERReader.children(tbs.body)
        guard let spki = parts.first(where: { p in
            guard p.tag == 0x30 else { return false }
            let c = LinkDERReader.children(p.body)
            guard c.count == 2, c[0].tag == 0x30, c[1].tag == 0x03 else { return false }
            guard let alg = LinkDERReader.children(c[0].body).first else { return false }
            return alg.tag == 0x06 && [UInt8](alg.body) == rsaEncryptionOID
        }) else { return nil }
        guard let wrapper = parts.first(where: { $0.tag == 0xa3 }),
              let extensions = LinkDERReader.children(wrapper.body).first else { return nil }
        for ext in LinkDERReader.children(extensions.body) {
            let c = LinkDERReader.children(ext.body)
            guard let id = c.first, id.tag == 0x06, [UInt8](id.body) == oid,
                  let value = c.last, value.tag == 0x04, value.body.count == 96 else { continue }
            let edPub = Data(value.body.prefix(32))
            let sig = Data(value.body.suffix(64))
            guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: edPub) else { return nil }
            var message = prefix
            message.append(spki.full)
            return key.isValidSignature(sig, for: message) ? edPub : nil
        }
        return nil
    }

    /// True when the certificate is bound to exactly the identity key in publicKeyBase64.
    static func certificate(_ der: Data, isBoundTo publicKeyBase64: String) -> Bool {
        guard let expected = Data(base64Encoded: publicKeyBase64), expected.count == 32,
              let bound = boundIdentityKey(certificateDER: der) else { return false }
        return bound == expected
    }
}

/// A TLS identity made in memory for this process. Nothing is stored in a keychain, so no prompt appears.
final class LinkTLSCredential: @unchecked Sendable {
    let identity: sec_identity_t

    init(identity nodeIdentity: NodeIdentity) throws {
        var err: Unmanaged<CFError>?
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
            kSecAttrIsPermanent as String: false
        ]
        guard let key = SecKeyCreateRandomKey(attrs as CFDictionary, &err),
              let pub = SecKeyCopyPublicKey(key),
              let pkcs1 = SecKeyCopyExternalRepresentation(pub, &err) as Data? else {
            throw OpsDeckPairingError.connectionFailed("Could not create the TLS key.")
        }
        let spki = LinkDER.sequence([
            LinkDER.sequence([LinkDER.oid(LinkTLSBinding.rsaEncryptionOID), LinkDER.tlv(0x05, Data())]),
            LinkDER.bitString(pkcs1)
        ])
        var toSign = LinkTLSBinding.prefix
        toSign.append(spki)
        let bindingSignature = try nodeIdentity.signer.signature(for: toSign)
        var extensionValue = Data(nodeIdentity.signer.publicKey.rawRepresentation)
        extensionValue.append(bindingSignature)
        let ext = LinkDER.sequence([LinkDER.oid(LinkTLSBinding.oid), LinkDER.octetString(extensionValue)])
        let name = LinkDER.sequence([LinkDER.set([LinkDER.sequence([LinkDER.oid([0x55, 0x04, 0x03]), LinkDER.utf8("OpsDeck")])])])
        var serial = Data(count: 16)
        serial.withUnsafeMutableBytes { _ = SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        let tbs = LinkDER.sequence([
            LinkDER.tlv(0xa0, LinkDER.integer(Data([2]))),
            LinkDER.integer(serial),
            LinkDER.sha256WithRSA,
            name,
            LinkDER.sequence([
                LinkDER.utcTime(Date().addingTimeInterval(-86400)),
                LinkDER.utcTime(Date().addingTimeInterval(86400 * 365 * 20))
            ]),
            name,
            spki,
            LinkDER.tlv(0xa3, LinkDER.sequence([ext]))
        ])
        guard let certSignature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, tbs as CFData, &err) as Data? else {
            throw OpsDeckPairingError.connectionFailed("Could not sign the TLS certificate.")
        }
        let certDER = LinkDER.sequence([tbs, LinkDER.sha256WithRSA, LinkDER.bitString(certSignature)])
        guard let cert = SecCertificateCreateWithData(nil, certDER as CFData),
              let secID = SecIdentityCreate(nil, cert, key),
              let sid = sec_identity_create(secID) else {
            throw OpsDeckPairingError.connectionFailed("Could not build the TLS identity.")
        }
        self.identity = sid
    }
}

enum LinkTLS {
    /// Mutual TLS. The peer must present a certificate, and it is accepted only when it is bound to an Ed25519 key.
    /// When expectedPublicKey is set, the certificate must be bound to exactly that key.
    static func parameters(credential: LinkTLSCredential, expectedPublicKey: String?, queue: DispatchQueue) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, credential.identity)
        sec_protocol_options_set_peer_authentication_required(tls.securityProtocolOptions, true)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
            let t = sec_trust_copy_ref(trust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(t) as? [SecCertificate], let leaf = chain.first else {
                complete(false)
                return
            }
            let der = SecCertificateCopyData(leaf) as Data
            guard let bound = LinkTLSBinding.boundIdentityKey(certificateDER: der) else {
                complete(false)
                return
            }
            if let expectedPublicKey, !expectedPublicKey.isEmpty {
                complete(Data(base64Encoded: expectedPublicKey) == bound)
            } else {
                complete(true)
            }
        }, queue)
        let params = NWParameters(tls: tls)
        params.allowLocalEndpointReuse = true
        return params
    }

    /// The Ed25519 key bound to the peer certificate of an established TLS connection, or nil.
    static func peerBoundKey(_ conn: NWConnection) -> Data? {
        guard let md = conn.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else { return nil }
        var leaf: Data?
        sec_protocol_metadata_access_peer_certificate_chain(md.securityProtocolMetadata) { (cert: sec_certificate_t) in
            if leaf == nil {
                leaf = SecCertificateCopyData(sec_certificate_copy_ref(cert).takeRetainedValue()) as Data
            }
        }
        guard let leaf else { return nil }
        return LinkTLSBinding.boundIdentityKey(certificateDER: leaf)
    }

    static func negotiatedVersion(_ conn: NWConnection) -> UInt16? {
        guard let md = conn.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else { return nil }
        return sec_protocol_metadata_get_negotiated_tls_protocol_version(md.securityProtocolMetadata).rawValue
    }
}

extension OpsDeckLinkService {
    /// TLS parameters for a raw test client. The client certificate is bound to a fresh Ed25519 identity,
    /// or to the given one when the test acts as that Mac.
    static func rawTestClientTLSParameters(identity: NodeIdentity = NodeIdentity()) throws -> NWParameters {
        let credential = try LinkTLSCredential(identity: identity)
        return LinkTLS.parameters(credential: credential, expectedPublicKey: nil, queue: .global())
    }
}
