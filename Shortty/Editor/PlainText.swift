import CoreGraphics

/// Recognized lines as text to paste: one line each, a blank line where the picture has a gap, bullets written as
/// "- item" and a wrapped list item back on one line. Works from where the lines sit; pure.
nonisolated enum PlainText {
    struct Line {
        var string: String
        /// Image px, top-left origin.
        var box: CGRect
    }

    private struct Row {
        let string: String
        let box: CGRect
        let isItem: Bool
    }

    private static let bullets: Set<Character> = ["•", "◦", "▪", "■", "●", "○", "‣", "⁃", "·", "・", "∙"]
    /// Bullets only with a space after them: "-5" and "*.png" aren't list items.
    private static let spacedBullets: Set<Character> = ["-", "–", "*"]

    static func format(_ lines: [Line]) -> String {
        guard !lines.isEmpty else { return "" }
        let height = TextRecognition.median(lines.map(\.box.height))
        let pieces = lines.map { line in // a bullet on its own is short: as tall as a line, it lands in its item's row
            guard line.string.count == 1, line.box.height < height else { return line }
            return Line(string: line.string, box: line.box.insetBy(dx: 0, dy: (line.box.height - height) / 2))
        }
        let joined = TextRecognition.rows(pieces, box: \.box).map { row in
            (string: row.map(\.string).joined(separator: " "), box: row.map(\.box).reduce(CGRect.null) { $0.union($1) })
        }
        // "o" is a word in some languages: a bullet only when the rest of the area looks like a list too.
        let oIsBullet = joined.count { $0.string.hasPrefix("o ") || $0.string.first.map(bullets.contains) == true } > 1
        let rows = joined.map { row in
            let item = itemText(row.string, oIsBullet: oIsBullet)
            return Row(string: item.map { "- " + $0 } ?? row.string, box: row.box, isItem: item != nil || isNumbered(row.string))
        }

        // Blocks: rows without a clear gap between them. Loose line spacing isn't a gap, unless it's well over a line.
        let gaps = zip(rows.dropFirst(), rows).map { $0.box.minY - $1.box.maxY }
        let usualGap = min(TextRecognition.median(gaps), height * 1.25)
        var blocks = [[rows[0]]]
        for (row, gap) in zip(rows.dropFirst(), gaps) {
            if gap > usualGap + height / 2 { blocks.append([row]) } else { blocks[blocks.count - 1].append(row) }
        }
        return blocks.map(text).joined(separator: "\n\n")
    }

    private static func text(of block: [Row]) -> String {
        let right = block.map(\.box.maxX).max() ?? 0
        var text = block[0].string
        var item = block[0].isItem ? block[0] : nil
        for (row, previous) in zip(block.dropFirst(), block) {
            // The rest of a wrapped item sits right of its bullet, and its first word had no room on the line before.
            let letter = row.box.width / CGFloat(max(row.string.count, 1))
            let firstWord = CGFloat(row.string.prefix { $0 != " " }.count + 1) * letter
            let wraps = !row.isItem && item.map { row.box.minX > $0.box.minX + $0.box.height / 3 } == true
            text += (wraps && previous.box.maxX + firstWord >= right ? " " : "\n") + row.string
            if !wraps { item = row.isItem ? row : nil }
        }
        return text
    }

    /// The text after a line's bullet; nil when it has none (or nothing else).
    private static func itemText(_ string: String, oIsBullet: Bool) -> String? {
        guard let first = string.first else { return nil }
        let rest = string.dropFirst()
        let isBullet = bullets.contains(first) || rest.first == " " && (spacedBullets.contains(first) || first == "o" && oIsBullet)
        let text = rest.drop { $0 == " " }
        return isBullet && !text.isEmpty ? String(text) : nil
    }

    /// "1. …", "12) …", "a. …": keeps its number.
    private static func isNumbered(_ string: String) -> Bool { string.prefixMatch(of: #/(\d{1,3}|[A-Za-z])[.)] /#) != nil }
}
