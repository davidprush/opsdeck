import Foundation

/// A linked Mac's statement that it removed the receiving Mac from the fleet.
/// It names its purpose, the sender and the receiver, and the fresh nonce the receiver issued for this notice,
/// so a signed status or roster copied from another exchange cannot stand in for it.
public struct UnenrollStatement: Codable, Equatable, Sendable {
    public static let expectedPurpose = "opsdeck-unenroll-v1"

    public var purpose: String
    public var senderFingerprint: String
    public var receiverFingerprint: String
    public var nonce: String

    public init(senderFingerprint: String, receiverFingerprint: String, nonce: String, purpose: String = UnenrollStatement.expectedPurpose) {
        self.purpose = purpose
        self.senderFingerprint = senderFingerprint
        self.receiverFingerprint = receiverFingerprint
        self.nonce = nonce
    }
}
