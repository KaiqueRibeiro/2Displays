import Foundation
import Testing
import TwoDisplaysKit
import TestSupport

/// The network probe's `--tls` key is fixed and public (#18): it must never protect a real session.
@Suite("The measurement key stays in the probe")
struct MeasurementKeySecurityTests {
    @Test("The apps and their services never mention the measurement key")
    func notInTheApps() {
        let files = RepositoryFiles.all().filter { path in
            path.hasSuffix(".swift") && [
                "Sources/TwoDisplaysSender/", "Sources/TwoDisplaysReceiver/",
                "Sources/TwoDisplaysSenderCore/", "Sources/TwoDisplaysReceiverCore/",
                "Sources/TwoDisplaysKit/Pairing/", "Sources/TwoDisplaysKit/Session/",
            ].contains { path.hasPrefix($0) }
        }
        #expect(!files.isEmpty)
        let offenders = files.filter { RepositoryFiles.text($0)?.contains("MeasurementKey") == true }
        #expect(offenders.isEmpty, "a chave de medição aparece em: \(offenders)")
    }

    @Test("A 256-bit key under an identity no Mac uses (device identifiers are UUIDs)")
    func shape() {
        #expect(MeasurementKey.preSharedKey.key.count == 32)
        #expect(UUID(uuidString: MeasurementKey.identity) == nil)
    }

    @Test("Its description never shows the key")
    func neverPrinted() {
        let key = MeasurementKey.preSharedKey
        let hex = key.key.map { String(format: "%02x", $0) }.joined()
        #expect(!String(describing: key).contains(hex))
        #expect(!String(describing: MeasurementKey.security).contains(hex))
    }
}
