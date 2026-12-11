// Reads the live values (watts, cadence...) from a picture of the MyWhoosh HUD.
//
// The HUD font is Rubik Italic, so each glyph is isolated and compared with digits
// drawn with the font. This replaces macOS text recognition, which misses short
// numbers. Everything else (icons, "km", "%") matches no digit and is skipped.
import AppKit

/// Values shown in the overlay. A value that cannot be read is nil.
struct RideValues: Codable {
    struct Profile: Codable {
        let heights: [Double]  // 0 to 100, left to right
        let position: Double   // rider, 0 to 1
    }
    var power, cadence, speed, grade, distance, gear, time, zone: String?
    var heartRate: String?
    var profile: Profile?

    enum CodingKeys: String, CodingKey {
        case power, cadence, speed, grade, distance, gear, time, zone, profile
        case heartRate = "heart_rate"
    }

    static let texts: [WritableKeyPath<RideValues, String?>] =
        [\.power, \.cadence, \.speed, \.grade, \.distance, \.gear, \.time, \.zone, \.heartRate]

    /// Number of values that could be read.
    var count: Int { Self.texts.filter { self[keyPath: $0] != nil }.count + (profile == nil ? 0 : 1) }
    /// None of these can be read in a menu or a loading screen.
    var isRide: Bool { power != nil || cadence != nil || speed != nil || time != nil }
}

/// A yes/no picture, row by row from the top.
struct Mask {
    let width, height: Int
    var on: [Bool]
}

/// RGB picture, row by row from the top, 4 bytes per pixel.
private struct Pixels {
    let width, height: Int
    let bytes: [UInt8]

    init(width: Int, height: Int, bytes: [UInt8]) {
        (self.width, self.height, self.bytes) = (width, height, bytes)
    }

