import Foundation
import os

/// Unified logging: one subsystem per app (the bundle identifier), one category per area.
///
/// Read on the iMac with:
/// `log show --last 10m --predicate 'subsystem BEGINSWITH "local.telaextra"' --info --debug`
///
/// Never interpolate a pairing key or any other secret, even with `privacy: .private`.
public enum Log {
    public static let subsystemPrefix = "local.telaextra"

    public static let subsystem: String = {
        if let identifier = Bundle.main.bundleIdentifier, identifier.hasPrefix(subsystemPrefix) {
            return identifier
        }
        return subsystemPrefix + ".cli"
    }()

    public static func logger(_ category: String) -> Logger {
        Logger(subsystem: subsystem, category: category)
    }
}
