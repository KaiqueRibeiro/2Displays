import Foundation
import Network
import Testing
import TwoDisplaysKit

/// Inside the tests the transport never reaches the home network: no Bonjour, loopback only.
@Suite("Transport stays on loopback inside the tests")
struct TransportGuardTests {
    @Test("Announcing on Bonjour is refused")
    func noAdvertising() {
        #expect(throws: TestEnvironmentError.self) {
            try MessageListener(options: .init(port: 0, advertise: true))
        }
    }

    @Test("The listener accepts only loopback, even when not asked to")
    func listenerLoopbackOnly() throws {
        let listener = try MessageListener(options: .init(port: 0, advertise: false, loopbackOnly: false))
        #expect(listener.options.loopbackOnly)
        #expect(listener.acceptsOnlyLoopback)
        listener.cancel()
    }

    @Test("Connecting to a host outside loopback is refused", arguments: ["192.0.2.10", "imac-ficticio.local", "2001:db8::1", "exemplo.invalid"])
    func noRemoteHosts(host: String) {
        #expect(throws: TestEnvironmentError.self) {
            try MessageConnection.connect(host: host, port: TransportPolicy.defaultProbePort)
        }
    }

    @Test("Loopback hosts are allowed")
    func loopbackAllowed() throws {
        for host in ["127.0.0.1", "::1", "localhost", "LOCALHOST"] {
            try TransportPolicy.checkHost(host)
        }
    }

    @Test("Connecting to a Bonjour endpoint is refused")
    func noBonjourEndpoint() {
        let endpoint = NWEndpoint.service(name: "2Displays sonda", type: TransportPolicy.serviceType, domain: "local.", interface: nil)
        #expect(throws: TestEnvironmentError.self) {
            try MessageConnection.connect(to: endpoint)
        }
    }

    @Test("Browsing Bonjour is refused")
    func noBrowsing() async {
        await #expect(throws: TestEnvironmentError.self) {
            try await ServiceBrowser.find(timeout: 1)
        }
    }

    @Test("Peer-to-peer (AWDL) stays off in the TCP parameters")
    func noPeerToPeer() {
        #expect(!TransportPolicy.parameters(loopbackOnly: false).includePeerToPeer)
        #expect(TransportPolicy.parameters(loopbackOnly: true).requiredInterfaceType == .loopback)
    }
}
