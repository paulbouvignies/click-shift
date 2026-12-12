// Ride values above the other apps, styled like the MyWhoosh HUD.
//
// The overlay goes to the TV when one is connected, else to the Mac screen. It is
// hidden while MyWhoosh is in front on that same screen, and when no value arrives.
import AppKit

private extension NSColor {
    convenience init(hex: Int, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                  blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
}

private let dark = NSColor(hex: 0x1f2430)
private let zoneColors = [0xb2bbc6, 0x5bb8f5, 0x5fd38a, 0xffd23f, 0xff9a3d, 0xff6b6b].map { NSColor(hex: $0) }

private struct Cell {
    enum Kind { case speed, distance, time, grade, profile, heartRate, power, cadence, gear }
    let kind: Kind
    let symbol: String
    let unit: String
    let room: CGFloat  // width kept for the text, in font sizes
}

private let rideCells = [Cell(kind: .speed, symbol: "gauge.with.dots.needle.67percent", unit: "km/h", room: 3.1),
                         Cell(kind: .distance, symbol: "point.topleft.down.to.point.bottomright.curvepath.fill", unit: "km", room: 3.9),
                         Cell(kind: .time, symbol: "stopwatch.fill", unit: "", room: 3.8)]
private let climbCells = [Cell(kind: .grade, symbol: "mountain.2.fill", unit: "%", room: 3.2),
                          Cell(kind: .profile, symbol: "", unit: "", room: 8)]
private let effortCells = [Cell(kind: .heartRate, symbol: "heart.fill", unit: "", room: 2.1),
                           Cell(kind: .power, symbol: "bolt.circle.fill", unit: "", room: 4.6),
                           Cell(kind: .cadence, symbol: "arrow.trianglehead.2.clockwise.rotate.90", unit: "", room: 2.1)]
private let gearCells = [Cell(kind: .gear, symbol: "gearshape.fill", unit: "", room: 1.5)]

private extension NSColor {
    func mixed(with other: NSColor, _ part: CGFloat) -> NSColor {
        part <= 0 ? self : part >= 1 ? other : blended(withFraction: part, of: other) ?? other
    }
}

/// Progress of a short movement, fast at first and slow at the end.
private struct Motion {
    private var begin = Date.distantPast, duration = 0.1

    mutating func start(_ duration: Double, after delay: Double = 0) {
        self.duration = duration
        begin = Date(timeIntervalSinceNow: delay)
    }

    var isRunning: Bool { Date().timeIntervalSince(begin) < duration }
    var progress: CGFloat {
        let t = min(1, max(0, Date().timeIntervalSince(begin) / duration))
        return 1 - pow(1 - t, 3)
    }
}

/// One slanted bar with its cells.
private final class BarView: NSView {
    // in font sizes
    static let icon: CGFloat = 0.9, iconGap: CGFloat = 0.3, padding: CGFloat = 0.55

    let cells: [Cell]
    let size: CGFloat
    let onWhite: Bool
    let atBottom: Bool  // the wide side of the bar is the lower one
    var values = RideValues() { didSet { valuesChanged(from: oldValue) } }

    // Motion, only for what changes rarely: the gear and the power zone. Each one goes from 0 to 1.
    private var gearMotion = Motion(), zoneMotion = Motion(), light = Motion()
    private var oldGear: String?, oldZone: NSColor?
    private var frames: Timer?

    override var isFlipped: Bool { true }

    static func width(of cell: Cell, size: CGFloat) -> CGFloat {
        cell.kind == .profile ? cell.room * size : (cell.room + icon + iconGap + padding * 2) * size
    }

