import Foundation

/// The numbers written in groups, found in one pass over the digit runs of a text. A screen full of numbers is read at every step, and one
/// pattern for each way of writing a card would read all of it again each time.
///
/// `CardNumberGroupsTests` holds the same forms written as patterns and compares the two on drawn texts.
extension SecretPatternMatcher {
    /// A run of decimal digits, in UTF-16 offsets as `NSRange` counts them.
    private struct DigitRun {
        var start: Int
        var end: Int
        var count: Int
    }

    /// What stands between two runs: one to three blanks, or one mark with or without a blank on each side.
    private enum Gap {
        case blanks, mark, other
    }

    /// `cards`: a number of thirteen to nineteen digits, or one in the groups a card is written in with one kind of separator all through,
    /// starting as the cards in use do, whole, with the right last digit. `codes`: eleven groups of four or more, the key of an invoice.
    /// `acrossLines`: also a card with a line break or a tab in it.
    static func groupedNumbers(in text: String, acrossLines: Bool) -> (cards: [NSRange], codes: [NSRange]) {
        let units = Array(text.utf16)
        var runs: [DigitRun] = []
        var index = 0
        while index < units.count {
            let (scalar, width) = scalar(at: index, in: units)
            if isDigit(scalar) {
                if let last = runs.indices.last, runs[last].end == index {
                    runs[last].end += width
                    runs[last].count += 1
                } else {
                    runs.append(DigitRun(start: index, end: index + width, count: 1))
                }
            }
            index += width
        }
        // `gaps[i]` stands between `runs[i]` and the next.
        let gaps: [Gap] = runs.indices.dropLast().map { gap(from: runs[$0].end, to: runs[$0 + 1].start, in: units) }

        var cards: [NSRange] = []
        var codes: [NSRange] = []

        /// Whether the `count` gaps after the run are of one kind: all blanks, or the very same mark with the very same blanks.
        func agree(_ first: Int, _ count: Int) -> Bool {
            let kind = gaps[first]
            guard kind != .other else { return false }
            let written = units[runs[first].end..<runs[first + 1].start]
            return (first + 1..<first + count).allSatisfy { next in
                gaps[next] == kind && (kind == .blanks || units[runs[next].end..<runs[next + 1].start] == written)
            }
        }
        func consider(_ first: Int, _ last: Int) {
            let start = runs[first].start, end = runs[last].end
            // Not the start of a name, nor of an address.
            if end < units.count {
                let (next, width) = scalar(at: end, in: units)
                if isLetterOrUnderscore(next) { return }
                if next == "." || next == "-", end + width < units.count, isLetterOrUnderscore(scalar(at: end + width, in: units).0) { return }
            }
            var sum = 0, position = 0
            for run in runs[first...last].reversed() {
                var at = run.end
                while at > run.start {
                    let (digit, width) = scalar(before: at, in: units)
                    var value = digitValue(digit)
                    if position % 2 == 1 { value = value * 2 > 9 ? value * 2 - 9 : value * 2 }
                    sum += value
                    position += 1
                    at -= width
                }
            }
            guard (12...19).contains(position), sum % 10 == 0 else { return }
            if !acrossLines, units[start..<end].contains(where: isLineBreakOrTab) { return }
            cards.append(NSRange(location: start, length: end - start))
        }

        var codeStart = 0
        for first in runs.indices {
            // Groups of four, one after the other.
            if runs[first].count != 4 {
                codeStart = first + 1
            } else if first + 1 == runs.count || runs[first + 1].count != 4 || gaps[first] == .other {
                if first - codeStart >= 10 {
                    codes.append(NSRange(location: runs[codeStart].start, length: runs[first].end - runs[codeStart].start))
                }
                codeStart = first + 1
            }

            let size = runs[first].count
            guard size == 4 || (13...19).contains(size), startsAsACard(runs[first], in: units) else { continue }
            let start = runs[first].start
            var previous: Unicode.Scalar?, beforeIt: Unicode.Scalar?
            if start > 0 {
                let (one, width) = scalar(before: start, in: units)
                previous = one
                if start > width { beforeIt = scalar(before: start - width, in: units).0 }
            }
            // Not the end of a name or of a longer number.
            if let previous {
                if isLetterOrUnderscore(previous) { continue }
                if previous == "." || previous == "-", let beforeIt, isLetterOrUnderscore(beforeIt) { continue }
            }
            if size != 4 {
                // Nor the fraction of a number.
                if previous == "." || previous == ",", let beforeIt, isDigit(beforeIt) { continue }
                consider(first, first)
                continue
            }
            func group(_ offset: Int, _ sizes: ClosedRange<Int>) -> Bool {
                first + offset < runs.count && sizes.contains(runs[first + offset].count)
            }
            if group(1, 4...4), group(2, 4...4), group(3, 4...4), agree(first, 3) {
                consider(first, first + 3)
                if group(4, 3...3), agree(first, 4) { consider(first, first + 4) }
            }
            if group(1, 6...6), group(2, 4...5), agree(first, 2) { consider(first, first + 2) }
        }
        return (cards, codes)
    }

