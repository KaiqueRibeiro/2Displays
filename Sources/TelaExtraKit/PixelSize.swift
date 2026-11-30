import Foundation

/// A size in pixels (or in points, where the name says so).
public struct PixelSize: Codable, Equatable, Hashable, Sendable, CustomStringConvertible {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public var description: String { "\(width)×\(height)" }

    /// The size of the iMac Retina 4K 21.5" panel, and of the virtual display.
    public static let iMacRetina4K = PixelSize(width: 4096, height: 2304)
}
