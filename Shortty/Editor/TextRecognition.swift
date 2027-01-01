import AppKit
import simd
import Vision

/// On-device Vision: line boxes for Blur Text / Erase Text, the private info Blur hides, the text-or-QR reading of Capture Text
/// and Copy Text, and Text Card's colored text.
/// (Recognize Text in the editor uses Live Text instead.)
nonisolated enum TextRecognition {
    /// Boxes around each line of text inside `rect` (image px, top-left origin), padded a little. Fast mode.
    static func lineBoxes(in image: CGImage, rect: CGRect) -> [CGRect] {
        let area = rect.standardized.integral.intersection(image.bounds)
        guard area.width >= 4, area.height >= 4, let crop = image.cropping(to: area) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: crop).perform([request])
        return (request.results ?? []).map { observation in
            let box = observation.boundingBox // normalized, bottom-left origin
            return padded(CGRect(x: area.minX + box.minX * area.width, y: area.minY + (1 - box.maxY) * area.height,
                                 width: box.width * area.width, height: box.height * area.height))
        }
    }

    /// Boxes around the emails, phone numbers, card numbers and API keys in the picture (`PrivateInfo`). Accurate mode
    /// without language correction, since a key isn't a word.
    /// Read in tiles, because Vision shrinks a big picture and then finds nothing at all, which would pass for clean:
    /// up to 2000 px across it reads letters of 20 px, up to 1000 px the small ones (measured). Tiles overlap by half
    /// their width, so what one cuts is whole in the next.
    static func privateBoxes(in image: CGImage) -> [CGRect] {
        let size = image.bounds.size
        var tiles: [CGRect] = []
        for side: CGFloat in [2000, 1000] {
            for y in stride(from: 0, to: max(size.height - 100, 1), by: side - 100) {
                for x in stride(from: 0, to: max(size.width - side / 2, 1), by: side / 2) { tiles.append(CGRect(x: x, y: y, width: side, height: side)) }
            }
        }
        return merged(tiles.flatMap { tile -> [CGRect] in
            let area = tile.intersection(image.bounds)
            guard !Task.isCancelled, let crop = image.cropping(to: area) else { return [] }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            try? VNImageRequestHandler(cgImage: crop).perform([request])
            return (request.results ?? []).flatMap { observation -> [CGRect] in
                guard let line = observation.topCandidates(1).first else { return [] }
                return PrivateInfo.ranges(in: line.string).map { range in
                    let box = (try? line.boundingBox(for: range))?.boundingBox ?? observation.boundingBox
                    return padded(pixelRect(box, in: crop).offsetBy(dx: area.minX, dy: area.minY))
                }
            }
        })
    }

    /// Boxes that cover the same piece of a line as one.
    private static func merged(_ boxes: [CGRect]) -> [CGRect] {
        boxes.reduce(into: []) { kept, next in
            var box = next
            kept.removeAll { other in
                let shared = other.intersection(box)
                guard !shared.isNull, shared.height > min(other.height, box.height) / 2 else { return false }
                box = box.union(other)
                return true
            }
            kept.append(box)
        }
    }

    /// A little room around recognized text, so no edge of a letter shows.
    private static func padded(_ box: CGRect) -> CGRect {
        let pad = max(2, box.height * 0.2)
        return box.insetBy(dx: -pad, dy: -pad)
    }

    /// Capture Text and Copy Text: a QR code / barcode's contents if there is one, else the text, as `PlainText` writes it.
    /// Accurate mode.
    static func readable(in image: CGImage) -> Readable? {
        let codes = VNDetectBarcodesRequest()
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.usesLanguageCorrection = true
        text.automaticallyDetectsLanguage = true
        try? VNImageRequestHandler(cgImage: image).perform([codes, text])
        let payloads = (codes.results ?? []).compactMap(\.payloadStringValue)
        if !payloads.isEmpty { return .code(payloads.joined(separator: "\n")) }
        var lines = (text.results ?? []).compactMap { observation in
            observation.topCandidates(1).first.map { PlainText.Line(string: $0.string, box: pixelRect(observation.boundingBox, in: image)) }
        }
        guard !lines.isEmpty else { return nil }
        // Vision leaves out many bullets that sit far from their text. Only at the start of a row: further in, it's an icon.
        if let pixels = Pixels(image) {
            let boxes = lines.map(\.box)
            for (index, box) in boxes.enumerated() {
                guard let bullet = pixels.bullet(leftOf: box),
                      !boxes.contains(where: { $0.minX < bullet.maxX && $0.minY < box.midY && $0.maxY > box.midY }) else { continue }
                lines[index].string = "• " + lines[index].string
                lines[index].box = box.union(bullet)
            }
        }
        return .text(PlainText.format(lines))
    }

    /// Vision's normalized, bottom-left box in image px, top-left origin.
    private static func pixelRect(_ box: CGRect, in image: CGImage) -> CGRect {
        let (width, height) = (CGFloat(image.width), CGFloat(image.height))
        return CGRect(x: box.minX * width, y: (1 - box.maxY) * height, width: box.width * width, height: box.height * height)
    }

    /// Top to bottom, left to right: pieces whose middles fall within a row's height share it.
    static func rows<Piece>(_ pieces: [Piece], box: (Piece) -> CGRect) -> [[Piece]] {
        var rows: [[Piece]] = []
        for piece in pieces.sorted(by: { box($0).minY < box($1).minY }) {
            if let last = rows.last?.last, abs(box(piece).midY - box(last).midY) < min(box(piece).height, box(last).height) / 2 {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows.map { $0.sorted { box($0).minX < box($1).minX } }
    }

    static func median(_ values: [CGFloat]) -> CGFloat {
        let sorted = values.sorted()
        return sorted.isEmpty ? 1 : max(sorted[(sorted.count - 1) / 2], 1) // the lower one of an even count
    }
}

// MARK: - Text Card

/// An area's text as it looks in the picture: lines with their indentation, each word in its color, and the
/// background behind it. Built off the main thread, then only read.
nonisolated struct StyledText: @unchecked Sendable {
    let text: NSAttributedString
    let background: NSColor
}

nonisolated extension TextRecognition {
    /// Text Card: the text inside `rect` (image px, top-left origin), line by line. Indentation and gaps come from where
    /// the words sit (in character widths, so code keeps its shape), and each word takes the color of its own pixels,
    /// so syntax highlighting survives. Accurate mode without language correction, since code isn't prose.
    static func styledText(in image: CGImage, rect: CGRect) -> StyledText? {
        let area = rect.standardized.integral.intersection(image.bounds)
        guard area.width >= 8, area.height >= 8, let crop = image.cropping(to: area), let pixels = Pixels(crop) else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: crop).perform([request])

        struct Word { let range: Range<String.Index>; let color: NSColor? }
        struct Piece { let string: String; let box: CGRect; let words: [Word] }
        let background = pixels.dominantColor()
        var palette: [NSColor] = [] // nearly equal colors become one, so a keyword is the same color everywhere
        func snapped(_ color: NSColor?) -> NSColor? {
            guard let color else { return nil }
            if let near = palette.first(where: { $0.distance(to: color) < 0.12 }) { return near }
            palette.append(color)
            return color
        }
        let pieces: [Piece] = (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first, !candidate.string.isEmpty else { return nil }
            let string = candidate.string
            var words: [Word] = []
            var start: String.Index?
            for index in string.indices + [string.endIndex] {
                let isSpace = index == string.endIndex || string[index].isWhitespace
                if !isSpace, start == nil { start = index }
                if isSpace, let from = start {
                    let box = (try? candidate.boundingBox(for: from..<index))?.boundingBox ?? observation.boundingBox
                    words.append(Word(range: from..<index, color: snapped(pixels.inkColor(in: pixelRect(box, in: crop), background: background))))
                    start = nil
                }
            }
            return Piece(string: string, box: pixelRect(observation.boundingBox, in: crop), words: words)
        }
        guard !pieces.isEmpty else { return nil }

        let rows = rows(pieces, box: \.box)
        let charWidth = median(pieces.map { $0.box.width / CGFloat(max($0.string.count, 1)) })
        // The distance from one line to the next (the median, so one line split in two can't shrink it); a gap of two is one blank line.
        let tops = rows.map { $0.map(\.box.minY).min() ?? 0 }
        let pitch = median(zip(tops.dropFirst(), tops).map { $0 - $1 })
        let left = pieces.map(\.box.minX).min() ?? 0

        let text = NSMutableAttributedString()
        for (index, row) in rows.enumerated() {
            if index > 0 {
                text.append(NSAttributedString(string: String(repeating: "\n", count: max(1, Int(((tops[index] - tops[index - 1]) / pitch).rounded())))))
            }
            var x = left
            for (index, piece) in row.enumerated() {
                let gap = Int(((piece.box.minX - x) / charWidth).rounded())
                text.append(NSAttributedString(string: String(repeating: " ", count: index == 0 ? max(gap, 0) : max(gap, 1))))
                let line = NSMutableAttributedString(string: piece.string)
                for word in piece.words {
                    guard let color = word.color else { continue }
                    line.addAttribute(.foregroundColor, value: color, range: NSRange(word.range, in: piece.string))
                }
                text.append(line)
                x = piece.box.maxX
            }
        }
        return StyledText(text: text, background: background)
    }
}

