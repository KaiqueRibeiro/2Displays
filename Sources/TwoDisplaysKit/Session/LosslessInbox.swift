import Foundation

/// What the screen must do in a lossless session (#19), in the order it came: apply pieces, or
/// answer a check once the pieces before it were applied.
public enum LosslessItem: @unchecked Sendable {
    case tiles(DecodedTiles)
    case verify(VerifyRequest, reply: @Sendable (VerifyResult) -> Void)
}

/// The receiver's lossless items between the session and the screen. Unlike the video's newest
/// frame (`LatestFrame`), nothing is skipped: each piece builds on the ones before. The screen
/// empties it at every vsync; if it stops doing so, the inbox stops growing at `limit` and says
/// so, and the session asks the sender for the whole picture again.
public final class LosslessInbox: @unchecked Sendable {
    /// About seven 4K screens of pieces.
    public static let defaultLimit = 256 * 1024 * 1024

    public let limit: Int
    private let lock = NSLock()
    private var items: [LosslessItem] = []
    private var bytes = 0

    public init(limit: Int = LosslessInbox.defaultLimit) {
        self.limit = limit
    }

    /// Adds an item. Returns false when the inbox was over its limit: everything in it was
    /// dropped, and the screen must get the whole picture again.
    @discardableResult
    public func put(_ item: LosslessItem) -> Bool {
        lock.withLock {
            if case .tiles(let tiles) = item { bytes += tiles.pixels.count }
            items.append(item)
            guard bytes > limit else { return true }
            items.removeAll()
            bytes = 0
            return false
        }
    }

    /// Everything waiting, in order.
    public func takeAll() -> [LosslessItem] {
        lock.withLock {
            defer {
                items = []
                bytes = 0
            }
            return items
        }
    }

    public var isEmpty: Bool { lock.withLock { items.isEmpty } }
}
