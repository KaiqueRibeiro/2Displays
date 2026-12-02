import AppKit
import Foundation
import Testing
import TwoDisplaysKit
import TwoDisplaysReceiverCore
import TestSupport

/// A clock the test moves by hand.
final class FakeClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 100.0

    var now: Double { lock.withLock { value } }

    func advance(_ seconds: Double) {
        lock.withLock { value += seconds }
    }
}

@Suite("The overlay's windows (last second, 5 s maximum)")
struct StatsWindowTests {
    @Test("The count is the last second's: older events leave it")
    func lastSecondCount() {
        let clock = FakeClock()
        let window = StatsWindow(now: { clock.now })
        for _ in 0..<3 { window.add() }
        clock.advance(0.5)
        window.add()
        window.add()
        #expect(window.lastSecondCount == 5)
        clock.advance(0.6)
        #expect(window.lastSecondCount == 2)
        clock.advance(10)
        #expect(window.lastSecondCount == 0)
    }

    @Test("The average is the last second's, the maximum the last five seconds'")
    func averageAndMaximum() {
        let clock = FakeClock()
        let window = StatsWindow(now: { clock.now })
        #expect(window.lastSecondAverage == nil && window.spanMaximum == nil)
        window.add(4)
        clock.advance(0.2)
        window.add(10)
        clock.advance(2)
        window.add(2)
        window.add(3)
        #expect(window.lastSecondAverage == 2.5)
        #expect(window.spanMaximum == 10)
        // The 10 leaves the five seconds; the 2 and the 3 stay.
        clock.advance(3.1)
        #expect(window.lastSecondAverage == nil)
        #expect(window.spanMaximum == 3)
    }
}

@Suite("The overlay's text")
struct OverlayTextTests {
    @Test("Each line: the last second, the 5 s maximum, the sums of 5 s and the interface")
    func lines() {
        let lines = OverlayText.lines(OverlaySamples.stats)
        #expect(lines == [
            OverlayText.title,
            "Quadros/s   capturados 60 · enviados 60 · recebidos 60 · decodificados 60 · na tela 58",
            "Bitrate     11,8 Mbps · máx 18,2",
            "Codificar   14 ms · máx 16 ms",
            "Decodificar 4,2 ms · máx 9,6 ms",
            "Até chegar  p95 31 ms · máx 210 ms",
            "Até a tela  p50 62 ms · p95 70 ms · máx 240 ms",
            "Descartes   0 · em 5 s 4 · keyframes em 5 s 2",
            "Rede        Wi-Fi (en0)",
        ])
    }

    @Test("Before the first second of numbers: dashes, the iMac's own counts and no interface")
    func empty() {
        let lines = OverlayText.lines(OverlayStats())
        #expect(lines.count == 8)
        #expect(lines[1] == "Quadros/s   capturados — · enviados — · recebidos 0 · decodificados 0 · na tela 0")
        #expect(lines[2] == "Bitrate     — · máx —")
        #expect(lines[7] == "Descartes   — · em 5 s — · keyframes em 5 s —")
        #expect(!lines.contains { $0.hasPrefix("Rede") })
    }

    @Test("A summary written before 0.7.0 (no key frames) counts them as zero")
    func olderSnapshots() {
        var stats = OverlaySamples.stats
        stats.sender = stats.sender.map { var old = $0; old.snapshot.keyFrames = nil; return old }
        #expect(OverlayText.lines(stats)[7] == "Descartes   0 · em 5 s 4 · keyframes em 5 s 0")
    }
}

@Suite("The overlay's messages")
struct OverlayMessageTests {
    @Test("The interface is cut to its limit, and a full message fits its type's limit")
    func limits() throws {
        let long = SenderStats(snapshot: OverlaySamples.snapshot(), interface: String(repeating: "x", count: 100))
        #expect(long.interface?.count == SenderStats.maxInterfaceLength)
        try long.validate()
        #expect(try Message.senderStats(long).encoded().count <= Wire.headerSize + Int(MessageType.senderStats.maximumPayload))
        #expect(try Message.overlay(OverlayCommand(show: true)).encoded().count <= Wire.headerSize + Int(MessageType.overlay.maximumPayload))
    }

    @Test("A delay a little below zero (lossless through the cable, #19) is a valid second and goes through the parser")
    func negativeDelay() throws {
        // Fictitious, the size of the two sessions that dropped: −8.3 and −10.3 ms.
        let stats = SenderStats(snapshot: OverlaySamples.snapshot(encode: -10.3, arrival: -2), interface: "cabo (en7)")
        try stats.validate()
        let message = try Message(frame: Frame(type: .senderStats, payload: JSONEncoder().encode(stats)))
        guard case .senderStats(let parsed) = message else {
            Issue.record("não voltou como senderStats")
            return
        }
        #expect(parsed.snapshot.captureToEncodedP50 == -10.3)
    }

