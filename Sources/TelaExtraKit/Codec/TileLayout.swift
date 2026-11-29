import Foundation

/// A rectangle of the full frame, in pixels.
public struct TileRect: Codable, Equatable, Sendable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// Plan B for the codec level: the frame split into vertical strips, each its own stream.
/// Two strips of 2048×2304 stay inside HEVC level 5.1 and keep the 1:1.
public enum TileLayout {
    /// `count` strips side by side, as equal as possible; widths stay even (4:2:0 needs it).
    public static func strips(width: Int, height: Int, count: Int) -> [TileRect] {
        precondition(count >= 1 && width >= 2 * count, "faixas demais para a largura")
        var rects: [TileRect] = []
        var x = 0
        for index in 0..<count {
            let remaining = width - x
            let left = count - index
            var stripWidth = remaining / left
            if index < count - 1 { stripWidth -= stripWidth % 2 }
            rects.append(TileRect(x: x, y: 0, width: index == count - 1 ? remaining : stripWidth, height: height))
            x += rects[index].width
        }
        return rects
    }

    /// Whether the rectangles cover `width × height` exactly once: no overlap and no hole.
    public static func coversExactly(_ rects: [TileRect], width: Int, height: Int) -> Bool {
        var covered = Array(repeating: 0, count: width * height)
        for rect in rects {
            guard rect.x >= 0, rect.y >= 0, rect.width > 0, rect.height > 0,
                  rect.x + rect.width <= width, rect.y + rect.height <= height else { return false }
            for row in rect.y..<(rect.y + rect.height) {
                for column in rect.x..<(rect.x + rect.width) { covered[row * width + column] += 1 }
            }
        }
        return covered.allSatisfy { $0 == 1 }
    }
}
