// Checks the HUD reader on drawn pictures, the controller frames and the settings.
// Run: sh tests/run.sh
import AppKit

var failures = 0, checks = 0
func expect<T: Equatable>(_ value: T, _ expected: T, _ name: String) {
    checks += 1
    if value != expected { failures += 1; print("FAILED \(name): \(value), expected \(expected)") }
}

// MARK: reader

let font = URL(fileURLWithPath: CommandLine.arguments[1])
let reader = Reader(font: font)!
let descriptor = (CTFontManagerCreateFontDescriptorsFromURL(font as CFURL) as! [CTFontDescriptor])[0]

func read(_ text: String, weight: Int, size: Double, _ heights: ClosedRange<Int>) -> [String] {
    reader.numbers(in: Reader.draw(text, descriptor, weight: weight, size: size, width: 500, height: 150), heights: heights)
}
for value in stride(from: 0, to: 1300, by: 7) { expect(read("\(value)", weight: 800, size: 90, 54...74), ["\(value)"], "power") }
for tenths in stride(from: 0, to: 200, by: 3) {
    for text in ["\(Double(tenths) / 10)", "-\(Double(tenths) / 10)"] { expect(read(text, weight: 700, size: 50, 28...44), [text], "grade") }
}

/// A fake game picture with every value the reader knows.
func ride(width: Int, titleBar: Int, values: RideValues, climb: Bool) -> CGImage {
    let scale = Double(width) / 3024, height = Int(1898 * scale)
    let context = CGContext(data: nil, width: width, height: height + titleBar, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setShouldSmoothFonts(false)
    func color(_ hex: Int) -> CGColor {
        CGColor(red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1)
    }
    context.setFillColor(color(0xE8E8E8))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height + titleBar))
    context.scaleBy(x: scale, y: scale)  // the game area is at the bottom
    func fill(_ hex: Int, _ x: Double, _ y: Double, _ w: Double, _ h: Double) {
        context.setFillColor(color(hex))
        context.fill(CGRect(x: x, y: 1898 - y - h, width: w, height: h))
    }
    func write(_ text: String?, _ x: Double, middle: Double, _ weight: Int, _ size: Double, _ hex: Int = 0xFFFFFF) {
        let varied = CTFontDescriptorCreateCopyWithAttributes(descriptor, [kCTFontVariationAttribute: [0x7767_6874: weight]] as CFDictionary)
        let string = NSAttributedString(string: text ?? "", attributes: [
            .font: CTFontCreateWithFontDescriptor(varied, size, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color(hex)])
        context.textPosition = CGPoint(x: x, y: 1898 - middle - size * 0.35)
        CTLineDraw(CTLineCreateWithAttributedString(string), context)
    }
    fill(0x161D2E, 0, 0, 3024, 1898)
    fill(0xFFFFFF, 1060, 157, 910, 105)
    write(values.time, 1380, middle: 112, 700, 76)
    write(values.heartRate, 1180, middle: 209, 400, 76, 0x3C4350)
    write(values.power, 1420, middle: 209, 800, 90, 0x3C4350)
    write(values.cadence, 1750, middle: 209, 400, 76, 0x3C4350)
    for (text, x, weight) in [(values.speed, 1290.0, 700), ("km/h", 1345, 400), ("198", 1450, 700), ("W(Avg)", 1530, 400),
                              (values.distance, 1670, 700), ("km", 1765, 400)] { write(text, x, middle: 292, weight, 36) }
    if climb {  // flat, then up
        for x in stride(from: 0.0, to: 624, by: 9) { fill(0xF07832, 2362 + x, 320 - max(0, x - 300) * 0.2, 6, 6) }
        fill(0xFFD63C, 2512, 232, 6, 160)
    }
    write(values.grade, 2850, middle: 366, 700, 50)
    write(values.gear, 2620, middle: 1752, 800, 88)
    var x = 2356.0  // power zone strip, the current zone is wider
    for (index, hex) in [0x82878C, 0x4C6878, 0x35B56A, 0x796F4D, 0x75594F, 0x5F3C3D].enumerated() {
        let width = "\(index + 1)" == values.zone ? 126.0 : 102
        fill(hex, x, 396, width, 58)
        x += width
    }
    return context.makeImage()!
}

