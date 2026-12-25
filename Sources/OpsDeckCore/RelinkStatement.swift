import Foundation

/// A Mac's statement that it restored a Mac it had removed, and asks that Mac to link again.
/// It names its purpose, the sender and the receiver, and the fresh nonce the receiver issued for this request,
/// so a signed roster or status copied from another exchange cannot stand in for it.
public struct RelinkStatement: Codable, Equatable, Sendable {
    public static let expectedPurpose = "opsdeck-relink-v1"

    public var purpose: String
    public var senderFingerprint: String
    public var receiverFingerprint: String
    public var nonce: String

    public init(senderFingerprint: String, receiverFingerprint: String, nonce: String, purpose: String = RelinkStatement.expectedPurpose) {
        self.purpose = purpose
        self.senderFingerprint = senderFingerprint
        self.receiverFingerprint = receiverFingerprint
        self.nonce = nonce
    }
}
