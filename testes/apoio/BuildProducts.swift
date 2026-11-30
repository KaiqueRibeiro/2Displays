import Foundation
import MachO

/// Finds the build products next to the running test bundle (scripts/verificar builds them first,
/// in the same scratch path).
public enum BuildProducts {
    /// Overrides the search, for running the tests by hand with another build folder.
    public static let variable = "TWODISPLAYS_PRODUCTS_DIR"

    public static func directory() -> URL? {
        if let path = ProcessInfo.processInfo.environment[variable] {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        for index in 0..<_dyld_image_count() {
            guard let name = _dyld_get_image_name(index) else { continue }
            let path = String(cString: name)
            if let range = path.range(of: ".xctest/") {
                let bundle = URL(fileURLWithPath: String(path[..<range.lowerBound]) + ".xctest")
                return bundle.deletingLastPathComponent()
            }
        }
        return nil
    }

    public static func executable(_ name: String) -> URL? {
        guard let url = directory()?.appendingPathComponent(name),
              FileManager.default.isExecutableFile(atPath: url.path)
        else { return nil }
        return url
    }
}
