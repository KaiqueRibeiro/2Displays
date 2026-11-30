import Testing
import TwoDisplaysKit

/// Fictitious `ifconfig awdl0` outputs, in the format of macOS.
@Suite("System state (awdl0, Universal Control)")
struct SystemStateTests {
    static let active = """
    awdl0: flags=8843<UP,BROADCAST,RUNNING,SIMPLEX,MULTICAST> mtu 1500
    \toptions=6460<TSO4,TSO6,CHANNEL_IO,PARTIAL_CSUM,ZEROINVERT_CSUM>
    \tether 02:00:00:00:00:01
    \tinet6 fe80::1%awdl0 prefixlen 64 scopeid 0xd
    \tnd6 options=201<PERFORMNUD,DAD>
    \tmedia: autoselect
    \tstatus: active
    """

    static let inactive = """
    awdl0: flags=8843<UP,BROADCAST,RUNNING,SIMPLEX,MULTICAST> mtu 1500
    \tether 02:00:00:00:00:02
    \tmedia: autoselect
    \tstatus: inactive
    """

    static let down = """
    awdl0: flags=8802<BROADCAST,SIMPLEX,MULTICAST> mtu 1500
    \tether 02:00:00:00:00:03
    """

    @Test("UP and status: active")
    func active() throws {
        let state = try #require(SystemState.parseIfconfig(Self.active))
        #expect(state.up)
        #expect(state.status == "active")
        #expect(state.isActive)
    }

    @Test("UP but status: inactive")
    func inactive() throws {
        let state = try #require(SystemState.parseIfconfig(Self.inactive))
        #expect(state.up)
        #expect(state.status == "inactive")
        #expect(!state.isActive)
    }

    @Test("Down, without a status line")
    func down() throws {
        let state = try #require(SystemState.parseIfconfig(Self.down))
        #expect(!state.up)
        #expect(state.status == nil)
        #expect(!state.isActive)
    }

    @Test("An error message is not an interface")
    func missing() {
        #expect(SystemState.parseIfconfig("ifconfig: interface awdl0 does not exist") == nil)
        #expect(SystemState.parseIfconfig("") == nil)
    }
}
