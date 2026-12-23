import Foundation

/// A node's own statement of what runs it: "headless" for opsdeckctl serve, "windowed" for the OpsDeck app.
/// It is signed on its own, apart from the status, so the bytes covered by the status signature do not change
/// and builds that do not know this statement still verify each other.
public struct NodeKindStatement: Codable, Equatable, Sendable {
    /// Names this statement, so a signature made for something else cannot pass as a node kind.
    public static let expectedPurpose = "opsdeck-node-kind-v1"

    public var purpose: String
    public var nodeKind: String

    public init(nodeKind: String, purpose: String = NodeKindStatement.expectedPurpose) {
        self.purpose = purpose
        self.nodeKind = nodeKind
    }
}
