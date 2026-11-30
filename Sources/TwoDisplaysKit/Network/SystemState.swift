import Foundation

/// Read-only state that disturbs the Wi-Fi: the `awdl0` interface (AirDrop, Universal Control)
/// and the Universal Control process. Nothing here changes the system.
public struct SystemState: Codable, Equatable, Sendable {
    public struct InterfaceState: Codable, Equatable, Sendable {
        /// The UP flag.
        public var up: Bool
        /// The "status:" line of ifconfig ("active" or "inactive"), when there is one.
        public var status: String?

        public init(up: Bool, status: String?) {
            self.up = up
            self.status = status
        }

        public var isActive: Bool { up && status == "active" }
    }

    /// nil when the interface does not exist.
    public var awdl0: InterfaceState?
    /// nil when it could not be checked.
    public var universalControlRunning: Bool?

    public init(awdl0: InterfaceState?, universalControlRunning: Bool?) {
        self.awdl0 = awdl0
        self.universalControlRunning = universalControlRunning
    }

    /// Reads the current state with `ifconfig awdl0` and `pgrep -x UniversalControl`.
    public static func read() -> SystemState {
        let ifconfig = run("/sbin/ifconfig", ["awdl0"])
        let pgrep = run("/usr/bin/pgrep", ["-x", "UniversalControl"])
        return SystemState(
            awdl0: ifconfig.flatMap { $0.status == 0 ? parseIfconfig($0.output) : nil },
            // pgrep: 0 = found, 1 = not found, anything else = could not check.
            universalControlRunning: pgrep.flatMap { $0.status <= 1 ? $0.status == 0 : nil }
        )
    }

    /// Parses the output of `ifconfig <interface>`.
    public static func parseIfconfig(_ output: String) -> InterfaceState? {
        guard let flagsLine = output.split(separator: "\n").first(where: { $0.contains("flags=") }) else { return nil }
        var up = false
        if let open = flagsLine.firstIndex(of: "<"), let close = flagsLine.firstIndex(of: ">"), open < close {
            up = flagsLine[flagsLine.index(after: open)..<close].split(separator: ",").contains("UP")
        }
        let status = output.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("status:") }
            .map { $0.dropFirst("status:".count).trimmingCharacters(in: .whitespaces) }
        return InterfaceState(up: up, status: status)
    }

    private static func run(_ path: String, _ arguments: [String]) -> (status: Int32, output: String)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        try? pipe.fileHandleForWriting.close()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