    init(cells: [Cell], height: CGFloat, size: CGFloat, onWhite: Bool, atBottom: Bool) {
        self.cells = cells
        self.size = size
        self.onWhite = onWhite
        self.atBottom = atBottom
        let width = cells.reduce(height * 0.56) { $0 + Self.width(of: $1, size: size) }
        super.init(frame: NSRect(x: 0, y: 0, width: width.rounded(.up), height: height))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func valuesChanged(from old: RideValues) {
        needsDisplay = true
        if cells.contains(where: { $0.kind == .gear }), let before = old.gear, let now = values.gear, before != now {
            oldGear = before
            gearMotion.start(0.28)
            light.start(0.35, after: 0.6)  // stays white for a moment, then fades
        }
        if cells.contains(where: { $0.kind == .power }), let before = Self.zone(old), let now = Self.zone(values), before != now {
            oldZone = zoneColors[before - 1]
            zoneMotion.start(0.4)
        }
        guard frames == nil, moving else { return }
        frames = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] timer in
            self?.needsDisplay = true
            if self?.moving != true {
                timer.invalidate()
                self?.frames = nil
            }
        }
    }

    private var moving: Bool { gearMotion.isRunning || zoneMotion.isRunning || light.isRunning }

    private static func zone(_ values: RideValues) -> Int? {
        Int(values.zone ?? "").flatMap { (1...6).contains($0) ? $0 : nil }
    }

    /// 1 right after a gear change, 0 the rest of the time.
    private var highlight: CGFloat { 1 - light.progress }
    // no fade for the text: halfway, it would have the colour of the bar
    private var ink: NSColor { onWhite || highlight > 0.5 ? dark : .white }