    /// The position of the first of `ranges` (sorted, apart from each other) that shares something with `range`.
    static func firstIndex(of ranges: [NSRange], sharingWith range: NSRange) -> Int? {
        var low = 0, high = ranges.count
        while low < high {
            let middle = (low + high) / 2
            if NSMaxRange(ranges[middle]) <= range.location { low = middle + 1 } else { high = middle }
        }
        return low < ranges.count && ranges[low].location < NSMaxRange(range) ? low : nil
    }

    static func crossesLines(_ range: NSRange, in text: String) -> Bool {
        let units = text.utf16
        let start = units.index(units.startIndex, offsetBy: range.location)
        return units[start..<units.index(start, offsetBy: range.length)].contains(where: isLineBreakOrTab)
    }

    private static func scalar(at index: Int, in units: [UInt16]) -> (Unicode.Scalar, Int) {
        let unit = units[index]
        if let scalar = Unicode.Scalar(unit) { return (scalar, 1) }
        if UTF16.isLeadSurrogate(unit), index + 1 < units.count, UTF16.isTrailSurrogate(units[index + 1]) {
            let value = 0x10000 + (UInt32(unit) - 0xD800) << 10 + (UInt32(units[index + 1]) - 0xDC00)
            if let scalar = Unicode.Scalar(value) { return (scalar, 2) }
        }
        return ("\u{FFFD}", 1)
    }

    private static func scalar(before index: Int, in units: [UInt16]) -> (Unicode.Scalar, Int) {
        if index > 1, UTF16.isTrailSurrogate(units[index - 1]), UTF16.isLeadSurrogate(units[index - 2]) {
            return scalar(at: index - 2, in: units)
        }
        return scalar(at: index - 1, in: units)
    }

    private static func isDigit(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 0x80 ? (0x30...0x39).contains(scalar.value) : scalar.properties.generalCategory == .decimalNumber
    }

    private static func digitValue(_ scalar: Unicode.Scalar) -> Int {
        scalar.value < 0x80 ? Int(scalar.value) - 0x30 : Int(scalar.properties.numericValue ?? 0)
    }

    private static func isLetterOrUnderscore(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.value < 0x80 { return scalar == "_" || (0x41...0x5A).contains(scalar.value) || (0x61...0x7A).contains(scalar.value) }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
        default: return false
        }
    }

    /// What `\s` stands for in a pattern.
    private static func isBlank(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09, 0x0A, 0x0C, 0x0D, 0x20: return true
        case 0..<0x80: return false
        default:
            let category = scalar.properties.generalCategory
            return category == .spaceSeparator || category == .lineSeparator || category == .paragraphSeparator
        }
    }

    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x2B, 0x2D, 0x2E, 0x2F, 0x5F, 0x2010...0x2015, 0x2212: return true
        default: return false
        }
    }

    private static func isLineBreakOrTab(_ unit: UInt16) -> Bool {
        (0x09...0x0D).contains(unit) || unit == 0x85 || unit == 0x2028 || unit == 0x2029
    }

    private static func gap(from start: Int, to end: Int, in units: [UInt16]) -> Gap {
        // Three of what may stand there, each of one unit.
        guard end - start <= 3 else { return .other }
        var index = start, blanks = 0, marks = 0, markAt = 0, length = 0
        while index < end {
            let (scalar, width) = scalar(at: index, in: units)
            if isBlank(scalar) {
                blanks += 1
            } else if isMark(scalar) {
                marks += 1
                markAt = length
            } else {
                return .other
            }
            length += 1
            index += width
        }
        if marks == 0 { return .blanks }
        return marks == 1 && markAt <= 1 && length - markAt <= 2 ? .mark : .other
    }

    /// 3 to 6, or 22 to 27, in the digits of the Latin alphabet.
    private static func startsAsACard(_ run: DigitRun, in units: [UInt16]) -> Bool {
        let first = units[run.start]
        if (0x33...0x36).contains(first) { return true }
        return first == 0x32 && run.count > 1 && (0x32...0x37).contains(units[run.start + 1])
    }
}