    @Test("The sender shares a second without the screen's changes, and not one the iMac would refuse")
    func shareable() throws {
        var snapshot = OverlaySamples.snapshot(encode: -8.3)
        snapshot.damage = DamageInterval()
        let shared = try #require(SenderStats.shareable(snapshot, interface: "cabo (en7)"))
        #expect(shared.snapshot.damage == nil)
        #expect(shared.snapshot.captureToEncodedP50 == -8.3)

        for change in [
            { (s: inout SessionSnapshot) in s.megabits = -1 },
            { (s: inout SessionSnapshot) in s.captureToDisplayedP95 = 2e9 },
            { (s: inout SessionSnapshot) in s.captureToEncodedP50 = -2e9 },
            { (s: inout SessionSnapshot) in s.captureToArrivalP95 = .nan },
            { (s: inout SessionSnapshot) in s.framesDropped = -1 },
        ] {
            var bad = OverlaySamples.snapshot()
            change(&bad)
            #expect(SenderStats.shareable(bad, interface: nil) == nil)
        }
    }

    @Test("A second without key frames written by 0.6.0 still reads, and a new one keeps them")
    func keyFramesCompatibility() throws {
        let old = OverlaySamples.snapshot(keyFrames: nil)
        let oldJSON = try JSONEncoder().encode(old)
        #expect(!String(decoding: oldJSON, as: UTF8.self).contains("keyFrames"))
        #expect(try JSONDecoder().decode(SessionSnapshot.self, from: oldJSON) == old)
        let new = OverlaySamples.snapshot(keyFrames: 2)
        #expect(try JSONDecoder().decode(SessionSnapshot.self, from: JSONEncoder().encode(new)).keyFrames == 2)
    }
}

@Suite("The overlay on screen (off screen)")
@MainActor
struct StatsOverlayViewTests {
    @Test("The view shows the lines of the text, one per line")
    func text() {
        let view = StatsOverlayView()
        view.show(OverlaySamples.stats)
        #expect(view.text == OverlayText.lines(OverlaySamples.stats).joined(separator: "\n"))
    }

    @Test("Below the MacBook's menu bar in any screen mode of the iMac, even a notched one's (37 points)")
    func belowTheMenuBar() {
        // The virtual display's 4096 × 2304 pixels are 1152 points high.
        let modes: [CGFloat] = [1152, 1296, 1440, 2304]  // "looks like" 2048, 2304, 2560 and 4096 wide
        for height in modes {
            let scale = height / 1152
            let top = StatsOverlayView.topInset(videoHeight: 2304, containerHeight: height)
            #expect(top >= 37 * scale + StatsOverlayView.inset, "parece \(height): \(top)")
            // And not far below it: the overlay stays in the corner.
            #expect(top <= 41 * scale + StatsOverlayView.inset + 1, "parece \(height): \(top)")
        }
        #expect(StatsOverlayView.topInset(videoHeight: 2304, containerHeight: 1152) == 60)
        #expect(StatsOverlayView.topInset(videoHeight: 2304, containerHeight: 1440) == 70)
    }

    @Test("Drawn off screen: a dark, translucent box with light text, twice the points in pixels")
    func image() throws {
        let image = try #require(StatsOverlayView.image(OverlaySamples.stats, scale: 2))
        let size = StatsOverlayView.image(OverlaySamples.stats, scale: 1).map { CGSize(width: $0.width, height: $0.height) }
        #expect(abs(Double(image.width) - 2 * Double(size?.width ?? 0)) <= 2)
        // Nine lines of 13-point text: taller than 9 × 13 points, at 2 pixels per point.
        #expect(image.height > 9 * 13 * 2)

        let pixels = try #require(RGBA(image))
        // The middle of the left margin: the box, dark and translucent (premultiplied).
        let margin = pixels.at(x: 6, y: image.height / 2)
        #expect(margin.alpha > 200 && margin.alpha < 235)
        #expect(margin.red < 10 && margin.green < 10 && margin.blue < 10)
        // Somewhere in the text: white pixels.
        #expect(pixels.count { $0.red > 200 && $0.alpha > 200 } > 1000)
        // The rounded corner is left out.
        #expect(pixels.at(x: 0, y: 0).alpha < 40)
    }
}

/// An image's pixels, RGBA premultiplied, the first row at the top.
struct RGBA {
    struct Pixel {
        var red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8
    }

    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init?(_ image: CGImage) {
        let width = image.width
        let height = image.height
        self.width = width
        self.height = height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.bytes = bytes
    }

    func at(x: Int, y: Int) -> Pixel {
        let i = (y * width + x) * 4
        return Pixel(red: bytes[i], green: bytes[i + 1], blue: bytes[i + 2], alpha: bytes[i + 3])
    }

    func count(where match: (Pixel) -> Bool) -> Int {
        var total = 0
        for y in 0..<height {
            for x in 0..<width where match(at(x: x, y: y)) { total += 1 }
        }
        return total
    }
}
