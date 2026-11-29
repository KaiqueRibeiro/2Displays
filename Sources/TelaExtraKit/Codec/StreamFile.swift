import Foundation

/// A stream on disk: the same `videoFrame` messages that go on the wire, one after the other.
/// The decoder reads files and live streams the same way.
///
/// The files go to `~/Library/Caches/TelaExtra/probe/`, never into the project.
public enum StreamFile {
    public static let fileExtension = "tlxv"

    public final class Writer {
        private let handle: FileHandle
        public let url: URL

        public init(url: URL) throws {
            self.url = url
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            handle = try FileHandle(forWritingTo: url)
        }

        public func append(_ frame: VideoFrame) throws {
            try handle.write(contentsOf: try Message.videoFrame(frame).encoded())
        }

        public func close() throws {
            try handle.close()
        }
    }

    /// Every frame of a file. A file that does not hold only video frames is refused.
    public static func read(_ url: URL) throws -> [VideoFrame] {
        let data = try Data(contentsOf: url)
        var decoder = FrameDecoder()
        decoder.append(data)
        var frames: [VideoFrame] = []
        while let frame = try decoder.next() {
            guard case .videoFrame(let video) = try Message(frame: frame) else {
                throw CodecError.malformedFrame("\(url.lastPathComponent) tem uma mensagem \(frame.type), não de vídeo")
            }
            frames.append(video)
        }
        try decoder.finish()
        return frames
    }
}