    /// Colours are kept as they are stored in the image.
    init?(_ image: CGImage) {
        let width = image.width, height = image.height
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = buffer.withUnsafeMutableBytes { memory -> Bool in
            guard let context = CGContext(data: memory.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.init(width: width, height: height, bytes: buffer)
    }

    @inline(__always) func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) {
        let i = (y * width + x) * 4
        return (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
    }
}

/// Weights of the source pixels for each target pixel.
private struct Scaling {
    let first: Int
    let weights: [Double]

    /// kernel: weight at a distance, 0 from `reach` on. It gets wider when the picture gets smaller.
    static func steps(_ targets: Range<Int>, scale: Double, limit: Int, reach: Double, kernel: (Double) -> Double) -> [Scaling] {
        let wide = max(scale, 1)
        return targets.map { target in
            let centre = (Double(target) + 0.5) * scale
            let first = min(limit - 1, max(0, Int(centre - reach * wide + 0.5)))
            let last = max(first + 1, min(limit, Int(centre + reach * wide + 0.5)))
            let weights = (first..<last).map { kernel(abs(Double($0) + 0.5 - centre) / wide) }
            let sum = weights.reduce(0, +)
            return Scaling(first: first, weights: weights.map { $0 / sum })
        }
    }

    static func linear(_ x: Double) -> Double { max(0, 1 - x) }
    static func cubic(_ x: Double) -> Double {
        x < 1 ? (1.5 * x - 2.5) * x * x + 1 : x < 2 ? ((-0.5 * x + 2.5) * x - 4) * x + 2 : 0
    }
}

/// The game picture without its title bar, seen as if it were as wide as the reference.
private struct GamePicture {
    let pixels: Pixels
    let top: Int
    let height: Int
    private let scale: Double

    init(_ pixels: Pixels, skipping top: Int, width: Int) {
        self.pixels = pixels
        self.top = top
        scale = Double(pixels.width) / Double(width)
        height = Int((Double(pixels.height - top) / scale).rounded())
    }

    /// One part of the game, at the reference size. Rows outside of the picture are black.
    func part(_ columns: Range<Int>, _ rows: Range<Int>) -> Pixels {
        var bytes = [UInt8](repeating: 0, count: columns.count * rows.count * 4)
        let inside = rows.clamped(to: 0..<height)
        if inside.isEmpty { return Pixels(width: columns.count, height: rows.count, bytes: bytes) }
        let xs = Scaling.steps(columns, scale: scale, limit: pixels.width, reach: 2, kernel: Scaling.cubic)
        let ys = Scaling.steps(inside, scale: scale, limit: pixels.height - top, reach: 2, kernel: Scaling.cubic)
        // first the columns, for the source rows in use, then the rows
        let firstRow = ys[0].first, lastRow = ys.last!.first + ys.last!.weights.count
        var wide = [Double](repeating: 0, count: columns.count * (lastRow - firstRow) * 3)
        for y in firstRow..<lastRow {
            for (x, step) in xs.enumerated() {
                let source = ((y + top) * pixels.width + step.first) * 4, target = ((y - firstRow) * columns.count + x) * 3
                for channel in 0..<3 {
                    var sum = 0.0
                    for i in 0..<step.weights.count { sum += step.weights[i] * Double(pixels.bytes[source + i * 4 + channel]) }
                    wide[target + channel] = min(255, max(0, sum.rounded()))
                }
            }
        }
        for (index, step) in ys.enumerated() {
            let y = inside.lowerBound + index - rows.lowerBound
            for x in 0..<columns.count {
                for channel in 0..<3 {
                    var sum = 0.0
                    for i in 0..<step.weights.count {
                        sum += step.weights[i] * wide[((step.first + i - firstRow) * columns.count + x) * 3 + channel]
                    }
                    bytes[(y * columns.count + x) * 4 + channel] = UInt8(min(255, max(0, sum.rounded())))
                }
            }
        }
        return Pixels(width: columns.count, height: rows.count, bytes: bytes)
    }
}

final class Reader {
    private struct Zone {
        let x0, y0, x1, y1: Int
        let heights: ClosedRange<Int>  // of the digits
        var darkText = false
        var fromBottom = false
        var minScore = 0.84
    }

    // Zones in pixels of a 3024 px wide game picture, measured from the top of the game
    // area (below the black notch band).
    private static let width = 3024, height = 1898
    private static let time = Zone(x0: 1300, y0: 74, x1: 1730, y1: 150, heights: 46...62)
    private static let heartRate = Zone(x0: 1110, y0: 162, x1: 1340, y1: 254, heights: 46...62, darkText: true, minScore: 0.80)
    private static let power = Zone(x0: 1345, y0: 162, x1: 1665, y1: 254, heights: 54...74, darkText: true)
    private static let cadence = Zone(x0: 1670, y0: 162, x1: 1900, y1: 254, heights: 46...62, darkText: true, minScore: 0.80)
    // speed, average watts, distance: the digits are only 13 px high in a 1512 px wide window
    private static let line = Zone(x0: 1225, y0: 266, x1: 1815, y1: 318, heights: 21...34, minScore: 0.77)
    private static let grade = Zone(x0: 2790, y0: 334, x1: 2985, y1: 396, heights: 28...44)
    private static let gear = Zone(x0: 2460, y0: 1706, x1: 2890, y1: 1796, heights: 50...76, fromBottom: true)
    // Power zone strip Z1 to Z6: the current zone is wider than the five others.
    private static let stripLeft = 2356, stripWidth = 102, stripExtra = 24
    private static let stripRows = Array(397..<408) + Array(442..<452)  // above and below the labels
    // Elevation profile drawn over the mini map
    private static let profile = (x0: 2362, y0: 232, x1: 2986, y1: 392)
    private static let profileStep = 6  // one point every 6 px, the dots are about 9 px apart
    private static let profileMinSpan = 40.0  // px; keeps small bumps small instead of stretching them
    private static let glyph = (width: 24, height: 32)

    private let templates: [(digit: Character, ratio: Double, picture: [Double])]

    init?(font url: URL) {
        guard let descriptor = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first else { return nil }
        templates = [400, 500, 700, 800, 900].flatMap { weight in
            "0123456789".map { digit in
                let mask = Self.trim(Self.draw(String(digit), descriptor, weight: weight, size: 100, width: 200, height: 200))
                return (digit, Double(mask.width) / Double(mask.height), Self.normalise(mask))
            }
        }
    }

    // MARK: digits

    /// White text on black, as a mask. Also used by the tests.
    static func draw(_ text: String, _ descriptor: CTFontDescriptor, weight: Int, size: Double, width: Int, height: Int) -> Mask {
        let axis = 0x7767_6874  // "wght"
        let varied = CTFontDescriptorCreateCopyWithAttributes(descriptor, [kCTFontVariationAttribute: [axis: weight]] as CFDictionary)
        let string = NSAttributedString(string: text, attributes: [.font: CTFontCreateWithFontDescriptor(varied, size, nil),
                                                                   .foregroundColor: NSColor.white])
        var buffer = [UInt8](repeating: 0, count: width * height)
        buffer.withUnsafeMutableBytes { memory in
            let context = CGContext(data: memory.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            context.setShouldSmoothFonts(false)  // it makes the strokes thicker
            context.textPosition = CGPoint(x: 50, y: Double(height) * 0.35)
            CTLineDraw(CTLineCreateWithAttributedString(string), context)
        }
        return Mask(width: width, height: height, on: buffer.map { $0 > 127 })
    }

    private static func trim(_ mask: Mask) -> Mask {
        let lit = mask.on.indices.filter { mask.on[$0] }
        let xs = lit.map { $0 % mask.width }, ys = lit.map { $0 / mask.width }
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return mask }
        return Mask(width: x1 - x0 + 1, height: y1 - y0 + 1,
                    on: (y0...y1).flatMap { y in (x0...x1).map { mask.on[y * mask.width + $0] } })
    }

    /// Scale to the common glyph size, with grey edges.
    private static func normalise(_ mask: Mask) -> [Double] {
        let columns = Scaling.steps(0..<glyph.width, scale: Double(mask.width) / Double(glyph.width), limit: mask.width,
                                    reach: 1, kernel: Scaling.linear)
        let rows = Scaling.steps(0..<glyph.height, scale: Double(mask.height) / Double(glyph.height), limit: mask.height,
                                 reach: 1, kernel: Scaling.linear)
        var wide = [Double](repeating: 0, count: glyph.width * mask.height)
        for y in 0..<mask.height {
            for (x, column) in columns.enumerated() {
                for (i, weight) in column.weights.enumerated() where mask.on[y * mask.width + column.first + i] {
                    wide[y * glyph.width + x] += weight
                }
            }
        }
        var result = [Double](repeating: 0, count: glyph.width * glyph.height)
        for (y, row) in rows.enumerated() {
            for (i, weight) in row.weights.enumerated() {
                for x in 0..<glyph.width { result[y * glyph.width + x] += weight * wide[(row.first + i) * glyph.width + x] }
            }
        }
        return result
    }

    private func match(_ mask: Mask) -> (digit: Character, score: Double) {
        let ratio = Double(mask.width) / Double(mask.height), picture = Self.normalise(mask)
        var best: (digit: Character, score: Double) = ("?", 0)
        for template in templates where abs(ratio - template.ratio) <= 0.17 {
            var common = 0.0, total = 0.0
            for i in picture.indices {
                common += min(picture[i], template.picture[i])
                total += max(picture[i], template.picture[i])
            }
            if common / total > best.score { best = (template.digit, common / total) }
        }
        return best
    }

    private struct Box {
        var x0, x1, y0, y1: Int  // x1 and y1 are not included
        var width: Int { x1 - x0 }
        var height: Int { y1 - y0 }
    }

    /// Groups of touching pixels, corners included.
    private static func shapes(in mask: Mask) -> [(box: Box, mask: Mask)] {
        var seen = [Bool](repeating: false, count: mask.on.count)
        var result: [(Box, Mask)] = []
        for start in mask.on.indices where mask.on[start] && !seen[start] {
            var pixels = [start], next = 0
            seen[start] = true
            var box = Box(x0: mask.width, x1: 0, y0: mask.height, y1: 0)
            while next < pixels.count {
                let x = pixels[next] % mask.width, y = pixels[next] / mask.width
                next += 1
                box = Box(x0: min(box.x0, x), x1: max(box.x1, x + 1), y0: min(box.y0, y), y1: max(box.y1, y + 1))
                for ny in max(0, y - 1)...min(mask.height - 1, y + 1) {
                    for nx in max(0, x - 1)...min(mask.width - 1, x + 1) {
                        let index = ny * mask.width + nx
                        if mask.on[index] && !seen[index] {
                            seen[index] = true
                            pixels.append(index)
                        }
                    }
                }
            }
            var shape = Mask(width: box.width, height: box.height, on: [Bool](repeating: false, count: box.width * box.height))
            for pixel in pixels { shape.on[(pixel / mask.width - box.y0) * box.width + pixel % mask.width - box.x0] = true }
            result.append((box, shape))
        }
        return result
    }

    /// Numbers found in a text mask, left to right. Colons come out as dots.
    func numbers(in mask: Mask, heights: ClosedRange<Int>, minScore: Double = 0.84) -> [String] {
        var glyphs: [(box: Box, digit: Character)] = [], small: [Box] = []
        for (box, shape) in Self.shapes(in: mask) {
            if heights.contains(box.height) {
                let (digit, score) = match(shape)
                if score >= minScore { glyphs.append((box, digit)) } else if score >= minScore - 0.06 { glyphs.append((box, "?")) }
            } else if Double(box.height) < Double(heights.lowerBound) * 0.45 && box.height * box.width >= 6 {
                small.append(box)
            }
        }
        glyphs.sort { $0.box.x0 < $1.box.x0 }

        var found: [(end: Int, text: String)] = []
        for (box, digit) in glyphs {
            let size = Double(box.height), x0 = Double(box.x0), y0 = Double(box.y0)
            if let last = found.last, x0 - Double(last.end) < size * 0.7 {
                let dot = small.contains { b in
                    let middle = Double(b.x0 + b.x1) / 2
                    return middle >= Double(last.end) - size * 0.15 && middle <= x0 + size * 0.15
                        && Double(b.y0) > y0 + size * 0.6 && Double(b.width) < size * 0.4
                }
                if dot || x0 - Double(last.end) < size * 0.25 {
                    found[found.count - 1] = (box.x1, last.text + (dot ? "." : "") + String(digit))
                    continue
                }
            }
            let minus = small.contains { b in
                let gap = x0 - Double(b.x1) + size * 0.1, middle = Double(b.y0 + b.y1) / 2
                return gap >= 0 && gap < size * 0.45 && Double(b.width) > 1.4 * Double(b.height)
                    && middle > y0 + size * 0.25 && middle < y0 + size * 0.75
            }
            found.append((box.x1, (minus ? "-" : "") + String(digit)))
        }
        // no value is better than a number with a missing digit
        return found.map(\.text).filter { !$0.contains("?") }
    }

    // MARK: picture

    func read(_ image: CGImage) -> RideValues {
        // a plain sky looks like a title bar too: keep the reading that finds the most values
        guard let pixels = Pixels(image) else { return RideValues() }
        let band = Self.bandHeight(pixels)
        var best = RideValues()
        for (index, top) in (band > 0 ? [band, 0] : [0]).enumerated() {
            let values = read(GamePicture(pixels, skipping: top, width: Self.width))
            if index == 0 || values.count > best.count { best = values }
        }
        return best
    }

    /// Height of a possible window title bar or black notch band at the top, 0 if none.
    private static func bandHeight(_ pixels: Pixels) -> Int {
        // both are plain on the right side (the title is on the left), then the game starts abruptly
        let columns = Int(Double(pixels.width) * 0.6)..<Int(Double(pixels.width) * 0.95)
        func row(_ y: Int) -> [Int] {
            columns.map { x in
                let (r, g, b) = pixels.rgb(x, y)
                return (r * 299 + g * 587 + b * 114) / 1000
            }
        }
        func mean(_ values: [Int]) -> Double { Double(values.reduce(0, +)) / Double(max(values.count, 1)) }
        let first = mean(row(0))
        var top = 0
        while top < pixels.height / 12 {
            let values = row(top)
            guard let low = values.min(), let high = values.max(), high - low < 12, abs(mean(values) - first) < 6 else { break }
            top += 1
        }
        if top < 10 || top + 1 >= pixels.height { return 0 }
        return mean(zip(row(top + 1), row(top - 1)).map { abs($0 - $1) }) < 8 ? 0 : top
    }

    private func read(_ game: GamePicture) -> RideValues {
        func numbers(_ zone: Zone, brightness: Int = 200) -> [String] {
            let shift = zone.fromBottom ? game.height - Self.height : 0
            let part = game.part(zone.x0..<zone.x1, zone.y0 + shift..<zone.y1 + shift)
            var on: [Bool] = []
            on.reserveCapacity(part.width * part.height)
            for y in 0..<part.height {
                for x in 0..<part.width {
                    let (r, g, b) = part.rgb(x, y)
                    on.append(zone.darkText ? max(r, g, b) < 150 : min(r, g, b) > brightness)
                }
            }
            return self.numbers(in: Mask(width: part.width, height: part.height, on: on), heights: zone.heights,
                                minScore: zone.minScore)
        }
        func single(_ zone: Zone) -> String? {
            let found = numbers(zone)
            return found.count == 1 ? found[0] : nil
        }
        var values = RideValues()
        values.heartRate = single(Self.heartRate)
        values.power = single(Self.power)
        values.cadence = single(Self.cadence)
        values.grade = single(Self.grade)
        values.gear = single(Self.gear)
        var line = numbers(Self.line)
        if line.count != 3 { line = numbers(Self.line, brightness: 170) }  // digits cut in two: accept greyer pixels
        if line.count == 3 { (values.speed, values.distance) = (line[0], line[2]) }
        if let clock = single(Self.time)?.replacingOccurrences(of: ".", with: ":"),
           clock.range(of: #"^(\d+:)?\d{1,2}:\d\d$"#, options: .regularExpression) != nil { values.time = clock }
        if game.height > Self.profile.y1 + 70 {
            values.zone = Self.readZone(game)
            values.profile = Self.readProfile(game)
        }
        return values
    }

    /// Find the current power zone from the position of the five colour borders.
    private static func readZone(_ game: GamePicture) -> String? {
        let top = stripRows[0], left = stripLeft, strip = game.part(left..<width, top..<stripRows.last! + 1)
        func mean(_ range: Range<Int>) -> [Double] {
            var sum = [0.0, 0.0, 0.0]
            for y in stripRows { for x in range {
                let (r, g, b) = strip.rgb(x - left, y - top)
                sum[0] += Double(r); sum[1] += Double(g); sum[2] += Double(b)
            } }
            return sum.map { $0 / Double(stripRows.count * range.count) }
        }
        func border(_ x: Int) -> Double {
            zip(mean(x - 6..<x - 1), mean(x + 2..<x + 7)).reduce(0) { $0 + abs($1.0 - $1.1) }
        }
        let plain = (1...5).map { border(stripLeft + stripWidth * $0) }
        let moved = (1...5).map { border(stripLeft + stripWidth * $0 + stripExtra) }
        // borders to the right of the current zone are moved by its extra width
        let scores = (0..<6).map { plain[..<$0].reduce(0, +) + moved[$0...].reduce(0, +) }
        let sorted = scores.sorted(by: >)
        if sorted[0] < 120 || sorted[0] - sorted[1] < 15 { return nil }
        return scores.firstIndex(of: sorted[0]).map { String($0 + 1) }
    }

    /// Follow the dotted orange elevation line.
    private static func readProfile(_ game: GamePicture) -> RideValues.Profile? {
        let width = profile.x1 - profile.x0, height = profile.y1 - profile.y0, steps = width / profileStep
        let part = game.part(profile.x0..<profile.x1, profile.y0..<profile.y1)
        var yellow = [Int](repeating: 0, count: width)
        var hits = [[Double]](repeating: [Double](repeating: 0, count: height), count: steps)  // step, row
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = part.rgb(x, y)
                if r > 200 && g > 160 && b < 130 { yellow[x] += 1; continue }
                let triangle = y >= height - 50 && (2795 - profile.x0..<2845 - profile.x0).contains(x)  // next to the grade
                if r > 150 && r - b > 75 && r - g > 50 && !triangle && x / profileStep < steps { hits[x / profileStep][y] += 1 }
            }
        }
        let marker = yellow.indices.filter { Double(yellow[$0]) / Double(height) > 0.6 }
        if marker.isEmpty { return nil }

        func smooth(_ values: [Double]) -> [Double] {
            values.indices.map { (values[max($0 - 1, 0)] + values[$0] + values[min($0 + 1, values.count - 1)]) / 3 }
        }
        hits = hits.map { smooth($0).map { min($0, 3) } }
        if Double(hits.filter { $0.max()! > 0.5 }.count) / Double(steps) < 0.6 { return nil }

        // smoothest path through the orange dots (other riders are orange spots too)
        var score = hits[0], origins: [[Int]] = []
        for step in 1..<steps {
            var origin = [Int](repeating: 0, count: height), next = hits[step]
            for row in 0..<height {
                var best = -Double.infinity
                for from in 0..<height {
                    let total = score[from] - 0.12 * Double(abs(row - from))
                    if total > best { best = total; origin[row] = from }
                }
                next[row] += best
            }
            origins.append(origin)
            score = next
        }
        var path = [score.firstIndex(of: score.max()!)!]
        for origin in origins.reversed() { path.append(origin[path.last!]) }
        let heights = smooth(path.reversed().map { -Double($0) })
        let low = heights.min()!, span = max(heights.max()! - low, profileMinSpan)
        let position = Double(marker.reduce(0, +)) / Double(marker.count) / Double(width)
        return .init(heights: heights.map { (($0 - low) / span * 100).rounded() }, position: (position * 1000).rounded() / 1000)
    }
}
