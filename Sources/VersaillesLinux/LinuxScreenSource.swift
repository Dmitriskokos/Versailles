import CLinux
import Foundation
import VersaillesCore
import VersaillesPlatform

/// Pictures of the screen, taken by the shell. Password fields and password managers are painted over before anything else
/// is done with them, so that they never reach a provider.
public final class LinuxScreenSource: ScreenSource, @unchecked Sendable {
    /// The pixels of a picture, four bytes each: red, green, blue and one that counts for nothing.
    struct Pixels: Equatable {
        var bytes: [UInt8]
        var width: Int
        var height: Int
    }

    private let shell: GnomeShell
    private let reader: LinuxAccessibilityReader
    private let lock = NSLock()
    private var activity: CaptureActivity = .idle
    private var nextFrameID: UInt64 = 1

    init(reader: LinuxAccessibilityReader, shell: GnomeShell) { (self.reader, self.shell) = (reader, shell) }
    public convenience init(reader: LinuxAccessibilityReader) { self.init(reader: reader, shell: GnomeShell()) }
    public convenience init() { self.init(reader: LinuxAccessibilityReader(includeConsoleHostsAsOwn: false)) }

    public var outOfReach: ScreenOutOfReach? { shell.outOfReach() }

    public func displays() async throws -> [DisplayInfo] {
        try await shell.state().screens.enumerated().map { index, screen in
            DisplayInfo(id: DisplayID(rawValue: UInt32(index + 1)), frame: screen.rect, scale: screen.scale, isMain: screen.primary)
        }
    }

    public func setActivity(_ level: CaptureActivity) async { lock.withLock { activity = level } }

    public func capture(_ config: CaptureConfiguration) async throws -> ScreenFrame { try await take(config).frame }

