import CryptoKit
import Foundation

/// The key of the network probe's `--tls` (#18): fixed and public, so `net-listen` on the iMac and
/// `net-run` on the MacBook agree without handing a key around. It measures what TLS costs, and
/// protects nothing: the probe sends only filler bytes. Never the pairing key, which is per pair
/// and lives in the Keychain.
public enum MeasurementKey {
    public static let identity = "2displays-medicao"
    public static let label = "2Displays: chave pública da sonda de rede, só para medir o TLS"

    public static var preSharedKey: PreSharedKey {
        PreSharedKey(identity: identity, key: Data(SHA256.hash(data: Data(label.utf8))))
    }

    public static var security: TransportSecurity {
        .preSharedKey(preSharedKey)
    }

    /// "TLS 1.2 · 0xCCAC" for a connection's negotiated version and suite.
    public static func describe(version: UInt16, cipherSuite: UInt16) -> String {
        let name: String
        switch version {
        case 0x0303: name = "TLS 1.2"
        case 0x0304: name = "TLS 1.3"
        default: name = String(format: "TLS 0x%04X", version)
        }
        return name + String(format: " · 0x%04X", cipherSuite)
    }
}
