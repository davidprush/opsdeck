
import Foundation
import Testing
@testable import OpsDeckCore
@testable import OpsDeckNode
@testable import OpsDeckUI

/// Exercises the Add Mac form's logic (OpsDeckViewModel.submitPairMac, which the sheet's Link Mac button calls)
/// against a headless node started by this test, with no GUI session and no environment variables.
@Suite("Add Mac form", .serialized)
@MainActor
struct AddMacFormTests {
    private func folder() -> URL { URL(fileURLWithPath: "/tmp/od-\(UUID().uuidString.prefix(8))", isDirectory: true) }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<160 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
    }

    @Test("The Add Mac form refuses a wrong code and a wrong fingerprint prefix, then links a running headless node")
    func testAddMacForm() async throws {
        let folders = [folder(), folder()]
        defer { folders.forEach { try? FileManager.default.removeItem(at: $0) } }
        let headless = FleetNodeController(stateDirectory: folders[1], preferredPort: 49462, nodeKind: .headless)
        try headless.start(enableBonjour: false)
        defer { headless.stop() }
        let vm = OpsDeckViewModel(stateDirectory: folders[0], preferredPort: 49461)
        defer { vm.stopTimers() }
        try await waitUntil { headless.isListening }
        let code = headless.pairingCode

        // Wrong code: refused, nothing linked, the sheet stays open.
        vm.showAddMacSheet = true
        vm.pairHostInput = "127.0.0.1"
        vm.pairPortInput = "49462"
        vm.pairCodeInput = code == "000000" ? "000001" : "000000"
        await vm.submitPairMac()
        #expect(vm.pairErrorMessage != nil)
        #expect(vm.nodes.count == 1)
        #expect(headless.nodes.count == 1)

        // Malformed code: refused before connecting.
        vm.pairCodeInput = "12ab"
        await vm.submitPairMac()
        #expect(vm.pairErrorMessage != nil)
        #expect(vm.nodes.count == 1)

        // Right code but a fingerprint prefix that is not the headless node's: refused.
        vm.pairCodeInput = code
        vm.pairFingerprintInput = headless.localIdentity.tlsFingerprint.hasPrefix("0000") ? "ffff" : "0000"
        await vm.submitPairMac()
        #expect(vm.pairErrorMessage != nil)
        #expect(vm.nodes.count == 1)

        // Right code and the right fingerprint prefix: linked on both sides.
        vm.pairFingerprintInput = String(headless.localIdentity.tlsFingerprint.prefix(8))
        await vm.submitPairMac()
        #expect(vm.pairErrorMessage == nil)
        #expect(vm.showAddMacSheet == false)
        #expect(vm.pairCodeInput == "")
        try await waitUntil { vm.nodes.count == 2 && headless.nodes.count == 2 }
        #expect(vm.nodes.count == 2)
        #expect(headless.nodes.count == 2)
        #expect(vm.nodes.contains { $0.id == headless.localNodeID })
    }
}