    public func frames(_ config: CaptureConfiguration) -> AsyncThrowingStream<ScreenFrame, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var previous: Pixels?
                do {
                    while !Task.isCancelled {
                        var (frame, pixels) = try await take(config)
                        let ratio = previous.map { Self.changeRatio($0, pixels) }
                        previous = pixels
                        frame.changeRatio = ratio
                        if ratio.map({ $0 >= config.changeThreshold }) ?? true { continuation.yield(frame) }
                        let fps = lock.withLock { activity } == .active ? config.activeFPS : config.idleFPS
                        try await Task.sleep(for: .seconds(fps > 0 ? min(1 / fps, 5) : 0.25))
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// - Parameter isAgain: the one before was thrown away, for what came and went while it was taken.
    private func take(_ config: CaptureConfiguration, isAgain: Bool = false) async throws -> (frame: ScreenFrame, pixels: Pixels) {
        var times = StageTimes()
        let watch = await reader.watch()
        times.end("watch")
        let state = try await shell.state()
        times.end("state")
        // One reading ends before the picture and the other starts after it: a field that moved in between is in different places in them.
        let before = await reader.hidden(in: state)
        times.end("read")
        let asked = config.display.map { Int($0.rawValue) - 1 }
        guard let index = asked.flatMap({ state.screens.indices.contains($0) ? $0 : nil })
            ?? state.screens.firstIndex(where: \.primary) ?? state.screens.indices.first else {
            throw VersaillesError.system(operation: "capture.displays", code: 0)
        }
        let area = state.screens[index].rect, drawnAt = Self.scale(of: area, on: state.screens[index].scale, maxDimension: config.maxDimension)
        let reduced = try await shell.picture(of: area, scale: drawnAt, cursor: config.showsCursor)
        let whole = reduced == nil ? try await shell.picture(cursor: config.showsCursor) : Data()
        times.end("picture")
        // Nothing to wait for in a page that did not change for a while.
        let unsure = before.late.isEmpty ? [] : await reader.settle(before.late, drawn: await shell.drawn(), isEnlarged: state.isEnlarged)
        times.end("wait")
        // An older extension gives all the screens together, in the pixels of the finest one.
        let screens = state.screens.map(\.rect), left = screens.map(\.minX).min()!, top = screens.map(\.minY).min()!
        let place = reduced != nil ? area : Rect(x: left, y: top, width: screens.map(\.maxX).max()! - left, height: screens.map(\.maxY).max()! - top)
        // What moved while the picture was taken, with its window or inside it, is covered where it was and where it is.
        let now = try await shell.state()
        times.end("state again")
        let after = await reader.hidden(in: now)
        var secrets = unsure + LinuxAccessibilityReader.Hidden.paint(before: before, after: after)
        times.end("read again")
        // An older extension does not say what was drawn. When this one does not, it may have been anything.
        if !before.late.isEmpty, reduced != nil {
            var drawn = await shell.drawn()
            let read = drawn?.now ?? 0
            for _ in 0..<3 where drawn?.isComing(until: read) == true {
                try await Task.sleep(for: .milliseconds(20))
                drawn = await shell.drawn()
            }
            if let drawn {
                secrets += await reader.untold(drawn, in: before.late, read: read, isEnlarged: state.isEnlarged)
            } else {
                secrets += before.late.flatMap(\.shown)
            }
        }
        times.end("drawn")
        if let watch, case let changing = await reader.processesWithPasswords(in: watch), !changing.isEmpty {
            if !isAgain { return try await take(config, isAgain: true) }
            secrets += (state.windows + now.windows).filter { changing.contains($0.pid) }.map(\.frame)
        }
        // With nobody to tell what came and went, it may have been a password in any of them.
        if watch == nil { secrets += (Array(before.windows.values) + Array(after.windows.values)).flatMap(\.shown) }
        times.end("came and went")
        // Painted before the second reading, and written down during it.
        let png = await reduced?.value ?? whole
        times.end("rest of the picture")
        guard var picture = Self.decode(png) else { throw VersaillesError.system(operation: "capture.decode", code: 0) }
        times.end("decode")
        let margin = reduced != nil && drawnAt < state.screens[index].scale ? Self.blur : 0
        let untold = LinuxAccessibilityReader.Hidden.untold(before: before, after: after)
        Self.cover(Self.drawn(in: untold.map { Self.inPixels($0, of: picture, showing: place, margin: margin) }, of: picture)
            + secrets.map { Self.inPixels($0, of: picture, showing: place, margin: margin) }, in: &picture)
        let pixels = Self.scaled(Self.cropped(picture, to: Self.inPixels(area, of: picture, showing: place)), maxDimension: config.maxDimension)
        times.end("paint and scale")
        guard let (data, type) = Self.encode(pixels, config.format) else { throw VersaillesError.system(operation: "capture.encode", code: 0) }
        times.end("encode")
        WindowsTrace.log("picture \(times.line)")
        let id = lock.withLock { () -> UInt64 in defer { nextFrameID += 1 }; return nextFrameID }
        return (ScreenFrame(
            id: id, display: DisplayID(rawValue: UInt32(index + 1)), capturedAt: Date(), frameInPoints: area,
            scale: Double(pixels.width) / max(1, area.size.width),
            image: ImagePayload(data: data, mimeType: type, pixelWidth: pixels.width, pixelHeight: pixels.height), changeRatio: nil), pixels)
    }

    /// How long each part of a picture took, for the diagnostic log: times only.
    struct StageTimes {
        private let began = ContinuousClock.now
        private var last = ContinuousClock.now
        private var parts: [String] = []

        mutating func end(_ stage: String) {
            let now = ContinuousClock.now
            parts.append("\(stage)=\(Self.milliseconds(last.duration(to: now)))")
            last = now
        }

        var line: String { "ms=\(Self.milliseconds(began.duration(to: last))) " + parts.joined(separator: ", ") }
        private static func milliseconds(_ time: Duration) -> Int { Int((time / .milliseconds(1)).rounded()) }
    }

    // MARK: Pictures

    /// How large the shell draws a screen for a picture of `maxDimension`: at that size, for most of the time goes in writing it down. The
    /// shell looks at few pixels for each one it draws, so a screen much larger is drawn some times that size, and `scaled` counts them all.
    static func scale(of area: Rect, on scale: Double, maxDimension: Int) -> Double {
        let largest = max(area.size.width, area.size.height)
        guard maxDimension > 0, largest * scale > Double(maxDimension) else { return scale }
        let wanted = Double(maxDimension) / largest
        return min(scale, wanted * (scale * 0.45 / wanted).rounded(.up))
    }

    /// Drawn smaller, what is at the edge of a field is also in the pixels beside it, this many.
    private static let blur = 2.0

    /// Where something of the screen is in a picture that shows `place`.
    static func inPixels(_ rect: Rect, of picture: Pixels, showing place: Rect, margin: Double = 0) -> Rect {
        let scale = Double(picture.width) / max(1, place.size.width)
        return Rect(x: (rect.minX - place.minX) * scale - margin, y: (rect.minY - place.minY) * scale - margin,
                    width: rect.size.width * scale + 2 * margin, height: rect.size.height * scale + 2 * margin)
    }

    static func decode(_ png: Data) -> Pixels? {
        var image = png_image()
        image.version = png_uint_32(PNG_IMAGE_VERSION)
        return png.withUnsafeBytes { file -> Pixels? in
            guard let base = file.baseAddress, png_image_begin_read_from_memory(&image, base, file.count) != 0 else { return nil }
            image.format = png_uint_32(PNG_FORMAT_FLAG_COLOR | PNG_FORMAT_FLAG_ALPHA)
            var pixels = Pixels(bytes: [UInt8](repeating: 0, count: Int(image.width) * Int(image.height) * 4), width: Int(image.width), height: Int(image.height))
            guard png_image_finish_read(&image, nil, &pixels.bytes, 0, nil) != 0 else { return nil }
            return pixels
        }
    }

    static func encode(_ pixels: Pixels, _ format: CaptureFormat) -> (Data, String)? {
        guard pixels.width > 0, pixels.height > 0 else { return nil }
        switch format {
        case let .jpeg(quality):
            guard let encoder = tjInitCompress() else { return nil }
            defer { tjDestroy(encoder) }
            var file: UnsafeMutablePointer<UInt8>?, size: UInt = 0
            let percent = Int32(min(max(quality <= 1 ? quality * 100 : quality, 1), 100))
            guard tjCompress2(encoder, pixels.bytes, Int32(pixels.width), 0, Int32(pixels.height), Int32(TJPF_RGBX.rawValue), &file, &size,
                              Int32(TJSAMP_420.rawValue), percent, TJFLAG_FASTDCT) == 0, let file else { return nil }
            defer { tjFree(file) }
            return (Data(bytes: file, count: Int(size)), "image/jpeg")
        case .png:
            var image = png_image()
            image.version = png_uint_32(PNG_IMAGE_VERSION)
            (image.width, image.height) = (png_uint_32(pixels.width), png_uint_32(pixels.height))
            image.format = png_uint_32(PNG_FORMAT_FLAG_COLOR | PNG_FORMAT_FLAG_ALPHA)
            var size = png_alloc_size_t(0)
            guard png_image_write_to_memory(&image, nil, &size, 0, pixels.bytes, 0, nil) != 0 else { return nil }
            var data = Data(count: Int(size))
            let written = data.withUnsafeMutableBytes { png_image_write_to_memory(&image, $0.baseAddress, &size, 0, pixels.bytes, 0, nil) }
            return written != 0 ? (data.prefix(Int(size)), "image/png") : nil
        }
    }

    /// The squares of `rects` where something is seen: not all of one colour, or of colours that go slowly from one to the other.
    static func drawn(in rects: [Rect], of pixels: Pixels) -> [Rect] {
        let side = 16
        var found: [Rect] = []
        for rect in rects {
            guard let part = rect.intersection(Rect(x: 0, y: 0, width: Double(pixels.width), height: Double(pixels.height))) else { continue }
            let left = Int(part.minX.rounded(.down)), right = Int(part.maxX.rounded(.up)), top = Int(part.minY.rounded(.down)), bottom = Int(part.maxY.rounded(.up))
            for y in stride(from: top, to: bottom, by: side) {
                for x in stride(from: left, to: right, by: side) {
                    let width = min(side, right - x), height = min(side, bottom - y)
                    var least = [UInt8](repeating: .max, count: 3), most = [UInt8](repeating: 0, count: 3)
                    for row in y..<(y + height) {
                        for column in x..<(x + width) {
                            for colour in 0..<3 {
                                let value = pixels.bytes[(row * pixels.width + column) * 4 + colour]
                                (least[colour], most[colour]) = (min(least[colour], value), max(most[colour], value))
                            }
                        }
                    }
                    if zip(least, most).contains(where: { $1 - $0 > 8 }) { found.append(Rect(x: Double(x), y: Double(y), width: Double(width), height: Double(height))) }
                }
            }
        }
        return found
    }

    /// Paints over each place, whole pixels outwards.
    static func cover(_ rects: [Rect], in pixels: inout Pixels) {
        /// What is no number at all may be anywhere: it is then as far as the picture goes.
        func pixel(_ place: Double, upTo end: Int, else unknown: Int) -> Int { place.isNaN ? unknown : Int(min(max(place, 0), Double(end))) }
        for rect in rects {
            let left = pixel(rect.minX.rounded(.down), upTo: pixels.width, else: 0), right = pixel(rect.maxX.rounded(.up), upTo: pixels.width, else: pixels.width)
            let top = pixel(rect.minY.rounded(.down), upTo: pixels.height, else: 0), bottom = pixel(rect.maxY.rounded(.up), upTo: pixels.height, else: pixels.height)
            guard left < right, top < bottom else { continue }
            for y in top..<bottom {
                for x in left..<right {
                    let at = (y * pixels.width + x) * 4
                    (pixels.bytes[at], pixels.bytes[at + 1], pixels.bytes[at + 2], pixels.bytes[at + 3]) = (0x18, 0x18, 0x1C, 0xFF)
                }
            }
        }
    }

    static func cropped(_ pixels: Pixels, to area: Rect) -> Pixels {
        let left = min(max(0, Int(area.minX.rounded())), pixels.width), top = min(max(0, Int(area.minY.rounded())), pixels.height)
        let width = min(Int(area.size.width.rounded()), pixels.width - left), height = min(Int(area.size.height.rounded()), pixels.height - top)
        guard width != pixels.width || height != pixels.height else { return pixels }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(width * height * 4)
        for y in top..<(top + height) { bytes += pixels.bytes[((y * pixels.width + left) * 4)..<((y * pixels.width + left + width) * 4)] }
        return Pixels(bytes: bytes, width: width, height: height)
    }

    /// Smaller by the average of what falls in each pixel: letters stay readable for the model.
    static func scaled(_ pixels: Pixels, maxDimension: Int) -> Pixels {
        guard maxDimension > 0, max(pixels.width, pixels.height) > maxDimension else { return pixels }
        let scale = Double(maxDimension) / Double(max(pixels.width, pixels.height))
        let width = max(1, Int(Double(pixels.width) * scale)), height = max(1, Int(Double(pixels.height) * scale))
        var output = Pixels(bytes: [UInt8](repeating: 0xFF, count: width * height * 4), width: width, height: height)
        let columns = (0...width).map { min(pixels.width, Int(Double($0) / scale)) }
        pixels.bytes.withUnsafeBufferPointer { source in
            output.bytes.withUnsafeMutableBufferPointer { target in
                for y in 0..<height {
                    let top = min(pixels.height - 1, Int(Double(y) / scale)), bottom = max(top + 1, min(pixels.height, Int(Double(y + 1) / scale)))
                    for x in 0..<width {
                        let left = min(pixels.width - 1, columns[x]), right = max(left + 1, columns[x + 1])
                        var (red, green, blue) = (0, 0, 0)
                        for row in top..<bottom {
                            for column in left..<right {
                                let at = (row * pixels.width + column) * 4
                                red += Int(source[at]); green += Int(source[at + 1]); blue += Int(source[at + 2])
                            }
                        }
                        let count = (bottom - top) * (right - left), at = (y * width + x) * 4
                        (target[at], target[at + 1], target[at + 2]) = (UInt8(red / count), UInt8(green / count), UInt8(blue / count))
                    }
                }
            }
        }
        return output
    }

    static func changeRatio(_ previous: Pixels, _ current: Pixels) -> Double {
        guard previous.bytes.count == current.bytes.count, !current.bytes.isEmpty else { return 1 }
        let sampled = stride(from: 0, to: current.bytes.count, by: 251)
        let changed = sampled.reduce(0) { $0 + (previous.bytes[$1] == current.bytes[$1] ? 0 : 1) }
        return Double(changed) / Double((current.bytes.count + 250) / 251)
    }
}
