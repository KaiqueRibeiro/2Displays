import Foundation
import Network
import Testing
import TwoDisplaysKit

@Suite("Always through the cable when it is plugged (#25)")
struct NetworkRouteTests {
    @Test("Through the cable, Wi-Fi and cellular are not allowed; any route allows them")
    func parameters() {
        let cable = TransportPolicy.parameters(loopbackOnly: false, route: .cable)
        #expect(cable.prohibitedInterfaceTypes?.contains(.wifi) == true)
        #expect(cable.prohibitedInterfaceTypes?.contains(.cellular) == true)
        #expect(cable.includePeerToPeer == false)
        let any = TransportPolicy.parameters(loopbackOnly: false)
        #expect(any.prohibitedInterfaceTypes?.isEmpty ?? true)
    }

    @Test("With a cable, the cable first and then any route; without one, any route only")
    func plan() {
        #expect(RoutePlan.routes(cableInterfaces: []) == [.any])
        #expect(RoutePlan.routes(cableInterfaces: ["en7"]) == [.cable, .any])
    }

    @Test("A failure through the cable falls back to the Wi-Fi; a refusal by the iMac does not")
    func fallBack() {
        #expect(RoutePlan.fallsBack(after: SessionError.timeout("a apresentação do receptor em 4 s")))
        #expect(RoutePlan.fallsBack(after: ConnectionError.network("sem caminho")))
        #expect(!RoutePlan.fallsBack(after: SessionError.refused("outra sessão em andamento")))
    }

    @Test("Ethernet (also through a USB-C adapter) and the Thunderbolt bridge are a cable; Wi-Fi, VPNs and AWDL are not")
    func whatIsACable() {
        #expect(CablePresence.isCable(type: .wiredEthernet, name: "en7"))
        #expect(CablePresence.isCable(type: .other, name: "bridge0"))
        #expect(!CablePresence.isCable(type: .other, name: "utun3"))
        #expect(!CablePresence.isCable(type: .other, name: "awdl0"))
        #expect(!CablePresence.isCable(type: .wifi, name: "en0"))
        #expect(!CablePresence.isCable(type: .loopback, name: "lo0"))
    }

    @Test("The window and the overlay say which cable")
    func labels() {
        #expect(PathInfo(interfaceName: "en7", interfaceType: "wiredEthernet").label == "cabo (en7)")
        #expect(PathInfo(interfaceName: "bridge0", interfaceType: "other").label == "cabo Thunderbolt (bridge0)")
        #expect(PathInfo(interfaceName: "en0", interfaceType: "wifi").label == "Wi-Fi (en0)")
        #expect(PathInfo(interfaceName: "utun3", interfaceType: "other").label == "other (utun3)")
    }
}
