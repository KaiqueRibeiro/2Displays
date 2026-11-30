import Network
import Testing
import TwoDisplaysKit

@Suite("How a connection ends")
struct ConnectionErrorTests {
    @Test("A reset by the peer, or a write that finds it gone (broken pipe), is the peer closing, like a clean close", arguments: [POSIXErrorCode.ECONNRESET, .EPIPE])
    func resetIsPeerClosing(_ code: POSIXErrorCode) {
        #expect(ConnectionError.closing(.posix(code)) == .peerClosed)
        #expect(ConnectionError.closing(.posix(code)).description == "o outro lado fechou a conexão")
    }

    @Test("Other network errors stay network errors, with the system's text")
    func otherErrors() {
        for code in [POSIXErrorCode.ETIMEDOUT, .ENETDOWN, .EHOSTUNREACH, .ECONNREFUSED] {
            let error = ConnectionError.closing(.posix(code))
            #expect(error != .peerClosed, "\(code)")
            #expect(error.description.hasPrefix("erro de rede: "), "\(code): \(error)")
        }
    }
}