    private func styled(_ string: String, size: CGFloat, bold: Bool = false) -> NSAttributedString {
        let font = NSFont(name: bold ? "HudExtraBold" : "HudSemiBold", size: size) ?? .boldSystemFont(ofSize: size)
        return NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: ink])
    }

    private func shape() -> NSBezierPath {
        let w = bounds.width, h = bounds.height, slant = h * 0.28, radius = h * 0.16
        let corners = atBottom
            ? [NSPoint(x: slant, y: 0), NSPoint(x: w - slant, y: 0), NSPoint(x: w, y: h), NSPoint(x: 0, y: h)]
            : [NSPoint(x: 0, y: 0), NSPoint(x: w, y: 0), NSPoint(x: w - slant, y: h), NSPoint(x: slant, y: h)]
        let path = NSBezierPath()
        path.move(to: NSPoint(x: w / 2, y: 0))
        for index in 1...4 {
            path.appendArc(from: corners[index % 4], to: corners[(index + 1) % 4], radius: radius)
        }
        path.close()
        return path
    }

    override func draw(_ dirtyRect: NSRect) {
        (onWhite ? NSColor.white : dark.withAlphaComponent(0.88).mixed(with: .white, highlight)).setFill()
        shape().fill()
        var left = bounds.height * 0.28
        for cell in cells {
            let width = Self.width(of: cell, size: size)
            if cell.kind == .profile {
                drawProfile(from: left, to: left + width)
            } else {
                draw(cell, left: left, width: width)
            }
            left += width
        }
    }

    private func draw(_ cell: Cell, left: CGFloat, width: CGFloat) {
        let height = bounds.height
        let zone = cell.kind == .power ? Self.zone(values) : nil
        if let zone {
            let lean = height * 0.12
            let back = NSBezierPath()
            back.move(to: NSPoint(x: left + lean, y: 0))
            back.line(to: NSPoint(x: left + width + lean, y: 0))
            back.line(to: NSPoint(x: left + width - lean, y: height))
            back.line(to: NSPoint(x: left - lean, y: height))
            (oldZone ?? zoneColors[zone - 1]).mixed(with: zoneColors[zone - 1], zoneMotion.progress).setFill()
            back.fill()
        }

        drawSymbol(cell.symbol, in: NSRect(x: left + Self.padding * size, y: (height - Self.icon * size) / 2,
                                           width: Self.icon * size, height: Self.icon * size))

        let string = NSMutableAttributedString(attributedString: styled(value(of: cell.kind) ?? "–", size: size, bold: cell.kind == .power))
        if !cell.unit.isEmpty { string.append(styled(" " + cell.unit, size: size * 0.56)) }
        let x = left + (Self.padding + Self.icon + Self.iconGap) * size
        let y = (height - styled("0", size: size).size().height) / 2
        if cell.kind == .gear, gearMotion.isRunning, let oldGear, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // the new gear pushes the old one, upwards for a harder gear
            let way: CGFloat = (Int(values.gear ?? "") ?? 0) > (Int(oldGear) ?? 0) ? 1 : -1
            let moved = gearMotion.progress * height * way
            NSGraphicsContext.saveGraphicsState()
            shape().addClip()
            styled(oldGear, size: size).draw(at: NSPoint(x: x, y: y - moved))
            string.draw(at: NSPoint(x: x, y: y - moved + height * way))
            NSGraphicsContext.restoreGraphicsState()
        } else {
            string.draw(at: NSPoint(x: x, y: y))
        }
        if let zone {
            // 0.935: font ascent, puts the smaller text on the same baseline
            styled("Z\(zone)", size: size * 0.75, bold: true).draw(at: NSPoint(x: x + 2.85 * size, y: y + 0.935 * 0.25 * size))
        }
    }

    private func drawSymbol(_ name: String, in box: NSRect) {
        // the bolt is cut out of its disc in white, the other symbols have one colour
        let colors: [NSColor] = name == "bolt.circle.fill" ? [.white, ink] : [ink]
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
            .applying(.init(paletteColors: colors))
        // the cadence symbol does not exist before macOS 15
        let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
        guard let image = symbol?.withSymbolConfiguration(configuration) else { return }
        let scale = min(box.width / image.size.width, box.height / image.size.height)
        let fitted = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: NSRect(x: box.midX - fitted.width / 2, y: box.midY - fitted.height / 2,
                              width: fitted.width, height: fitted.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func value(of kind: Cell.Kind) -> String? {
        switch kind {
        case .speed: return values.speed
        case .distance: return values.distance
        case .time: return values.time
        case .grade: return values.grade == "-0" ? "0" : values.grade
        case .heartRate: return values.heartRate
        case .power: return values.power
        case .cadence: return values.cadence
        case .gear: return values.gear
        case .profile: return nil
        }
    }

    /// Elevation graph: behind the rider in grey, ahead in orange.
    private func drawProfile(from left: CGFloat, to right: CGFloat) {
        guard let profile = values.profile, profile.heights.count > 1 else { return }
        let top = bounds.height * 0.16, bottom = bounds.height * 0.86
        let last = profile.heights.count - 1
        func point(_ t: Double) -> NSPoint {  // t from 0 to 1
            let index = min(max(t, 0), 1) * Double(last)
            let i = min(Int(index), last - 1)
            let height = profile.heights[i] + (profile.heights[i + 1] - profile.heights[i]) * (index - Double(i))
            // keep some thickness at the lowest point
            return NSPoint(x: left + (right - left) * t, y: bottom - (bottom - top) * (0.12 + 0.88 * height / 100))
        }
        func fill(from start: Double, to end: Double, color: NSColor) {
            let path = NSBezierPath()
            path.move(to: NSPoint(x: point(start).x, y: bottom))
            path.line(to: point(start))
            for i in 0...last where Double(i) / Double(last) > start && Double(i) / Double(last) < end {
                path.line(to: point(Double(i) / Double(last)))
            }
            path.line(to: point(end))
            path.line(to: NSPoint(x: point(end).x, y: bottom))
            color.setFill()
            path.fill()
        }
        let position = min(max(profile.position, 0), 1)
        fill(from: 0, to: position, color: NSColor(hex: 0x8b94a3))
        fill(from: position, to: 1, color: NSColor(hex: 0xff8a4c))
        let width = (bottom - top) * 0.08
        NSColor(hex: 0xffd23f).setFill()
        NSRect(x: point(position).x - width / 2, y: top * 0.6, width: width, height: bottom - top * 0.6).fill()
    }
}

/// A click-through panel that also shows above full-screen apps.
private func floatingPanel(_ view: NSView, at origin: NSPoint) -> NSPanel {
    let panel = NSPanel(contentRect: NSRect(origin: origin, size: view.frame.size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.contentView = view
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.ignoresMouseEvents = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.level = .screenSaver
    panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    return panel
}

final class Overlay {
    private var bars: [(panel: NSPanel, view: BarView)] = []
    private var enabled = true
    private var values = RideValues()
    private var updatedAt = Date.distantPast
    private var shown = false
    private var toast: NSPanel?
    private var timer: Timer?

    init() {
        Self.registerFonts()
        build()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.build() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
    }

    private static func registerFonts() {
        for name in ["HudSemiBold", "HudExtraBold"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }

    // MARK: layout

    /// A TV is 16:9, the Mac screen is taller.
    private static func isTV(_ size: NSSize) -> Bool { size.width / size.height > 1.7 }

    private static func screen() -> NSScreen? {
        NSScreen.screens.first { isTV($0.frame.size) } ?? NSScreen.screens.first
    }

    /// Bars with the position of their top left corner, measured from the top left of the screen.
    private static func layout(for size: NSSize) -> [(view: BarView, x: CGFloat, y: CGFloat)] {
        func bar(_ cells: [Cell], _ height: CGFloat, _ font: CGFloat, white: Bool = false, bottom: Bool = false) -> BarView {
            BarView(cells: cells, height: height, size: font, onWhite: white, atBottom: bottom)
        }
        if isTV(size) {
            // big text, and a margin because some TVs cut the edges of the picture
            let margin = (size.height * 0.015).rounded(), height = (size.height * 0.072).rounded()
            let top = size.height * 0.052, low = size.height * 0.054, y = size.height - margin - height
            let ride = bar(rideCells, height, top), climb = bar(climbCells, height, top)
            let effort = bar(effortCells, height, low, white: true, bottom: true), gear = bar(gearCells, height, low, bottom: true)
            return [(ride, margin, margin), (climb, size.width - margin - climb.frame.width, margin),
                    (effort, (size.width - effort.frame.width) / 2, y), (gear, size.width - margin - gear.frame.width, y)]
        }
        // one bar on each side of the notch, the others in the black band under a 16:9 video;
        // smaller on a small screen, where the first bar would not fit next to the notch
        let middle = size.width / 2, notch: CGFloat = 98, edge: CGFloat = 6
        let natural = bar(rideCells, 46, 32).frame.width
        let scale = min(size.height / 982, (middle - notch - edge) / natural)
        let height = (46 * scale).rounded(.down), top = 32 * scale, low = 34 * scale, y = size.height - height - 2
        let ride = bar(rideCells, height, top), climb = bar(climbCells, height, top)
        let effort = bar(effortCells, height, low, white: true, bottom: true), gear = bar(gearCells, height, low, bottom: true)
        return [(ride, middle - notch - ride.frame.width, 0), (climb, middle + notch, 0),
                (effort, middle - effort.frame.width / 2, y), (gear, size.width - edge - gear.frame.width, y)]
    }

    /// Places of the bars, measured from the top left of the screen. Used by the tests.
    static func frames(for size: NSSize) -> [NSRect] {
        layout(for: size).map { NSRect(x: $0.x, y: $0.y, width: $0.view.frame.width, height: $0.view.frame.height) }
    }

    private func build() {
        bars.forEach { $0.panel.close() }
        bars = []
        shown = false
        guard let frame = Self.screen()?.frame else { return }
        bars = Self.layout(for: frame.size).map { item in
            let origin = NSPoint(x: frame.minX + item.x, y: frame.maxY - item.y - item.view.frame.height)
            // the bar slides inside its own panel, so it never shows up on a neighbouring screen
            let frame = NSView(frame: item.view.frame)
            frame.wantsLayer = true
            frame.layer?.masksToBounds = true
            frame.addSubview(item.view)
            return (floatingPanel(frame, at: origin), item.view)
        }
        show(values)
        refresh()
    }

    // MARK: updates

    func update(_ new: RideValues) {
        values = new
        updatedAt = Date()
        show(new)
        refresh()
    }

    private func show(_ values: RideValues) { bars.forEach { $0.view.values = values } }

    private var gameHidesOverlay: Bool {
        guard Game.isInFront, let screen = Self.screen() else { return false }
        return Game.screen == nil || Game.screen == screen
    }

    private func refresh() {
        let visible = enabled && Date().timeIntervalSince(updatedAt) < 5 && !gameHidesOverlay
        if visible != shown { slide(visible) }
    }

    /// The bars come from the nearest edge of the screen, and leave the same way.
    private func slide(_ visible: Bool) {
        shown = visible
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for (panel, view) in bars {
            let away = still ? 0 : view.frame.height * (view.atBottom ? -1 : 1)
            if visible {
                if !panel.isVisible {
                    view.setFrameOrigin(NSPoint(x: 0, y: away))
                    panel.alphaValue = 0
                }
                panel.orderFrontRegardless()
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = visible ? 0.45 : 0.25
                context.timingFunction = CAMediaTimingFunction(name: visible ? .easeOut : .easeIn)
                view.animator().setFrameOrigin(NSPoint(x: 0, y: visible ? 0 : away))
                panel.animator().alphaValue = visible ? 1 : 0
            } completionHandler: { [weak self] in
                if self?.shown == false { panel.orderOut(nil) }
            }
        }
    }

    func toggle() {
        enabled.toggle()
        refresh()
        // the overlay can be hidden for another reason, so always say what the button did
        showToast(text(!enabled ? "hud_off" : gameHidesOverlay ? "hud_elsewhere" : "hud_on"))
    }

    func showToast(_ message: String) {
        toast?.close()
        guard let frame = Self.screen()?.frame else { return }
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: max(22, frame.height * 0.028), weight: .semibold)
        label.textColor = .white
        label.sizeToFit()
        let box = NSView(frame: label.frame.insetBy(dx: -26, dy: -16))
        box.wantsLayer = true
        box.layer?.backgroundColor = dark.withAlphaComponent(0.92).cgColor
        box.layer?.cornerRadius = 14
        label.setFrameOrigin(NSPoint(x: 26, y: 16))
        box.addSubview(label)
        let panel = floatingPanel(box, at: NSPoint(x: frame.midX - box.frame.width / 2, y: frame.midY - box.frame.height / 2))
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        toast = panel
        func fade(to alpha: CGFloat, then: (() -> Void)? = nil) {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.18; panel.animator().alphaValue = alpha }, completionHandler: then)
        }
        fade(to: 1)
        // long enough to read the longer messages
        DispatchQueue.main.asyncAfter(deadline: .now() + max(1.5, Double(message.count) * 0.06)) { fade(to: 0) { panel.close() } }
    }

    // MARK: pictures for the documentation

    /// Draw the overlay for a screen size into a transparent PNG.
    static func picture(_ values: RideValues, size: NSSize) -> Data? {
        registerFonts()
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        for item in layout(for: size) {
            item.view.values = values
            NSGraphicsContext.saveGraphicsState()
            context.cgContext.saveGState()
            context.cgContext.translateBy(x: item.x, y: size.height - item.y)
            context.cgContext.scaleBy(x: 1, y: -1)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
            item.view.draw(item.view.bounds)
            context.cgContext.restoreGState()
            NSGraphicsContext.restoreGraphicsState()
        }
        return bitmap.representation(using: .png, properties: [:])
    }
}