/// An image's sRGB pixels, for reading colors.
private nonisolated struct Pixels {
    let width: Int, height: Int
    private let data: [UInt8]

    init?(_ image: CGImage) {
        let (width, height) = (image.width, image.height)
        self.width = width
        self.height = height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.data = data
    }

    /// RGB 0…1 at (x, y), top-left origin.
    func rgb(_ x: Int, _ y: Int) -> SIMD3<Double> {
        let i = (y * width + x) * 4
        return SIMD3(Double(data[i]), Double(data[i + 1]), Double(data[i + 2])) / 255
    }

    /// The most common color (to 1/16 per channel), averaged within its bucket.
    func dominantColor(in rect: CGRect? = nil, where include: (SIMD3<Double>) -> Bool = { _ in true }) -> NSColor {
        let area = (rect ?? CGRect(x: 0, y: 0, width: width, height: height)).integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        var buckets: [Int: (sum: SIMD3<Double>, count: Int)] = [:]
        let step = area.width * area.height > 400_000 ? 2 : 1
        if !area.isNull {
            for y in stride(from: Int(area.minY), to: Int(area.maxY), by: step) {
                for x in stride(from: Int(area.minX), to: Int(area.maxX), by: step) {
                    let color = rgb(x, y)
                    guard include(color) else { continue }
                    let key = Int(color.x * 15.99) << 8 | Int(color.y * 15.99) << 4 | Int(color.z * 15.99)
                    buckets[key, default: (.zero, 0)].sum += color
                    buckets[key, default: (.zero, 0)].count += 1
                }
            }
        }
        guard let best = buckets.values.max(by: { $0.count < $1.count }) else { return .black }
        let mean = best.sum / Double(best.count)
        return NSColor(srgbRed: mean.x, green: mean.y, blue: mean.z, alpha: 1)
    }

    /// A word's color: the most common of its pixels that stand out most from the background (letters' cores, not
    /// their anti-aliased edges). Nil when nothing stands out.
    func inkColor(in rect: CGRect, background: NSColor) -> NSColor? {
        let area = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !area.isNull, area.width >= 1, area.height >= 1 else { return nil }
        let back = background.rgbVector
        var farthest = 0.0
        for y in Int(area.minY)..<Int(area.maxY) {
            for x in Int(area.minX)..<Int(area.maxX) { farthest = max(farthest, simd_distance(rgb(x, y), back)) }
        }
        guard farthest > 0.15 else { return nil }
        return dominantColor(in: area) { simd_distance($0, back) > farthest * 0.6 }
    }

    /// A small mark alone to the left of a line of text, about at its middle: its bullet.
    func bullet(leftOf line: CGRect) -> CGRect? {
        let search = CGRect(x: line.minX - line.height * 5, y: line.minY, width: line.height * 5, height: line.height)
            .integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !search.isNull, search.width >= 4, search.height >= 4 else { return nil }
        let back = dominantColor(in: search).rgbVector
        func ink(_ x: Int) -> [Int] { (Int(search.minY)..<Int(search.maxY)).filter { simd_distance(rgb(x, $0), back) > 0.15 } }

        let columns = (Int(search.minX)..<Int(search.maxX)).reversed()
        // The box may start a pixel into the first letter: look from the first empty column.
        guard let gap = columns.first(where: { ink($0).isEmpty }), let right = columns.first(where: { $0 < gap && !ink($0).isEmpty }) else { return nil }
        let left = (columns.first { $0 < right && ink($0).isEmpty } ?? Int(search.minX) - 1) + 1
        let rows = (left...right).flatMap(ink)
        guard let top = rows.min(), let bottom = rows.max() else { return nil }
        let mark = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        let isSmall = max(mark.width, mark.height) <= line.height * 0.7 && mark.width >= 2 && abs(mark.midY - line.midY) <= line.height / 4
        let isAlone = (max(Int(search.minX), left - Int(line.height / 2))..<left).allSatisfy { ink($0).isEmpty }
        return isSmall && isAlone ? mark : nil
    }
}

nonisolated extension NSColor {
    var rgbVector: SIMD3<Double> {
        let color = usingColorSpace(.sRGB) ?? .black
        return SIMD3(color.redComponent, color.greenComponent, color.blueComponent)
    }

    func distance(to other: NSColor) -> Double { simd_distance(rgbVector, other.rgbVector) }
}

nonisolated enum Readable: Equatable, Sendable {
    case code(String), text(String)
}
