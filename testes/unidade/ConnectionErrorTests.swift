import Network
import Testing
import TwoDisplaysKit

@Suite("How a connection ends")
struct ConnectionErrorTests {
    @Test("A reset by the peer is the peer closing, like a clean close")
    func resetIsPeerClosing() {
        #expect(ConnectionError.closing(.posix(.ECONNRESET)) == .peerClosed)
        #expect(ConnectionError.closing(.posix(.ECONNRESET)).description == "o outro lado fechou a conexão")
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