for zone in 1...6 {
    for (width, titleBar) in [(3024, 0), (3024, 64), (1512, 0), (1512, 32)] {
        var values = RideValues()
        values.time = zone > 3 ? "1:02:3\(zone)" : "4\(zone):07"
        values.heartRate = "\(118 + zone * 7)"
        values.power = "\(zone * 73)"
        values.cadence = "\(82 + zone)"
        values.speed = "\(20 + zone * 2)"
        values.distance = "1\(zone).4"
        values.grade = "\(zone - 4)"
        values.gear = "\(zone * 4)"
        values.zone = "\(zone)"
        let found = reader.read(ride(width: width, titleBar: titleBar, values: values, climb: zone > 1))
        for key in RideValues.texts { expect(found[keyPath: key], values[keyPath: key], "\(width)+\(titleBar) \(key)") }
        expect(found.profile != nil, zone > 1, "profile")
        if let profile = found.profile {
            expect(profile.heights.first! < 3 && profile.heights.last! > 97, true, "climb")
            expect(abs(profile.position - 0.245) < 0.01, true, "rider position")
        }
    }
}
let menu = CGContext(data: nil, width: 1512, height: 949, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
expect(reader.read(menu.makeImage()!).count, 0, "empty picture")
let tiny = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
expect(reader.read(tiny.makeImage()!).count, 0, "tiny picture")

// MARK: controller frames, recorded from real controllers for the right side

func frame(_ hex: String, _ side: Side) -> Frame? { Frame(Data(hex.split(separator: " ").map { UInt8($0, radix: 16)! }), from: side) }
expect(frame("23 08 ff ff ff ff 0f", .right), .buttons([]), "nothing pressed")
expect(frame("23 08 ef ff ff ff 0f", .right), .buttons(["a"]), "A")
expect(frame("23 08 df ff ff ff 0f", .right), .buttons(["b"]), "B")
expect(frame("23 08 ff fe ff ff 0f", .right), .buttons(["z"]), "Z")
expect(frame("23 08 ff df ff ff 0f", .right), .buttons(["plus"]), "+")
expect(frame("23 08 ff df ff ff 0f", .left), .buttons([]), "+ relayed by the left one")
expect(frame("23 08 ff fd ff ff 0f", .left), .buttons(["minus"]), "−")
expect(frame("23 08 fc ff ff ff 0f", .left), .buttons(["left", "up"]), "two buttons")
expect(frame("19 10 4c", .right), .battery(76), "battery")
expect(frame("ff 05 00 01", .left), .stopped, "locked")
for broken in ["", "23", "23 08", "23 08 ff ff", "23 12 ff", "19", "19 10", "52 69 64 65 4f 6e"] {
    expect(frame(broken, .right), nil, "broken frame \(broken)")
}
expect(Side(manufacturerData: Data([0x4A, 0x09, 0x0A, 0x01])), .right, "right controller")
expect(Side(manufacturerData: Data([0x4A, 0x09, 0x0B])), .left, "left controller")
expect(Side(manufacturerData: Data([0x4C, 0x00, 0x0B])), nil, "other device")

// MARK: settings

let file = FileManager.default.temporaryDirectory.appendingPathComponent("click-shift-\(getpid())/buttons.json")
expect(Buttons.load(from: file), Buttons.defaults, "first launch")
try Buttons.save(["a": "key:m", "a:long": "steer_left", "b:double": "mute", "b:triple": "mute", "b": "shift_up", "x": "mute", "y": "rm -rf", "z": "key:mm"], to: file)
expect(Buttons.load(from: file), ["a": "key:m", "a:long": "steer_left", "b:double": "mute", "b": "shift_up"], "unknown choices dropped")
try Data("{oops".utf8).write(to: file)
expect(Buttons.load(from: file), Buttons.defaults, "damaged file")
try FileManager.default.removeItem(at: file.deletingLastPathComponent())

// MARK: presses, with a clock moved by hand. "steer" lasts as long as the button.

/// Steps: "+" button down, "-" button up, a number waits. Returns the actions, with the time of each one in ms.
func play(_ steps: String, _ mapping: [String: String], close: Bool = false) -> String {
    var now = 0, done: [String] = [], timers: [(id: Int, at: Int, work: () -> Void)] = [], last = 0
    let presses = Presses()
    presses.action = { mapping[$0] }
    presses.start = { action in
        done.append("\(now) \(action)")
        return action == "steer" ? { done.append("\(now) end") } : nil
    }
    presses.later = { delay, work in
        last += 1
        let id = last
        timers.append((id, now + Int((delay * 1000).rounded()), work))
        return { timers.removeAll { $0.id == id } }
    }
    for step in steps.split(separator: " ") {
        if step == "+" { presses.down("b") } else if step == "-" { presses.up("b") } else {
            let end = now + Int(step)!
            while let next = timers.filter({ $0.at <= end }).min(by: { $0.at < $1.at }) {
                timers.removeAll { $0.id == next.id }
                now = next.at
                next.work()
            }
            now = end
        }
    }
    if close { presses.releaseAll() }
    return done.joined(separator: ", ")
}
let simple = ["b": "one"], double = ["b": "one", "b:double": "two"], long = ["b": "one", "b:long": "hold"]
let three = ["b": "one", "b:double": "two", "b:long": "hold"]
expect(play("+ 100 - 1000", simple), "0 one", "simple press: at once")
expect(play("+ 100 - 100 + 100 - 1000", simple), "0 one, 200 one", "two simple presses")
expect(play("+ 100 - 1000", double), "400 one", "a double press is possible: wait for it")
expect(play("+ 100 - 100 + 100 - 1000", double), "200 two", "double press")
expect(play("+ 100 - 100 + 100 - 100 + 100 - 1000", double), "200 two, 800 one", "third press")
expect(play("+ 100 - 400 + 100 - 1000", double), "400 one, 900 one", "too slow for a double press")
expect(play("+ 100 - 1000", long), "100 one", "a long press is possible: wait for the release")
expect(play("+ 900 - 1000", long), "500 hold", "long press")
expect(play("+ 900 - 1000", three), "500 hold", "long press, not a double one")
expect(play("+ 100 - 100 + 900 - 1000", three), "200 two", "double press, held")
expect(play("+ 100 - 1000", ["b:long": "hold"]), "", "nothing for a simple press")
expect(play("+ 800 - 1000", ["b": "steer"]), "0 steer, 800 end", "steer while held")
expect(play("+ 800 - 1000", ["b": "one", "b:long": "steer"]), "500 steer, 800 end", "steer with a long press")
expect(play("+ 900 - 1000", ["b": "steer", "b:double": "two"]), "500 steer, 900 end", "steer, with a double press")
expect(play("+ 100 - 1000", ["b": "steer", "b:long": "hold"]), "100 steer, 350 end", "short steer")
expect(play("+ 100 + 100 -", ["b": "steer"]), "0 steer, 100 end, 100 steer, 200 end", "release lost")
expect(play("+ 100", ["b": "steer"], close: true), "0 steer, 100 end", "app closed")
expect(play("- 100", three), "", "release alone")

// MARK: overlay

for (width, height) in [(1280, 800), (1280, 832), (1440, 900), (1470, 956), (1512, 982), (1728, 1117), (1920, 1200), (2560, 1600),
                        (1280, 720), (1366, 768), (1920, 1080), (2560, 1440), (3840, 2160), (2560, 1080), (3440, 1440), (1024, 768)] {
    let screen = NSRect(x: 0, y: 0, width: width, height: height), bars = Overlay.frames(for: screen.size)
    expect(bars.allSatisfy { screen.contains($0) }, true, "bars inside \(width)x\(height) \(bars)")
    for i in bars.indices { for j in bars.indices where j > i { expect(bars[i].intersects(bars[j]), false, "bars \(i) and \(j) at \(width)x\(height)") } }
}

// MARK: updates

func release(_ tag: String, _ page: String = "https://github.com/paulbouvignies/click-shift/releases/tag/x") -> Release {
    try! JSONDecoder().decode(Release.self, from: Data(#"{"tag_name": "\#(tag)", "html_url": "\#(page)", "other": 1}"#.utf8))
}
for (tag, current, newer) in [("v1.0.1", "1.0.0", true), ("v1.10.0", "1.9.2", true), ("2.0.0", "1.9.9", true), ("v1.0.0", "1.0.0", false),
                              ("v1.0.0", "1.0.1", false), ("v0.9.9", "1.0.0", false), ("nightly", "1.0.0", false), ("v2.0", "1.0.0", false),
                              ("v2.0.0-beta", "1.0.0", false), ("v2.0.0", "?", false)] {
    expect(release(tag).isNewer(than: current), newer, "\(tag) after \(current)")
}
expect(release("v2.0.0").isTrusted, true, "page of the project")
for page in ["https://example.com/click-shift/releases/x", "https://github.com/other/click-shift/releases/x", "file:///tmp/x"] {
    expect(release("v2.0.0", page).isTrusted, false, page)
}

// MARK: texts

let texts = try JSONDecoder().decode([String: [String: String]].self, from: Data(contentsOf: URL(fileURLWithPath: "app/strings.json")))
let page = try String(contentsOfFile: "app/ui.html", encoding: .utf8)
for (language, values) in texts {
    expect(Set(values.keys), Set(texts["en"]!.keys), "\(language) has every text")
    for (key, value) in values {
        expect(value.isEmpty, false, "\(language) \(key)")
        for mark in ["{n}", "{key}"] { expect(value.contains(mark), texts["en"]![key]!.contains(mark), "\(language) \(key) \(mark)") }
    }
}
for action in actions { expect(texts["en"]![action] != nil, true, "name of \(action)") }
let used = try NSRegularExpression(pattern: #"(?:data-t="|\bt\(")(\w+)""#)
    .matches(in: page, range: NSRange(page.startIndex..., in: page)).map { String(page[Range($0.range(at: 1), in: page)!]) }
expect(used.count > 20, true, "texts of the page found")
for key in used where !key.hasSuffix("_") { expect(texts["en"]![key] != nil, true, "text \(key) of the page") }
expect(Texts.best(for: ["pt-BR", "de-AT", "fr"], among: ["en", "fr", "de"]), "de", "language of the Mac")
expect(Texts.best(for: ["ja-JP"], among: ["en", "fr"]), "en", "unknown language")

print(failures == 0 ? "OK, \(checks) checks" : "\(failures) of \(checks) checks failed")
exit(failures == 0 ? 0 : 1)
