//  The intro's animations, drawn. Which screen gets which, the beats of each
//  loop and whether it runs or holds still are `IntroAnimation` and
//  `IntroArtPlayback` in Core/IntroAnimation.swift.
//
//  Every animation is one `Canvas` drawn from the time into its loop and
//  nothing else, so there is no state to keep, no timers, and any moment can
//  be drawn on its own (the still frame, a test's pinned frame, a picture
//  made by `ImageRenderer`). Running, a `TimelineView` redraws it thirty
//  times a second while the app is in front; the drawings are a few dozen
//  shapes each. They are laid out in a box 340 by 170 and scaled to the
//  slot, centred, so they look the same on a phone, a Mac sheet and a
//  television.
//
//  The "film" on the little screens is the app's own fish swimming across a
//  reef: no real film art anywhere. Colours that belong to the app's chrome
//  come from `Theme`, so they follow light and dark; the film, the posters
//  and the mock Home (which shows both light and dark itself) are fixed.

import SwiftUI

struct IntroAnimationView: View {
    let animation: IntroAnimation
    let playback: IntroArtPlayback
    /// The asset-catalog picture of the app icon the person has now (not
    /// used on a Mac, which draws its own application icon).
    var iconName: String = "IconPreview"

    @Environment(\.scenePhase) private var scenePhase
    @State private var began = Date()

    var body: some View {
        switch playback {
        case .still(let at):
            IntroAnimationFrame(animation: animation, time: at ?? animation.stillAt, iconName: iconName)
        case .running:
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: scenePhase != .active)) { context in
                IntroAnimationFrame(animation: animation, time: context.date.timeIntervalSince(began),
                                    iconName: iconName)
            }
        }
    }
}

/// One moment of one animation.
struct IntroAnimationFrame: View {
    let animation: IntroAnimation
    let time: Double
    var iconName: String = "IconPreview"

    static let design = CGSize(width: 340, height: 170)

    var body: some View {
        Canvas { gc, size in
            let d = Self.design
            let scale = min(size.height / d.height, size.width / d.width)
            guard scale > 0 else { return }
            var g = gc
            g.translateBy(x: (size.width - d.width * scale) / 2, y: (size.height - d.height * scale) / 2)
            g.scaleBy(x: scale, y: scale)
            let pen = IntroPen(g: g, animation: animation, time: animation.looped(time),
                               halfWidth: size.width / scale / 2, iconName: iconName)
            pen.draw()
        }
    }
}

// MARK: - Small maths

private func clamp(_ x: CGFloat, _ lo: CGFloat = 0, _ hi: CGFloat = 1) -> CGFloat { min(hi, max(lo, x)) }
private func ease(_ x: CGFloat) -> CGFloat {
    let c = clamp(x)
    return c * c * (3 - 2 * c)
}
private func frac(_ x: Double) -> Double { x - x.rounded(.down) }
private func lerp(_ a: CGFloat, _ b: CGFloat, _ k: CGFloat) -> CGFloat { a + (b - a) * k }
/// Lands, bounces a little, rests.
private func bounce(_ x: CGFloat) -> CGFloat {
    let t = clamp(x)
    let n: CGFloat = 7.5625, d: CGFloat = 2.75
    if t < 1 / d { return n * t * t }
    if t < 2 / d { let u = t - 1.5 / d; return n * u * u + 0.75 }
    if t < 2.5 / d { let u = t - 2.25 / d; return n * u * u + 0.9375 }
    let u = t - 2.625 / d
    return n * u * u + 0.984375
}

private func rgb(_ hex: UInt32, _ alpha: Double = 1) -> Color {
    Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
          blue: Double(hex & 0xFF) / 255, opacity: alpha)
}
/// A colour part way between two, for the mock Home's light and dark.
private func mix(_ a: UInt32, _ b: UInt32, _ k: CGFloat) -> Color {
    func part(_ shift: UInt32) -> Double {
        let x = Double((a >> shift) & 0xFF), y = Double((b >> shift) & 0xFF)
        return (x + (y - x) * Double(clamp(k))) / 255
    }
    return Color(red: part(16), green: part(8), blue: part(0))
}

// MARK: - The pen

/// What a drawing has to hand: the canvas (already in the 340 by 170 box),
/// the time into the loop, and the pieces every scene shares.
private struct IntroPen {
    let g: GraphicsContext
    let animation: IntroAnimation
    let time: Double
    /// Half the slot's width in the box's units: how far off-centre the edge is.
    let halfWidth: CGFloat
    let iconName: String

    func p(_ beat: String) -> CGFloat { CGFloat(animation.progress(of: beat, at: time)) }
    func e(_ beat: String) -> CGFloat { ease(p(beat)) }
    func on(_ beat: String) -> Bool { animation.moment(at: time).beat == beat }

    func draw() {
        switch animation {
        case .fishWelcome: fishWelcome()
        case .qualityBuffering: qualityBuffering()
        case .qualityHandOver: qualityHandOver()
        case .downloadOffline: downloadOffline()
        case .downloadConverted: downloadConverted()
        case .languages: languages()
        case .appearance: appearance()
        case .channelSurfing: channelSurfing()
        case .seerrRequest: seerrRequest()
        case .audioSync: audioSync()
        case .syncWhy: syncWhy()
        case .syncSetUp: syncSetUp()
        case .syncRun: syncRun()
        case .syncResult: syncResult()
        case .syncWarning: syncWarning()
        }
    }

    // MARK: Pieces

    func rr(_ rect: CGRect, _ radius: CGFloat) -> Path {
        Path(roundedRect: rect, cornerRadius: min(radius, min(rect.width, rect.height) / 2), style: .continuous)
    }

    func circle(_ c: CGPoint, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    }

    func text(_ string: String, at point: CGPoint, size: CGFloat, weight: Font.Weight = .regular,
              color: Color, anchor: UnitPoint = .center, opacity: CGFloat = 1, in context: GraphicsContext? = nil) {
        guard opacity > 0.01 else { return }
        var c = context ?? g
        c.opacity *= Double(clamp(opacity))
        c.draw(Text(string).font(.system(size: size, weight: weight)).foregroundStyle(color), at: point, anchor: anchor)
    }

    func symbol(_ name: String, at point: CGPoint, size: CGFloat, weight: Font.Weight = .semibold,
                color: Color, opacity: CGFloat = 1, turn: Double = 0, scale: CGFloat = 1,
                in context: GraphicsContext? = nil) {
        guard opacity > 0.01 else { return }
        var c = context ?? g
        c.opacity *= Double(clamp(opacity))
        c.translateBy(x: point.x, y: point.y)
        if turn != 0 { c.rotate(by: .radians(turn)) }
        if scale != 1 { c.scaleBy(x: scale, y: scale) }
        c.draw(Text(Image(systemName: name)).font(.system(size: size, weight: weight)).foregroundStyle(color),
               at: .zero, anchor: .center)
    }

    func caption(_ string: String, at point: CGPoint, anchor: UnitPoint = .center, opacity: CGFloat = 1) {
        text(string, at: point, size: 9, weight: .medium, color: Theme.textDim, anchor: anchor, opacity: opacity)
    }

    /// A pill with words in it, and a symbol before them if given.
    func pill(_ string: String, symbol name: String? = nil, in rect: CGRect, fill: Color, ink: Color,
              opacity: CGFloat = 1) {
        guard opacity > 0.01 else { return }
        var c = g
        c.opacity *= Double(clamp(opacity))
        c.fill(rr(rect, rect.height / 2), with: .color(fill))
        if let name {
            symbol(name, at: CGPoint(x: rect.minX + 13, y: rect.midY), size: 9.5, color: ink, in: c)
            text(string, at: CGPoint(x: rect.midX + 7, y: rect.midY), size: 9.5, weight: .semibold, color: ink, in: c)
        } else {
            text(string, at: CGPoint(x: rect.midX, y: rect.midY), size: 10, weight: .semibold, color: ink, in: c)
        }
    }

    /// The ring a finger leaves.
    func tap(at point: CGPoint, progress: CGFloat) {
        guard progress > 0, progress < 1 else { return }
        let r = lerp(6, 22, ease(progress))
        var c = g
        c.opacity *= Double(1 - progress)
        c.fill(circle(point, r), with: .color(Theme.text.opacity(0.22)))
        c.stroke(circle(point, r), with: .color(Theme.text.opacity(0.5)), lineWidth: 1.2)
    }

    func spinner(at c: CGPoint, radius: CGFloat, opacity: CGFloat) {
        guard opacity > 0.01 else { return }
        var l = g
        l.opacity *= Double(clamp(opacity))
        l.stroke(circle(c, radius), with: .color(.white.opacity(0.25)), lineWidth: 3)
        var arc = Path()
        let start = time * 400
        arc.addArc(center: c, radius: radius, startAngle: .degrees(start), endAngle: .degrees(start + 100), clockwise: false)
        l.stroke(arc, with: .color(.white), style: StrokeStyle(lineWidth: 3, lineCap: .round))
    }

    /// Four signal bars, `level` of them lit (0 to 4, part bars allowed).
    func meter(centre: CGPoint, level: CGFloat) {
        let color = level < 2.3 ? Theme.warn : Theme.ok
        for i in 0..<4 {
            let h = CGFloat(10 + i * 8)
            let rect = CGRect(x: centre.x - 26 + CGFloat(i) * 14, y: centre.y + 17 - h, width: 10, height: h)
            g.fill(rr(rect, 3), with: .color(Theme.textDim.opacity(0.25)))
            let lit = clamp(level - CGFloat(i))
            if lit > 0.01 { g.fill(rr(rect, 3), with: .color(color.opacity(Double(lit)))) }
        }
    }

    /// The quality label, sliding from one value to the other as `k` goes 0 to 1.
    func quality(_ high: String, _ low: String, centre: CGPoint, k: CGFloat) {
        let rect = CGRect(x: centre.x - 30, y: centre.y - 12, width: 60, height: 24)
        g.fill(rr(rect, 12), with: .color(Theme.raised))
        g.stroke(rr(rect, 12), with: .color(Theme.border), lineWidth: 0.8)
        var c = g
        c.clip(to: rr(rect, 12))
        text(high, at: CGPoint(x: centre.x, y: centre.y - 14 * k), size: 12, weight: .bold, color: Theme.text,
             opacity: 1 - k, in: c)
        text(low, at: CGPoint(x: centre.x, y: centre.y + 14 * (1 - k)), size: 12, weight: .bold, color: Theme.warn,
             opacity: k, in: c)
    }

    /// One of the splash's fish, centred on a point.
    func fish(_ kind: SplashFish.Kind, centre: CGPoint, length: CGFloat, facesLeft: Bool, wag: Double,
              paddle: Double = 0, tilt: Double = 0, opacity: CGFloat = 1, in context: GraphicsContext? = nil) {
        guard opacity > 0.01 else { return }
        var c = context ?? g
        c.opacity *= Double(clamp(opacity))
        c.translateBy(x: centre.x, y: centre.y)
        if facesLeft { c.scaleBy(x: -1, y: 1) }
        if tilt != 0 { c.rotate(by: .radians(tilt)) }
        let size = CGSize(width: length, height: length * kind.aspect)
        c.translateBy(x: -size.width / 2, y: -size.height / 2)
        FishDrawing(look: kind.look, wag: wag, paddle: paddle).draw(in: &c, size: size)
    }

    /// The film on a little screen: everything in it comes round again as
    /// `phase` passes each whole number, so a loop can end where it began.
    /// `soft` blurs it (a lower quality); `dim` darkens it.
    func film(_ rect: CGRect, phase: Double, picture: IntroChannel.Picture = .reef, corner: CGFloat = 7,
              soft: CGFloat = 0, dim: CGFloat = 0, opacity: CGFloat = 1, in context: GraphicsContext? = nil) {
        guard opacity > 0.01 else { return }
        var outer = context ?? g
        outer.opacity *= Double(clamp(opacity))
        outer.clip(to: rr(rect, corner))
        outer.drawLayer { l in
            if soft > 0.05 { l.addFilter(.blur(radius: soft)) }
            // Past the edges, so a blur has something to pull in.
            let r = rect.insetBy(dx: -4, dy: -4)
            let w = rect.width, h = rect.height
            let turn = 2 * Double.pi * phase
            switch picture {
            case .reef:
                l.fill(Path(r), with: .linearGradient(Gradient(colors: [rgb(0x0B3C6E), rgb(0x0E7C86)]),
                                                      startPoint: CGPoint(x: r.midX, y: r.minY), endPoint: CGPoint(x: r.midX, y: r.maxY)))
                var shaft = Path()
                shaft.move(to: CGPoint(x: rect.minX + w * 0.20, y: rect.minY))
                shaft.addLine(to: CGPoint(x: rect.minX + w * 0.36, y: rect.minY))
                shaft.addLine(to: CGPoint(x: rect.minX + w * 0.22, y: rect.maxY))
                shaft.addLine(to: CGPoint(x: rect.minX + w * 0.02, y: rect.maxY))
                shaft.closeSubpath()
                l.fill(shaft, with: .color(.white.opacity(0.07)))
                l.fill(shaft.applying(CGAffineTransform(translationX: w * 0.42, y: 0)), with: .color(.white.opacity(0.05)))
                l.fill(Path(ellipseIn: CGRect(x: rect.minX - w * 0.2, y: rect.maxY - h * 0.16, width: w * 0.9, height: h * 0.4)),
                       with: .color(rgb(0xE8C98A, 0.9)))
                l.fill(Path(ellipseIn: CGRect(x: rect.minX + w * 0.5, y: rect.maxY - h * 0.11, width: w * 0.8, height: h * 0.34)),
                       with: .color(rgb(0xD9B36C, 0.9)))
                for (i, fx) in [0.18, 0.55, 0.83].enumerated() {
                    let rise = frac(phase * 2 + Double(i) * 0.37)
                    let c = CGPoint(x: rect.minX + w * fx + CGFloat(sin(turn * 2 + Double(i))) * 2,
                                    y: rect.maxY - CGFloat(rise) * h * 1.1)
                    l.stroke(circle(c, h * 0.028 + CGFloat(i)), with: .color(.white.opacity(0.55)), lineWidth: 0.8)
                }
                let length = w * 0.30
                let x = rect.minX - length / 2 + (w + length) * CGFloat(frac(phase))
                let y = rect.midY - h * 0.04 + CGFloat(sin(turn * 2)) * h * 0.06
                fish(.clown, centre: CGPoint(x: x, y: y), length: length, facesLeft: false,
                     wag: sin(turn * 12) * 0.4, paddle: sin(turn * 8), in: l)
            case .sunset:
                l.fill(Path(r), with: .linearGradient(Gradient(colors: [rgb(0x3B1F5E), rgb(0xC2416B), rgb(0xFDB55B)]),
                                                      startPoint: CGPoint(x: r.midX, y: r.minY), endPoint: CGPoint(x: r.midX, y: r.maxY)))
                let sun = CGPoint(x: rect.minX + w * 0.64, y: rect.minY + h * 0.56 + CGFloat(sin(turn)) * h * 0.04)
                l.fill(circle(sun, h * 0.2), with: .color(rgb(0xFFE08A)))
                l.fill(Path(ellipseIn: CGRect(x: rect.minX - w * 0.3, y: rect.maxY - h * 0.3, width: w * 0.95, height: h * 0.7)),
                       with: .color(rgb(0x2A1840)))
                l.fill(Path(ellipseIn: CGRect(x: rect.minX + w * 0.4, y: rect.maxY - h * 0.22, width: w * 0.9, height: h * 0.6)),
                       with: .color(rgb(0x1F1233)))
                for i in 0..<2 {
                    let bx = rect.minX + w * CGFloat(frac(phase + Double(i) * 0.3)) * 1.2 - w * 0.1
                    let by = rect.minY + h * (0.22 + 0.1 * CGFloat(i))
                    let flap = CGFloat(sin(turn * 6 + Double(i))) * h * 0.03
                    var bird = Path()
                    bird.move(to: CGPoint(x: bx - w * 0.04, y: by - flap))
                    bird.addQuadCurve(to: CGPoint(x: bx, y: by), control: CGPoint(x: bx - w * 0.02, y: by - h * 0.04))
                    bird.addQuadCurve(to: CGPoint(x: bx + w * 0.04, y: by - flap), control: CGPoint(x: bx + w * 0.02, y: by - h * 0.04))
                    l.stroke(bird, with: .color(rgb(0x1F1233)), lineWidth: 1.2)
                }
            case .match:
                l.fill(Path(r), with: .color(rgb(0x2E8B4E)))
                for i in stride(from: 0, to: 6, by: 2) {
                    l.fill(Path(CGRect(x: rect.minX + w * CGFloat(i) / 6, y: r.minY, width: w / 6, height: r.height)),
                           with: .color(.white.opacity(0.07)))
                }
                var lines = Path()
                lines.move(to: CGPoint(x: rect.midX, y: rect.minY))
                lines.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
                lines.addPath(circle(CGPoint(x: rect.midX, y: rect.midY), h * 0.2))
                l.stroke(lines, with: .color(.white.opacity(0.75)), lineWidth: 1.2)
                let bx = rect.minX + w * CGFloat(0.5 + 0.38 * sin(turn))
                let by = rect.maxY - h * 0.2 - CGFloat(abs(sin(turn * 3))) * h * 0.45
                l.fill(Path(ellipseIn: CGRect(x: bx - h * 0.09, y: rect.maxY - h * 0.15, width: h * 0.18, height: h * 0.05)),
                       with: .color(.black.opacity(0.25)))
                l.fill(circle(CGPoint(x: bx, y: by), h * 0.075), with: .color(.white))
            case .weather:
                l.fill(Path(r), with: .linearGradient(Gradient(colors: [rgb(0x3F78E0), rgb(0xA7C7FF)]),
                                                      startPoint: CGPoint(x: r.midX, y: r.minY), endPoint: CGPoint(x: r.midX, y: r.maxY)))
                l.fill(circle(CGPoint(x: rect.minX + w * 0.24, y: rect.minY + h * 0.32), h * 0.17), with: .color(rgb(0xFFD84D)))
                for i in 0..<2 {
                    let cx = rect.minX - w * 0.2 + w * 1.4 * CGFloat(frac(phase + Double(i) * 0.5))
                    let cy = rect.minY + h * (0.42 + 0.26 * CGFloat(i))
                    let s = h * (0.13 + 0.03 * CGFloat(i))
                    var cloud = Path()
                    cloud.addPath(circle(CGPoint(x: cx - s, y: cy), s))
                    cloud.addPath(circle(CGPoint(x: cx, y: cy - s * 0.6), s * 1.2))
                    cloud.addPath(circle(CGPoint(x: cx + s * 1.1, y: cy), s))
                    cloud.addPath(rr(CGRect(x: cx - s * 2, y: cy, width: s * 4.1, height: s), s / 2))
                    l.fill(cloud, with: .color(.white.opacity(0.95)))
                }
            }
            if dim > 0.01 { l.fill(Path(r), with: .color(.black.opacity(Double(dim)))) }
        }
    }

    /// A plain poster: a colour wash and one simple shape. No real film art.
    func poster(_ rect: CGRect, style: Int, opacity: CGFloat = 1, in context: GraphicsContext? = nil) {
        guard opacity > 0.01 else { return }
        let pairs: [(UInt32, UInt32)] = [(0xF97316, 0xFACC15), (0x7C3AED, 0xEC4899), (0x059669, 0xA3E635),
                                         (0xDC2626, 0xFB923C), (0x0891B2, 0x67E8F9), (0x1E3A8A, 0x0EA5E9)]
        let pair = pairs[((style % pairs.count) + pairs.count) % pairs.count]
        var c = context ?? g
        c.opacity *= Double(clamp(opacity))
        let shape = rr(rect, 5)
        c.fill(shape, with: .linearGradient(Gradient(colors: [rgb(pair.0), rgb(pair.1)]),
                                            startPoint: CGPoint(x: rect.minX, y: rect.minY), endPoint: CGPoint(x: rect.maxX, y: rect.maxY)))
        var inner = c
        inner.clip(to: shape)
        let w = rect.width, h = rect.height
        switch ((style % 6) + 6) % 6 {
        case 0: inner.fill(circle(CGPoint(x: rect.midX, y: rect.minY + h * 0.4), w * 0.24), with: .color(.white.opacity(0.75)))
        case 1:
            var tri = Path()
            tri.move(to: CGPoint(x: rect.midX, y: rect.minY + h * 0.22))
            tri.addLine(to: CGPoint(x: rect.minX + w * 0.2, y: rect.minY + h * 0.62))
            tri.addLine(to: CGPoint(x: rect.maxX - w * 0.2, y: rect.minY + h * 0.62))
            tri.closeSubpath()
            inner.fill(tri, with: .color(.white.opacity(0.7)))
        case 2:
            inner.fill(Path(ellipseIn: CGRect(x: rect.minX - w * 0.2, y: rect.minY + h * 0.55, width: w * 1.0, height: h * 0.7)),
                       with: .color(.white.opacity(0.35)))
            inner.fill(Path(ellipseIn: CGRect(x: rect.minX + w * 0.3, y: rect.minY + h * 0.65, width: w * 1.0, height: h * 0.7)),
                       with: .color(.white.opacity(0.3)))
        case 3: inner.fill(rr(CGRect(x: rect.minX + w * 0.28, y: rect.minY + h * 0.2, width: w * 0.44, height: h * 0.44), 3),
                           with: .color(.white.opacity(0.7)))
        case 4:
            inner.stroke(circle(CGPoint(x: rect.midX, y: rect.minY + h * 0.42), w * 0.22), with: .color(.white.opacity(0.8)), lineWidth: 2.5)
        default:
            // The film asked for in the Seerr story: waves.
            for i in 0..<3 {
                var wave = Path()
                let y = rect.minY + h * (0.4 + 0.16 * CGFloat(i))
                wave.move(to: CGPoint(x: rect.minX - 2, y: y))
                wave.addCurve(to: CGPoint(x: rect.maxX + 2, y: y), control1: CGPoint(x: rect.minX + w * 0.3, y: y - h * 0.12),
                              control2: CGPoint(x: rect.minX + w * 0.7, y: y + h * 0.12))
                inner.stroke(wave, with: .color(.white.opacity(0.75 - 0.2 * Double(i))), lineWidth: 2)
            }
        }
        inner.fill(rr(CGRect(x: rect.minX + w * 0.16, y: rect.maxY - h * 0.17, width: w * 0.68, height: h * 0.06), 2),
                   with: .color(.white.opacity(0.7)))
    }

    /// The app icon picture, in a square, with its shadow.
    func icon(_ name: String, centre: CGPoint, size: CGFloat, squeeze: CGFloat = 1, opacity: CGFloat = 1) {
        // The catalog's icon pictures are made for iPhone, iPad and Apple TV
        // only; a Mac has its application icon to hand.
        #if os(macOS)
        let picture = Image(nsImage: NSApplication.shared.applicationIconImage)
        #else
        let picture = Image(name)
        #endif
        guard opacity > 0.01, squeeze > 0.01 else { return }
        var c = g
        c.opacity *= Double(clamp(opacity))
        c.translateBy(x: centre.x, y: centre.y)
        c.scaleBy(x: squeeze, y: 1)
        c.drawLayer { l in
            l.addFilter(.shadow(color: .black.opacity(0.25), radius: size * 0.07, y: size * 0.04))
            l.draw(picture, in: CGRect(x: -size / 2, y: -size / 2, width: size, height: size))
        }
    }

    /// A little screen with a frame round it.
    func bezel(_ rect: CGRect, corner: CGFloat = 9) {
        g.fill(rr(rect.insetBy(dx: -3, dy: -3), corner + 2), with: .color(rgb(0x15151D)))
    }

    /// How far a film has got, under its screen.
    func scrubber(from x0: CGFloat, to x1: CGFloat, y: CGFloat, done: CGFloat) {
        g.fill(rr(CGRect(x: x0, y: y - 2, width: x1 - x0, height: 4), 2), with: .color(Theme.textDim.opacity(0.3)))
        let x = lerp(x0, x1, clamp(done))
        g.fill(rr(CGRect(x: x0, y: y - 2, width: max(4, x - x0), height: 4), 2), with: .color(Theme.accent))
        g.fill(circle(CGPoint(x: x, y: y), 4), with: .color(Theme.accent))
    }

    // MARK: - 1. Fish welcome

    private struct Swimmer {
        let kind: SplashFish.Kind
        /// Where it settles, in icon widths from the icon's centre.
        let x: CGFloat, y: CGFloat
        let length: CGFloat
        let left: Bool
        let behind: Bool
    }

    private static let swimmers: [Swimmer] = [
        Swimmer(kind: .angel, x: -1.30, y: -0.42, length: 0.66, left: false, behind: false),
        Swimmer(kind: .clown, x: 1.28, y: -0.50, length: 0.50, left: true, behind: false),
        Swimmer(kind: .tetra, x: 0.42, y: -0.86, length: 0.34, left: false, behind: true),
        Swimmer(kind: .clown, x: -1.02, y: 0.60, length: 0.42, left: false, behind: false),
        Swimmer(kind: .tetra, x: 1.10, y: 0.52, length: 0.46, left: true, behind: true),
    ]

    func fishWelcome() {
        let centre = CGPoint(x: 170, y: 84)
        let iconSize: CGFloat = 70
        // Bubbles, rising for ever; each period divides the loop.
        let loop = animation.length
        for (i, b) in [(0.10, 3.0, 4.0), (0.27, 4.5, 2.5), (0.71, 2.25, 3.0), (0.90, 4.5, 4.5), (0.55, 3.0, 2.0)].enumerated() {
            let rise = frac(time / b.1 + Double(i) * 0.31)
            let x = 170 + CGFloat(b.0 - 0.5) * halfWidth * 1.7 + CGFloat(sin(time * 2 * .pi / loop * Double(i + 2))) * 3
            let c = CGPoint(x: x, y: 180 - CGFloat(rise) * 200)
            g.fill(circle(c, CGFloat(b.2)), with: .color(Wordmark.bubbleColor.opacity(0.18)))
            g.stroke(circle(c, CGFloat(b.2)), with: .color(Wordmark.bubbleColor.opacity(0.8)), lineWidth: 1)
        }
        let far = halfWidth + 60
        func swim(_ s: Swimmer, _ i: Int) {
            // Each comes in a moment after the one before, and leaves the same way.
            let lag = CGFloat(i) * 0.09
            let arrive = ease(clamp((p("swimIn") - lag) / (1 - 0.36)))
            let leave = ease(clamp((p("swimOff") - lag) / (1 - 0.36)))
            let dir: CGFloat = s.left ? -1 : 1
            let moving = 1 - arrive + leave
            let phase = Double(i) * 1.7
            let turn = 2 * Double.pi * time / loop
            var x = centre.x + s.x * iconSize - dir * far * (1 - arrive) * (1 - arrive) + dir * far * leave * leave
            var y = centre.y + s.y * iconSize
            x += CGFloat(cos(turn * 2 + phase)) * 4 * (1 - moving)
            y += CGFloat(sin(turn * 3 + phase)) * 3
            let beat = 0.22 + 0.3 * Double(clamp(moving))
            fish(s.kind, centre: CGPoint(x: x, y: y), length: s.length * iconSize, facesLeft: s.left,
                 wag: sin(turn * 22 + phase) * beat, paddle: sin(turn * 14 + phase),
                 tilt: Double(sin(turn * 3 + phase + 1.2)) * 0.06)
        }
        for (i, s) in Self.swimmers.enumerated() where s.behind { swim(s, i) }
        icon(iconName, centre: centre, size: iconSize)
        for (i, s) in Self.swimmers.enumerated() where !s.behind { swim(s, i) }
    }

    // MARK: - 2. Streaming quality, basic: it buffers, then steps down

    private static let screen = CGRect(x: 22, y: 20, width: 200, height: 112)

    func qualityBuffering() {
        let rect = Self.screen
        let recover = e("recover")
        let level = 4 - 3 * e("slowing") + 3 * recover
        let low = e("stepDown") - recover
        let clock = IntroClock.bufferingFilm(at: time)
        let stalled = clamp(p("buffering") * 8) * (1 - e("stepDown"))

        bezel(rect)
        film(rect, phase: clock / 3.25 + 0.5, soft: 1.6 * low, dim: 0.45 * stalled)
        spinner(at: CGPoint(x: rect.midX, y: rect.midY), radius: 13, opacity: stalled)
        scrubber(from: rect.minX, to: rect.maxX, y: 148, done: 0.12 + 0.8 * CGFloat(clock / 6.5))

        caption("Connection", at: CGPoint(x: 282, y: 26))
        meter(centre: CGPoint(x: 282, y: 54), level: level)
        caption("Quality", at: CGPoint(x: 282, y: 98))
        quality("1080p", "480p", centre: CGPoint(x: 282, y: 120), k: low)
    }

    // MARK: - 3. Streaming quality, advanced: the hand-over

    func qualityHandOver() {
        let front = CGRect(x: 16, y: 36, width: 190, height: 106)
        let recover = e("recover")
        let level = 4 - 3 * e("slowing") + 3 * recover
        let hand = e("handOver")
        let low = hand - recover
        let phase = IntroClock.handOverFilm(at: time) / 2.5 + 0.15
        let slideIn = ease(clamp(p("preparing") / 0.3))
        let made = clamp((p("preparing") - 0.25) / 0.7)

        // The clip being made, behind and to one side, until it takes over.
        let offset = CGSize(width: lerp(24 + (1 - slideIn) * 170, 0, hand), height: lerp(-18, 0, hand))
        let back = front.offsetBy(dx: offset.width, dy: offset.height)
        func newClip(opacity: CGFloat) {
            guard opacity > 0.01 else { return }
            var c = g
            c.opacity *= Double(clamp(opacity))
            c.fill(rr(back.insetBy(dx: -3, dy: -3), 11), with: .color(rgb(0x15151D)))
            c.fill(rr(back, 7), with: .color(rgb(0x2A2A3A)))
            // Stripes where it isn't made yet, the picture where it is.
            var stripes = c
            stripes.clip(to: rr(back, 7))
            var hatch = Path()
            for x in stride(from: back.minX - back.height, to: back.maxX, by: 9) {
                hatch.move(to: CGPoint(x: x, y: back.maxY))
                hatch.addLine(to: CGPoint(x: x + back.height, y: back.minY))
            }
            stripes.stroke(hatch, with: .color(.white.opacity(0.10)), lineWidth: 3)
            var done = c
            done.clip(to: Path(CGRect(x: back.minX, y: back.minY - 4, width: back.width * made, height: back.height + 8)))
            film(back, phase: phase, soft: 1.3 * (1 - recover), in: done)
            let tag = (1 - hand) * slideIn
            symbol("gearshape.fill", at: CGPoint(x: back.maxX - 52, y: back.minY + 8.5), size: 9, color: .white,
                   opacity: tag * (1 - made) * 0.9, turn: time * 3, in: c)
            text("720p", at: CGPoint(x: back.maxX - 8, y: back.minY + 8.5), size: 9, weight: .bold, color: .white,
                 anchor: .trailing, opacity: tag, in: c)
        }

        let present = on("preparing") || on("handOver")
        if present, hand <= 0 { newClip(opacity: slideIn) }
        if hand < 1, !on("playingNew"), !on("recover") {
            bezel(front)
            film(front, phase: phase)
        }
        if hand > 0 { newClip(opacity: on("handOver") ? clamp(hand * 1.6) : 1) }
        scrubber(from: front.minX, to: front.maxX, y: 156, done: 0.1 + 0.8 * CGFloat(time / animation.length))

        caption("Connection", at: CGPoint(x: 284, y: 26))
        meter(centre: CGPoint(x: 284, y: 54), level: level)
        caption("Quality", at: CGPoint(x: 284, y: 98))
        quality("1080p", "720p", centre: CGPoint(x: 284, y: 120), k: low)
    }

    // MARK: - 4. Downloads, basic: download, aeroplane mode, still plays

    func downloadOffline() {
        let rect = Self.screen.offsetBy(dx: 0, dy: 8)
        let reset = e("reset")
        let playing = p("playing")
        let done = clamp(p("done") * 3) * (1 - reset)
        let flying = e("aeroplane") * (1 - reset)
        let phase = 0.3 + Double(playing)

        bezel(rect)
        film(rect, phase: phase, dim: 0.25 * (1 - clamp(playing * 8) + reset))
        // Waiting to be played, until it is.
        let waiting = 1 - clamp(playing * 8) + reset
        if waiting > 0.01 {
            var c = g
            c.opacity *= Double(clamp(waiting))
            c.fill(circle(CGPoint(x: rect.midX, y: rect.midY), 16), with: .color(.black.opacity(0.45)))
            symbol("play.fill", at: CGPoint(x: rect.midX + 1.5, y: rect.midY), size: 14, color: .white, in: c)
        }
        scrubber(from: rect.minX, to: rect.maxX, y: 156, done: 0.1 + 0.8 * playing * (1 - reset))

        // The download button and its ring.
        let button = CGPoint(x: 282, y: 50)
        let ring = p("downloading")
        g.stroke(circle(button, 20), with: .color(Theme.textDim.opacity(0.3)), lineWidth: 3)
        if ring > 0, done < 1 {
            var arc = Path()
            arc.addArc(center: button, radius: 20, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * Double(ring)), clockwise: false)
            g.stroke(arc, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
        symbol("arrow.down", at: button, size: 16, weight: .bold, color: Theme.accent, opacity: 1 - done)
        if done > 0.01 {
            var c = g
            c.opacity *= Double(done)
            c.fill(circle(button, 21.5 * lerp(0.8, 1, done)), with: .color(Theme.accent))
            symbol("checkmark", at: button, size: 16, weight: .bold, color: .white, in: c)
        }
        tap(at: button, progress: p("tap") < 1 ? p("tap") : 0)
        caption("Download", at: CGPoint(x: 282, y: 82), opacity: 1 - done)
        caption("Downloaded", at: CGPoint(x: 282, y: 82), opacity: done)

        // Wi-Fi, then aeroplane mode.
        let status = CGPoint(x: 282, y: 122)
        symbol("wifi", at: status, size: 17, color: Theme.textDim, opacity: 1 - flying)
        if flying > 0.01 {
            var c = g
            c.opacity *= Double(flying)
            let s = 30 * lerp(0.6, 1, flying)
            c.fill(rr(CGRect(x: status.x - s / 2, y: status.y - s / 2, width: s, height: s), 8), with: .color(rgb(0xFF9500)))
            symbol("airplane", at: status, size: 15, color: .white, in: c)
        }
        caption("Airplane mode", at: CGPoint(x: 282, y: 150), opacity: flying)
    }

    // MARK: - 5. Downloads, advanced: original or converted

    func downloadConverted() {
        let reset = e("reset")
        let landed = clamp(p("landed") * 4)
        let start: CGFloat = 82, end: CGFloat = 287
        func lane(_ y: CGFloat, name: String, size: String, fill: CGFloat, block: CGSize, x: CGFloat) {
            caption(name, at: CGPoint(x: 14, y: y - 27), anchor: .leading)
            symbol("server.rack", at: CGPoint(x: 34, y: y), size: 20, weight: .regular, color: Theme.textDim)
            var wire = Path()
            wire.move(to: CGPoint(x: 56, y: y))
            wire.addLine(to: CGPoint(x: 242, y: y))
            g.stroke(wire, with: .color(Theme.textDim.opacity(0.35)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [2, 5]))
            // The room on this device, and how much of it the file takes.
            let room = CGRect(x: 248, y: y - 17, width: 78, height: 34)
            g.fill(rr(room, 8), with: .color(Theme.raised))
            let taken = landed * (1 - reset)
            if taken > 0.01 {
                let bar = CGRect(x: room.minX + 4, y: room.minY + 4, width: (room.width - 8) * fill * lerp(0.6, 1, taken), height: room.height - 8)
                film(bar, phase: 0.42, corner: 5, opacity: taken)
            }
            g.stroke(rr(room, 8), with: .color(Theme.border), lineWidth: 1)
            caption("On this device", at: CGPoint(x: room.maxX, y: y - 27), anchor: .trailing, opacity: 1 - taken)
            text(size, at: CGPoint(x: room.maxX, y: y - 27), size: 10, weight: .bold, color: Theme.text, anchor: .trailing, opacity: taken)
            // The file on its way.
            let shown = on("reset") ? reset : 1 - landed
            let at = on("reset") ? start : x
            film(CGRect(x: at - block.width / 2, y: y - block.height / 2, width: block.width, height: block.height),
                 phase: 0.42, corner: 4, opacity: shown)
        }

        // The original leaves at once and is the same size all the way.
        let whole = (p("squeeze") + p("travel")) / 2
        lane(50, name: "Original", size: "8 GB", fill: 1.0, block: CGSize(width: 46, height: 30), x: lerp(start, end, ease(whole)))

        // The converted one is squeezed at the server first, then sent.
        let squeeze = on("reset") ? 0 : e("squeeze")
        let small = CGSize(width: lerp(46, 20, squeeze), height: lerp(30, 14, squeeze))
        lane(124, name: "Transcoded", size: "2 GB", fill: 0.28, block: small, x: lerp(start, end, e("travel")))
        let working = on("squeeze") ? sin(.pi * Double(p("squeeze"))) : 0
        symbol("gearshape.fill", at: CGPoint(x: start, y: 124 - 26), size: 12, color: Theme.accent,
               opacity: CGFloat(min(1, working * 3)), turn: time * 4)
        if working > 0 {
            // Pressed in from both sides.
            for dir: CGFloat in [-1, 1] {
                symbol(dir < 0 ? "arrow.right" : "arrow.left",
                       at: CGPoint(x: start + dir * (small.width / 2 + 9), y: 124), size: 9, weight: .bold,
                       color: Theme.accent, opacity: CGFloat(min(1, working * 3)))
            }
        }
    }

    // MARK: - 6. Languages: Hello World

    func languages() {
        let (index, progress) = IntroHello.showing(at: time)
        let hello = IntroHello.all[index]
        let arrive = ease(clamp(CGFloat(progress) / 0.18))
        let leave = ease(clamp((CGFloat(progress) - 0.86) / 0.14))
        let shown = arrive * (1 - leave)

        // The screen, on its stand.
        let rect = CGRect(x: 134, y: 24, width: 186, height: 104)
        g.fill(rr(CGRect(x: 217, y: 130, width: 20, height: 10), 2), with: .color(rgb(0x15151D)))
        g.fill(rr(CGRect(x: 197, y: 139, width: 60, height: 4), 2), with: .color(rgb(0x15151D)))
        bezel(rect)
        film(rect, phase: time / animation.length + 0.3, dim: 0.2)
        // The words on the screen: the subtitles.
        var words = g
        words.opacity *= Double(shown)
        let line = words.resolve(Text(hello.screen).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white))
        let size = line.measure(in: CGSize(width: rect.width - 16, height: 40))
        let at = CGPoint(x: rect.midX, y: rect.maxY - 22 + (1 - arrive) * 6)
        words.fill(rr(CGRect(x: at.x - size.width / 2 - 8, y: at.y - size.height / 2 - 3, width: size.width + 16, height: size.height + 6), 6),
                   with: .color(.black.opacity(0.55)))
        words.draw(line, at: at, anchor: .center)
        caption(hello.name, at: CGPoint(x: rect.midX, y: 156), opacity: shown)

        // Someone watching, seen from behind.
        let head = CGPoint(x: 66, y: 98)
        let person = Theme.accent.opacity(0.6)
        g.fill(Path(ellipseIn: CGRect(x: head.x - 40, y: head.y + 22, width: 80, height: 110)), with: .color(person))
        g.fill(circle(head, 18), with: .color(person))

        // What they hear: the sound.
        var bubble = g
        bubble.opacity *= Double(shown)
        let pop = lerp(0.9, 1, arrive)
        let anchor = CGPoint(x: head.x, y: 60)
        bubble.translateBy(x: anchor.x, y: anchor.y)
        bubble.scaleBy(x: pop, y: pop)
        bubble.translateBy(x: -anchor.x, y: -anchor.y)
        let box = CGRect(x: 14, y: 14, width: 104, height: 38)
        var shape = rr(box, 15)
        var tail = Path()
        tail.move(to: CGPoint(x: head.x - 8, y: box.maxY - 1))
        tail.addLine(to: CGPoint(x: head.x + 2, y: box.maxY + 11))
        tail.addLine(to: CGPoint(x: head.x + 10, y: box.maxY - 1))
        tail.closeSubpath()
        shape.addPath(tail)
        bubble.fill(shape, with: .color(Theme.raised))
        bubble.stroke(shape, with: .color(Theme.border), lineWidth: 0.8)
        bubble.fill(rr(box.insetBy(dx: 1, dy: 1), 14), with: .color(Theme.raised))
        symbol("speaker.wave.2.fill", at: CGPoint(x: box.minX + 20, y: box.midY), size: 12, color: Theme.accent, in: bubble)
        text(hello.spoken, at: CGPoint(x: box.midX + 12, y: box.midY), size: 15, weight: .semibold, color: Theme.text, in: bubble)
    }

    // MARK: - 7. Appearance: light and dark, then the icon

    func appearance() {
        // With no icons to turn through (a Mac, an Apple TV) the Home has the
        // slot to itself.
        let home = CGRect(x: IntroIconReel.offered ? 34 : 93, y: 12, width: 154, height: 146)
        let shape = rr(home, 16)
        let button = CGPoint(x: home.maxX - 19, y: home.minY + 18)

        // The little Home in one theme: 0 light, 1 dark.
        func draw(_ dark: CGFloat, in c: GraphicsContext) {
            c.fill(shape, with: .color(mix(0xF7F7FB, 0x0E0E14, dark)))
            text("Home", at: CGPoint(x: home.minX + 12, y: home.minY + 18), size: 13, weight: .bold,
                 color: mix(0x16161F, 0xECECF4, dark), anchor: .leading, in: c)
            c.fill(circle(button, 11), with: .color(mix(0xECECF3, 0x1E1E2A, dark)))
            if dark < 0.5 {
                symbol("sun.max.fill", at: button, size: 11, color: rgb(0xF59E0B), in: c)
            } else {
                symbol("moon.stars.fill", at: button, size: 10, color: rgb(0xC4B5FD), in: c)
            }
            film(CGRect(x: home.minX + 10, y: home.minY + 34, width: home.width - 20, height: 44), phase: 0.45,
                 dim: 0.12 * dark, in: c)
            c.fill(rr(CGRect(x: home.minX + 10, y: home.minY + 85, width: 54, height: 5), 2.5),
                   with: .color(mix(0x63637A, 0x9A9AB0, dark)))
            for i in 0..<4 {
                let rect = CGRect(x: home.minX + 10 + CGFloat(i) * 35, y: home.minY + 96, width: 29, height: 30)
                c.fill(rr(rect.insetBy(dx: -1, dy: -1), 6), with: .color(mix(0xFFFFFF, 0x16161F, dark)))
                poster(rect, style: i, in: c)
            }
            // The tab bar.
            c.fill(Path(CGRect(x: home.minX, y: home.maxY - 15, width: home.width, height: 15)),
                   with: .color(mix(0xFFFFFF, 0x16161F, dark)))
            c.fill(Path(CGRect(x: home.minX, y: home.maxY - 15, width: home.width, height: 0.8)),
                   with: .color(mix(0xDCDCE8, 0x262635, dark)))
            for i in 0..<4 {
                let dot = CGPoint(x: home.minX + home.width * (CGFloat(i) + 0.5) / 4, y: home.maxY - 7.5)
                c.fill(circle(dot, 3), with: .color(i == 0 ? rgb(0x8B5CF6) : mix(0x63637A, 0x9A9AB0, dark).opacity(0.6)))
            }
        }

        // The theme changes the way it does when the button is tapped: the
        // new one spreads out from the button until it covers the screen.
        let reach = hypot(home.width, home.height) + 6
        let toDark = p("toDark"), toLight = p("toLight")
        var c = g
        c.clip(to: shape)
        let from: CGFloat = toDark >= 1 && toLight < 1 ? 1 : 0
        let spread: CGFloat = toLight > 0 && toLight < 1 ? toLight : (toDark < 1 ? toDark : 0)
        draw(from, in: c)
        if spread > 0 {
            var over = c
            over.clip(to: circle(button, reach * ease(spread)))
            draw(1 - from, in: over)
        }
        let edge = spread > 0 ? 1 - from : from
        g.stroke(shape, with: .color(mix(0xDCDCE8, 0x262635, spread > 0.5 ? edge : from)), lineWidth: 1.2)
        // The tap that starts each change.
        for change in [toDark, toLight] where change > 0 && change < 0.4 {
            tap(at: button, progress: change / 0.4)
        }

        guard IntroIconReel.offered else { return }
        // The icon, turning over to the next one.
        let names = IntroIconReel.names(current: iconName)
        let turn = IntroIconReel.showing(at: Double(p("icons")), count: names.count)
        let over = ease(CGFloat(turn.flip))
        let squeeze = abs(cos(.pi * Double(over)))
        icon(names[over < 0.5 ? turn.from : turn.to], centre: CGPoint(x: 262, y: 78), size: 76, squeeze: CGFloat(squeeze))
        caption("App icon", at: CGPoint(x: 262, y: 136))
    }

    // MARK: - 8. Live TV: channel surfing

    func channelSurfing() {
        let (index, progress) = IntroChannel.showing(at: time)
        let channel = IntroChannel.all[index]
        let next = IntroChannel.all[(index + 1) % IntroChannel.all.count]
        let tv = CGRect(x: 100, y: 10, width: 140, height: 80)

        // The set, on two feet.
        var feet = Path()
        feet.move(to: CGPoint(x: tv.minX + 26, y: tv.maxY + 3))
        feet.addLine(to: CGPoint(x: tv.minX + 18, y: tv.maxY + 11))
        feet.move(to: CGPoint(x: tv.maxX - 26, y: tv.maxY + 3))
        feet.addLine(to: CGPoint(x: tv.maxX - 18, y: tv.maxY + 11))
        g.stroke(feet, with: .color(rgb(0x15151D)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        g.fill(rr(tv.insetBy(dx: -5, dy: -5), 11), with: .color(rgb(0x15151D)))
        film(tv, phase: time / animation.length * 3, picture: channel.picture, corner: 6)
        // A burst of snow as the channel changes.
        let snow = 1 - clamp(CGFloat(progress) / 0.09)
        if snow > 0.01 {
            var c = g
            c.clip(to: rr(tv, 6))
            c.opacity *= Double(clamp(snow * 1.6))
            let frame = Int(time * 30)
            let cw = tv.width / 14, ch = tv.height / 8
            for row in 0..<8 {
                for col in 0..<14 {
                    var h = UInt32(truncatingIfNeeded: row &* 73856093 ^ col &* 19349663 ^ frame &* 83492791)
                    h ^= h >> 13
                    h = h &* 1274126177
                    let shade = Double(h % 100) / 100
                    c.fill(Path(CGRect(x: tv.minX + CGFloat(col) * cw, y: tv.minY + CGFloat(row) * ch, width: cw + 0.5, height: ch + 0.5)),
                           with: .color(Color(white: 0.15 + 0.75 * shade)))
                }
            }
        }
        // The channel number, up for a moment.
        let osd = 1 - ease(clamp((CGFloat(progress) - 0.5) / 0.15))
        if osd > 0.01 {
            var c = g
            c.opacity *= Double(osd)
            c.fill(rr(CGRect(x: tv.minX + 6, y: tv.minY + 6, width: 34, height: 16), 5), with: .color(.black.opacity(0.6)))
            text("CH \(channel.number)", at: CGPoint(x: tv.minX + 23, y: tv.minY + 14), size: 9, weight: .bold, color: .white, in: c)
        }

        // The guide underneath, sliding by.
        let pattern: [[CGFloat]] = [[50, 30, 46], [36, 60, 30]]
        let span: CGFloat = 126
        let scroll = CGFloat(time / animation.length) * span
        let left: CGFloat = 52, right: CGFloat = 326
        for (row, widths) in pattern.enumerated() {
            let y: CGFloat = 112 + CGFloat(row) * 25
            let chip = CGRect(x: 14, y: y, width: 32, height: 21)
            g.fill(rr(chip, 6), with: .color(row == 0 ? Theme.accent.opacity(0.25) : Theme.raised))
            g.stroke(rr(chip, 6), with: .color(row == 0 ? Theme.accent : Theme.border), lineWidth: 0.8)
            text("\(row == 0 ? channel.number : next.number)", at: CGPoint(x: chip.midX, y: chip.midY), size: 10, weight: .bold, color: Theme.text)
            var c = g
            c.clip(to: Path(CGRect(x: left, y: y - 1, width: right - left, height: 23)))
            var x = left - scroll.truncatingRemainder(dividingBy: span)
            while x < right {
                for w in widths {
                    let cell = CGRect(x: x, y: y, width: w - 3, height: 21)
                    c.fill(rr(cell, 6), with: .color(row == 0 ? Theme.accent.opacity(0.22) : Theme.raised))
                    c.stroke(rr(cell, 6), with: .color(Theme.border), lineWidth: 0.6)
                    c.fill(rr(CGRect(x: x + 7, y: y + 8, width: min(w - 17, 26), height: 5), 2.5), with: .color(Theme.textDim.opacity(0.55)))
                    x += w
                }
            }
        }
        // Now.
        var now = Path()
        now.move(to: CGPoint(x: 128, y: 107))
        now.addLine(to: CGPoint(x: 128, y: 162))
        g.stroke(now, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
    }

    // MARK: - 9. Seerr: ask for a film, and it arrives

    func seerrRequest() {
        let reset = e("reset")
        let title = "The Deep"
        let typed = on("reset") && reset > 0.5 ? 0 : Int((Double(p("typing")) * Double(title.count)).rounded())

        // The search box.
        let field = CGRect(x: 14, y: 12, width: 170, height: 26)
        g.fill(rr(field, 13), with: .color(Theme.raised))
        g.stroke(rr(field, 13), with: .color(Theme.border), lineWidth: 0.8)
        symbol("magnifyingglass", at: CGPoint(x: field.minX + 14, y: field.midY), size: 11, color: Theme.textDim)
        let entered = g.resolve(Text(String(title.prefix(typed))).font(.system(size: 12)).foregroundStyle(Theme.text))
        let width = typed > 0 ? entered.measure(in: CGSize(width: 200, height: 30)).width : 0
        g.draw(entered, at: CGPoint(x: field.minX + 26, y: field.midY), anchor: .leading)
        if on("typing"), frac(time * 2) < 0.6 {
            g.fill(Path(CGRect(x: field.minX + 27 + width, y: field.midY - 7, width: 1.3, height: 14)), with: .color(Theme.accent))
        }

        // What it found.
        let found = e("found") * (1 - reset)
        let arrived = !on("reset") && p("drop") >= 0.36
        if found > 0.01 {
            var c = g
            c.opacity *= Double(found)
            let card = CGRect(x: 14, y: 46 + (1 - found) * 6, width: 170, height: 112)
            c.fill(rr(card, 12), with: .color(Theme.raised))
            c.stroke(rr(card, 12), with: .color(Theme.border), lineWidth: 0.8)
            poster(CGRect(x: card.minX + 9, y: card.minY + 9, width: 62, height: 94), style: 5, in: c)
            text(title, at: CGPoint(x: card.minX + 81, y: card.minY + 22), size: 12, weight: .bold, color: Theme.text, anchor: .leading, in: c)
            text(arrived ? "In your library" : "Not in your library", at: CGPoint(x: card.minX + 81, y: card.minY + 38),
                 size: 8.5, color: arrived ? Theme.ok : Theme.textDim, anchor: .leading, in: c)
            let button = CGRect(x: card.minX + 81, y: card.minY + 60, width: 80, height: 24)
            if arrived {
                pill("Available", symbol: "checkmark.circle.fill", in: button, fill: Theme.ok.opacity(0.2), ink: Theme.ok, opacity: found)
            } else if p("onItsWay") > 0 {
                pill("On its way", symbol: "arrow.down.circle.fill", in: button, fill: Theme.accent.opacity(0.2), ink: Theme.accent, opacity: found)
            } else if p("waiting") > 0 {
                pill("Waiting", symbol: "clock.fill", in: button, fill: Theme.warn.opacity(0.22), ink: Theme.warn, opacity: found)
            } else {
                pill("Request", in: button, fill: Theme.accent, ink: .white, opacity: found)
            }
            tap(at: CGPoint(x: button.midX, y: button.midY), progress: p("tap") < 1 ? p("tap") : 0)
        }

        // The library, with a gap where the film will go.
        caption("Library", at: CGPoint(x: 204, y: 19), anchor: .leading)
        let slot = 4
        for i in 0..<6 {
            let rect = CGRect(x: 204 + CGFloat(i % 3) * 42, y: 30 + CGFloat(i / 3) * 66, width: 36, height: 58)
            if i != slot {
                poster(rect, style: i == 5 ? 4 : i, opacity: 0.95)
                continue
            }
            g.stroke(rr(rect, 5), with: .color(Theme.textDim.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            let drop = p("drop")
            if drop > 0, reset < 1 {
                // It falls in from above and settles.
                let y = lerp(-70, rect.minY, bounce(drop))
                poster(CGRect(x: rect.minX, y: y, width: rect.width, height: rect.height), style: 5, opacity: 1 - reset)
                let tick = clamp(p("inLibrary") * 5) * (1 - reset)
                if tick > 0.01 {
                    var c = g
                    c.opacity *= Double(tick)
                    let at = CGPoint(x: rect.maxX - 3, y: rect.minY + 3)
                    c.fill(circle(at, 8 * lerp(0.6, 1, tick)), with: .color(Theme.ok))
                    symbol("checkmark", at: at, size: 8, weight: .heavy, color: .white, in: c)
                }
            }
        }
    }

    // MARK: - 10. Audio sync: a flash and a beep, brought into step

    func audioSync() {
        let beat = frac(time)
        let lag = IntroClock.audioLag(at: time)
        let flashAt = IntroClock.flashAt
        func pulse(since at: Double) -> CGFloat {
            // What is left of a pulse that fired `at` into the second,
            // counting the one from the second before as well.
            var since = beat - at
            if since < 0 { since += 1 }
            return CGFloat(exp(-since * 8))
        }
        let flash = pulse(since: flashAt)
        let beep = pulse(since: frac(flashAt + lag))

        // The picture: a screen that flashes.
        let rect = CGRect(x: 18, y: 14, width: 118, height: 68)
        bezel(rect, corner: 7)
        g.fill(rr(rect, 7), with: .color(rgb(0x20202C)))
        g.fill(rr(rect, 7), with: .color(.white.opacity(0.3 * Double(flash))))
        g.fill(circle(CGPoint(x: rect.midX, y: rect.midY), 19), with: .color(.white.opacity(0.12 + 0.88 * Double(flash))))
        // The sound: a speaker that beeps.
        let speaker = CGPoint(x: 180, y: 48)
        symbol("speaker.wave.2.fill", at: speaker, size: 27, color: Theme.textDim.opacity(0.5), scale: 1 + 0.12 * beep)
        symbol("speaker.wave.2.fill", at: speaker, size: 27, color: Theme.accent, opacity: beep, scale: 1 + 0.12 * beep)

        // The delay being set.
        caption("Audio delay", at: CGPoint(x: 276, y: 20))
        text("\(IntroClock.audioCorrectionMs(at: time)) ms", at: CGPoint(x: 276, y: 42), size: 17, weight: .bold, color: Theme.text)
        let nudge = p("nudging") * 3
        let pressed = on("nudging") && nudge - nudge.rounded(.down) < 0.3
        for (i, name) in ["minus", "plus"].enumerated() {
            let c = CGPoint(x: 256 + CGFloat(i) * 40, y: 70)
            let lit = pressed && i == 1
            g.fill(circle(c, 11), with: .color(lit ? Theme.accent : Theme.raised))
            g.stroke(circle(c, 11), with: .color(lit ? Theme.accent : Theme.border), lineWidth: 0.8)
            symbol(name, at: c, size: 10, weight: .bold, color: lit ? .white : Theme.text)
        }
        if pressed { tap(at: CGPoint(x: 296, y: 70), progress: (nudge - nudge.rounded(.down)) / 0.3) }

        // One second, laid out: where the flash falls and where the beep does.
        let x0: CGFloat = 70, span: CGFloat = 256
        let rows: [(String, CGFloat, Double, Color, CGFloat)] = [
            ("Picture", 116, flashAt, Theme.text, flash), ("Sound", 144, flashAt + lag, Theme.accent, beep),
        ]
        for (name, y, at, color, glow) in rows {
            caption(name, at: CGPoint(x: 14, y: y), anchor: .leading)
            g.fill(rr(CGRect(x: x0, y: y - 4, width: span, height: 8), 4), with: .color(Theme.textDim.opacity(0.2)))
            let x = x0 + span * CGFloat(at)
            g.fill(rr(CGRect(x: x - 3.5 - glow, y: y - 10 - glow, width: 7 + glow * 2, height: 20 + glow * 2), 3.5),
                   with: .color(color))
        }
        let gap = CGFloat(lag) * span
        let flashX = x0 + span * CGFloat(flashAt)
        if gap > 1.5 {
            var between = Path()
            between.move(to: CGPoint(x: flashX, y: 130))
            between.addLine(to: CGPoint(x: flashX + gap, y: 130))
            g.stroke(between, with: .color(Theme.warn), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 3]))
        }
        let together = clamp(p("inStep") * 4) * (1 - clamp(p("reset") * 4))
        symbol("checkmark.circle.fill", at: CGPoint(x: flashX + 16, y: 130), size: 12, color: Theme.ok, opacity: together)
        var head = Path()
        let hx = x0 + span * CGFloat(beat)
        head.move(to: CGPoint(x: hx, y: 102))
        head.addLine(to: CGPoint(x: hx, y: 158))
        g.stroke(head, with: .color(Theme.textDim.opacity(0.7)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
    }
}

// MARK: - 11–15. The audio sync walkthrough
//
// The TV in these is the real sync clip in small: its blue, a white flash on
// the beat, and the code in the top-right corner. The flashes are kept soft
// and small here, on purpose: the last card warns about the real ones, and
// the walkthrough itself shouldn't need the warning.

private extension IntroPen {
    /// The sync clip's blue (Tools/SyncTestClip/make-sync-test.swift).
    var clipBlue: Color { rgb(0x3373BD) }

    /// What is left of a pulse that fired `at` into each second, counting
    /// the one from the second before.
    func pulse(_ at: Double, sharp: Double = 8) -> CGFloat {
        var since = frac(time) - frac(at)
        if since < 0 { since += 1 }
        return CGFloat(exp(-since * sharp))
    }

    /// A made-up QR code: finder squares in three corners and a fixed
    /// scatter of modules, on white.
    func code(_ rect: CGRect, opacity: CGFloat = 1, in context: GraphicsContext? = nil) {
        guard opacity > 0.01 else { return }
        var c = context ?? g
        c.opacity *= Double(clamp(opacity))
        c.fill(Path(rect), with: .color(.white))
        let n = 9
        let inner = rect.insetBy(dx: rect.width * 0.08, dy: rect.height * 0.08)
        let m = inner.width / CGFloat(n)
        func cell(_ x: Int, _ y: Int) -> CGRect {
            CGRect(x: inner.minX + CGFloat(x) * m, y: inner.minY + CGFloat(y) * m, width: m, height: m)
        }
        for (fx, fy) in [(0, 0), (n - 3, 0), (0, n - 3)] {
            let outer = cell(fx, fy).union(cell(fx + 2, fy + 2))
            c.fill(Path(outer), with: .color(.black))
            c.fill(Path(outer.insetBy(dx: m * 0.5, dy: m * 0.5)), with: .color(.white))
            c.fill(Path(cell(fx + 1, fy + 1)), with: .color(.black))
        }
        let scatter = [(4, 0), (5, 1), (4, 2), (3, 4), (5, 4), (7, 4), (4, 5), (8, 5), (6, 6), (4, 7), (7, 7), (5, 8), (8, 8), (0, 4), (1, 5), (2, 4)]
        for (x, y) in scatter { c.fill(Path(cell(x, y)), with: .color(.black)) }
    }

    /// The television playing the sync clip: blue, a soft white flash
    /// (`flash` 0 to 1), the code in the corner, and whatever `label` says
    /// across the middle. `dark` blacks it out, as a change of rate does.
    func syncTV(_ rect: CGRect, flash: CGFloat, label: String? = nil, codeOpacity: CGFloat = 1,
                dark: CGFloat = 0, stand: Bool = true) {
        if stand {
            g.fill(rr(CGRect(x: rect.midX - 3, y: rect.maxY + 2, width: 6, height: 7), 1), with: .color(rgb(0x15151D)))
            g.fill(rr(CGRect(x: rect.midX - 18, y: rect.maxY + 8, width: 36, height: 3), 1.5), with: .color(rgb(0x15151D)))
        }
        bezel(rect, corner: 5)
        var screen = g
        screen.clip(to: rr(rect, 5))
        screen.fill(Path(rect), with: .color(clipBlue))
        // The ruler the clip draws, and its dots.
        var ruler = Path()
        ruler.move(to: CGPoint(x: rect.minX + rect.width * 0.12, y: rect.midY + rect.height * 0.22))
        ruler.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.32, y: rect.midY + rect.height * 0.22))
        screen.stroke(ruler, with: .color(.white.opacity(0.55)), lineWidth: 1)
        if let label {
            text(label, at: CGPoint(x: rect.minX + rect.width * 0.4, y: rect.midY - rect.height * 0.04),
                 size: max(7, rect.height * 0.16), weight: .bold, color: .white, in: screen)
        }
        let side = rect.height * 0.3
        code(CGRect(x: rect.maxX - side - rect.height * 0.08, y: rect.minY + rect.height * 0.08, width: side, height: side),
             opacity: codeOpacity, in: screen)
        if flash > 0.01 { screen.fill(Path(rect), with: .color(.white.opacity(0.7 * Double(clamp(flash))))) }
        if dark > 0.01 { screen.fill(Path(rect), with: .color(.black.opacity(Double(clamp(dark))))) }
    }

    /// An iPhone, upright, its screen filled by `screen`.
    func phone(_ rect: CGRect, turn: Double = 0, opacity: CGFloat = 1,
               screen: (inout GraphicsContext, CGRect) -> Void = { _, _ in }) {
        guard opacity > 0.01 else { return }
        var c = g
        c.opacity *= Double(clamp(opacity))
        c.translateBy(x: rect.midX, y: rect.midY)
        if turn != 0 { c.rotate(by: .radians(turn)) }
        let body = CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height)
        c.fill(rr(body, rect.width * 0.2), with: .color(rgb(0x1C1C22)))
        let glass = body.insetBy(dx: rect.width * 0.07, dy: rect.width * 0.07)
        c.fill(rr(glass, rect.width * 0.15), with: .color(rgb(0x0E0E12)))
        var inside = c
        inside.clip(to: rr(glass, rect.width * 0.15))
        screen(&inside, glass)
        c.fill(rr(CGRect(x: -rect.width * 0.14, y: glass.minY + 2, width: rect.width * 0.28, height: 3.5), 1.75),
               with: .color(.black))
    }

    /// Rings going out from a speaker, one set each second from `at`.
    func soundRings(from centre: CGPoint, at: Double, reach: CGFloat, colour: Color, towards right: Bool = true) {
        var since = frac(time) - frac(at)
        if since < 0 { since += 1 }
        for k in 0..<3 {
            let age = since - Double(k) * 0.08
            guard age >= 0, age < 0.55 else { continue }
            let r = 6 + reach * CGFloat(age / 0.55)
            var arc = Path()
            let mid: Double = right ? 0 : 180
            arc.addArc(center: centre, radius: r, startAngle: .degrees(mid - 40), endAngle: .degrees(mid + 40), clockwise: false)
            var c = g
            c.opacity *= Double(1 - age / 0.55)
            c.stroke(arc, with: .color(colour), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
    }

    /// A soundbar under a television.
    func soundbar(_ rect: CGRect, glow: CGFloat) {
        g.fill(rr(rect, rect.height / 2), with: .color(rgb(0x2A2A33)))
        for i in 0..<5 {
            let x = rect.minX + rect.width * (0.18 + 0.16 * CGFloat(i))
            g.fill(circle(CGPoint(x: x, y: rect.midY), 1.3), with: .color(.white.opacity(0.25 + 0.6 * Double(glow))))
        }
    }

    // MARK: 11. Why: the beep arrives late, the Apple TV can't hear it, the phone measures

    func syncWhy() {
        let lag = IntroClock.syncWhyLag(at: time)
        let flashAt = IntroClock.flashAt
        let flash = pulse(flashAt) * 0.6
        let beep = pulse(flashAt + lag)

        let tv = CGRect(x: 22, y: 14, width: 120, height: 68)
        syncTV(tv, flash: flash, stand: false)
        let bar = CGRect(x: 36, y: 90, width: 92, height: 9)
        soundbar(bar, glow: beep)
        soundRings(from: CGPoint(x: bar.maxX + 2, y: bar.midY), at: flashAt + lag, reach: 26, colour: Theme.accent)
        // The Apple TV, which can't hear its own speakers.
        let box = CGRect(x: 52, y: 110, width: 34, height: 12)
        g.fill(rr(box, 3), with: .color(rgb(0x2A2A33)))
        text("tv", at: CGPoint(x: box.midX, y: box.midY), size: 6.5, weight: .bold, color: .white.opacity(0.7))
        let deaf = clamp(p("late") * 5) * (1 - e("measure"))
        let ear = CGPoint(x: 104, y: 116)
        symbol("ear", at: ear, size: 13, color: Theme.textDim, opacity: deaf)
        var slash = Path()
        slash.move(to: CGPoint(x: ear.x - 8, y: ear.y + 8))
        slash.addLine(to: CGPoint(x: ear.x + 8, y: ear.y - 8))
        var sc = g
        sc.opacity *= Double(deaf)
        sc.stroke(slash, with: .color(Theme.warn), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        caption("Apple TV can't hear itself", at: CGPoint(x: 70, y: 138), opacity: deaf)

        // The phone comes in to time it, and leaves once it is in step.
        let inn = e("measure") * (1 - e("reset"))
        let phoneRect = CGRect(x: lerp(360, 156, inn), y: 52, width: 34, height: 62)
        phone(phoneRect, turn: -0.12 * Double(inn)) { c, glass in
            c.fill(Path(glass), with: .color(rgb(0x101018)))
            c.fill(rr(glass.insetBy(dx: 4, dy: 12), 2), with: .color(clipBlue.opacity(0.6 + 0.4 * Double(flash))))
            c.draw(Text(Image(systemName: "mic.fill")).font(.system(size: 6)).foregroundStyle(.white.opacity(0.4 + 0.6 * Double(beep))),
                   at: CGPoint(x: glass.midX, y: glass.maxY - 6))
        }

        // One second, laid out: where the flash falls and where the beep does.
        let x0: CGFloat = 244, span: CGFloat = 86
        let rows: [(String, CGFloat, Double, Color, CGFloat)] = [
            ("Picture", 44, flashAt, Theme.text, flash), ("Sound", 80, flashAt + lag, Theme.accent, beep),
        ]
        for (name, y, at, colour, glow) in rows {
            caption(name, at: CGPoint(x: x0 - 8, y: y), anchor: .trailing)
            g.fill(rr(CGRect(x: x0, y: y - 3, width: span, height: 6), 3), with: .color(Theme.textDim.opacity(0.2)))
            let x = x0 + span * CGFloat(at)
            g.fill(rr(CGRect(x: x - 3 - glow, y: y - 8 - glow, width: 6 + glow * 2, height: 16 + glow * 2), 3), with: .color(colour))
        }
        let flashX = x0 + span * CGFloat(flashAt)
        let gap = CGFloat(lag) * span
        if gap > 1.5 {
            var between = Path()
            between.move(to: CGPoint(x: flashX, y: 62))
            between.addLine(to: CGPoint(x: flashX + gap, y: 62))
            g.stroke(between, with: .color(Theme.warn), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 3]))
        }
        let measuring = clamp(p("measure") * 3) * (1 - e("inStep"))
        text("Sound \(Int((lag * 1000).rounded())) ms late", at: CGPoint(x: x0 + span / 2 - 14, y: 108), size: 10.5,
             weight: .semibold, color: Theme.text, opacity: measuring)
        let together = clamp(p("inStep") * 3) * (1 - clamp(p("reset") * 4))
        symbol("checkmark.circle.fill", at: CGPoint(x: x0 + span / 2 - 38, y: 108), size: 12, color: Theme.ok, opacity: together)
        text("In step", at: CGPoint(x: x0 + span / 2 - 4, y: 108), size: 10.5, weight: .semibold, color: Theme.text, opacity: together)
        var head = Path()
        let hx = x0 + span * CGFloat(frac(time))
        head.move(to: CGPoint(x: hx, y: 30))
        head.addLine(to: CGPoint(x: hx, y: 94))
        g.stroke(head, with: .color(Theme.textDim.opacity(0.6)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
    }

    // MARK: 12. Set up: the phone at the seat, the TV in frame, the code read

    func syncSetUp() {
        let tv = CGRect(x: 18, y: 16, width: 118, height: 66)
        let read = e("code") * (1 - e("reset"))
        syncTV(tv, flash: pulse(IntroClock.flashAt) * 0.35)
        // The code in the corner, picked out once the phone sees it.
        let side = tv.height * 0.3
        let codeRect = CGRect(x: tv.maxX - side - tv.height * 0.08, y: tv.minY + tv.height * 0.08, width: side, height: side)
        let ring = (0.5 + 0.5 * sin(time * 7)) * read
        g.stroke(rr(codeRect.insetBy(dx: -3 - 2 * ring, dy: -3 - 2 * ring), 3), with: .color(Theme.ok.opacity(Double(read))), lineWidth: 1.6)

        // The seat.
        let seat = CGRect(x: 214, y: 124, width: 104, height: 26)
        g.fill(rr(seat, 8), with: .color(Theme.textDim.opacity(0.35)))
        g.fill(rr(CGRect(x: seat.minX - 6, y: seat.minY - 18, width: seat.width + 12, height: 22), 9), with: .color(Theme.textDim.opacity(0.25)))
        g.fill(rr(CGRect(x: seat.minX - 10, y: seat.minY - 6, width: 14, height: 34), 6), with: .color(Theme.textDim.opacity(0.3)))
        g.fill(rr(CGRect(x: seat.maxX - 4, y: seat.minY - 6, width: 14, height: 34), 6), with: .color(Theme.textDim.opacity(0.3)))
        caption("Where you sit", at: CGPoint(x: seat.midX, y: seat.maxY + 10))

        // Carried in from the side and raised at the seat.
        let carry = e("carry") * (1 - e("reset"))
        let raise = e("frame") * (1 - e("reset"))
        let centre = CGPoint(x: lerp(372, 262, carry), y: lerp(150, 118, carry) - 34 * raise)
        // The camera's view of the TV, while it is held up.
        if raise > 0.01 {
            var cone = Path()
            cone.move(to: CGPoint(x: centre.x - 14, y: centre.y - 10))
            cone.addLine(to: CGPoint(x: tv.maxX + 4, y: tv.minY - 2))
            cone.addLine(to: CGPoint(x: tv.maxX + 4, y: tv.maxY + 2))
            cone.closeSubpath()
            var c = g
            c.opacity *= Double(raise) * 0.5
            c.fill(cone, with: .color(Theme.accent.opacity(0.18)))
            c.stroke(cone, with: .color(Theme.accent.opacity(0.6)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
        }
        let rect = CGRect(x: centre.x - 20, y: centre.y - 36, width: 40, height: 72)
        phone(rect, turn: 0.35 * Double(1 - carry) - 0.08 * Double(raise)) { c, glass in
            c.fill(Path(glass), with: .color(rgb(0x101018)))
            // The TV in the viewfinder, and the brackets closing round it.
            let small = CGRect(x: glass.minX + 4, y: glass.midY - 10, width: glass.width - 8, height: 18)
            var view = c
            view.opacity *= Double(raise)
            view.fill(Path(small), with: .color(clipBlue))
            view.fill(Path(CGRect(x: small.maxX - 6, y: small.minY + 1.5, width: 5, height: 5)), with: .color(.white))
            let pad = 6 * (1 - ease(p("frame") * 1.4))
            let frame = small.insetBy(dx: -2 - pad, dy: -3 - pad)
            for (cx, cy, sx, sy) in [(frame.minX, frame.minY, 1.0, 1.0), (frame.maxX, frame.minY, -1.0, 1.0),
                                     (frame.minX, frame.maxY, 1.0, -1.0), (frame.maxX, frame.maxY, -1.0, -1.0)] {
                var b = Path()
                b.move(to: CGPoint(x: cx, y: cy + 4 * sy))
                b.addLine(to: CGPoint(x: cx, y: cy))
                b.addLine(to: CGPoint(x: cx + 4 * sx, y: cy))
                view.stroke(b, with: .color(.yellow), lineWidth: 1)
            }
            var got = c
            got.opacity *= Double(read)
            got.draw(Text("60 fps").font(.system(size: 5.5, weight: .bold)).foregroundStyle(.white), at: CGPoint(x: glass.midX, y: small.maxY + 8))
            got.draw(Text(Image(systemName: "checkmark.circle.fill")).font(.system(size: 7)).foregroundStyle(Theme.ok),
                     at: CGPoint(x: glass.midX, y: small.minY - 8))
        }
        text("Whole TV in the frame", at: CGPoint(x: 170, y: 104), size: 9.5, weight: .semibold, color: Theme.text,
             opacity: clamp(p("frame") * 3) * (1 - clamp(p("code") * 3)))
        text("Code read", at: CGPoint(x: 170, y: 104), size: 9.5, weight: .semibold, color: Theme.text,
             opacity: read)
    }

    // MARK: 13. One rate at a time: its row, its clip, five beats, a number

    func syncRun() {
        let fps = IntroSyncRun.fps
        let counted = IntroSyncRun.counted(at: time)
        let beat = IntroSyncRun.sinceBeat(at: time).map { CGFloat(exp(-$0 * 9)) } ?? 0
        let picking = animation.moment(at: time).beat == "pick"
        let answer = e("number") * (1 - e("reset"))
        let tv = CGRect(x: 20, y: 18, width: 150, height: 84)
        if picking {
            // The TV's Audio sync page: a row a rate, the 24 fps one pressed.
            g.fill(rr(CGRect(x: tv.midX - 3, y: tv.maxY + 2, width: 6, height: 7), 1), with: .color(rgb(0x15151D)))
            g.fill(rr(CGRect(x: tv.midX - 18, y: tv.maxY + 8, width: 36, height: 3), 1.5), with: .color(rgb(0x15151D)))
            bezel(tv, corner: 5)
            var screen = g
            screen.clip(to: rr(tv, 5))
            screen.fill(Path(tv), with: .color(rgb(0x15151D)))
            let focus = e("pick")
            let press = clamp((p("pick") - 0.7) * 6) * (1 - clamp((p("pick") - 0.88) * 8))
            for (i, rate) in [24, 25, 30, 50].enumerated() {
                let row = CGRect(x: tv.minX + 14, y: tv.minY + 10 + CGFloat(i) * 17, width: tv.width - 28, height: 14)
                let lit = i == 0 ? focus : 0
                let r = i == 0 ? row.insetBy(dx: -3 * lit + 2 * press, dy: -1 * lit + press) : row
                screen.fill(rr(r, 4), with: .color(lit > 0.5 ? .white.opacity(0.9) : .white.opacity(0.1)))
                let ink: Color = lit > 0.5 ? .black : .white.opacity(0.85)
                text("\(rate) fps delay", at: CGPoint(x: r.minX + 6, y: r.midY), size: 7, weight: .semibold,
                     color: ink, anchor: .leading, in: screen)
                text("0 ms", at: CGPoint(x: r.maxX - 6, y: r.midY), size: 7, color: ink, anchor: .trailing, in: screen)
            }
        } else {
            syncTV(tv, flash: beat * 0.3, label: "\(fps) fps")
        }
        let words = picking ? "Press a rate's row on the TV"
            : answer > 0.5 ? "One rate at a time" : "About eight seconds"
        caption(words, at: CGPoint(x: tv.midX, y: 150))

        // The phone: Measure, then the beats it counts, then its number.
        let rect = CGRect(x: 232, y: 10, width: 82, height: 150)
        let measuring = !picking
        phone(rect) { c, glass in
            c.fill(Path(glass), with: .color(rgb(0x14141A)))
            // The camera's picture: the TV in small.
            let view = CGRect(x: glass.minX + 6, y: glass.minY + 16, width: glass.width - 12, height: 40)
            c.fill(rr(view, 4), with: .color(.black))
            if measuring {
                let small = view.insetBy(dx: 8, dy: 7)
                c.fill(rr(small, 2), with: .color(clipBlue))
                if beat > 0.01 { c.fill(rr(small, 2), with: .color(.white.opacity(0.5 * Double(beat)))) }
                c.fill(Path(CGRect(x: small.maxX - 8, y: small.minY + 2, width: 6, height: 6)), with: .color(.white))
            }
            if answer < 0.99 {
                var shown = c
                shown.opacity *= Double(1 - answer)
                shown.draw(Text(measuring ? "\(fps) fps · \(counted) of 5 beats" : "Ready")
                    .font(.system(size: 6.5, weight: .semibold)).foregroundStyle(.white.opacity(0.75)),
                           at: CGPoint(x: glass.midX, y: view.maxY + 12))
                for k in 0..<IntroSyncRun.beatsToTime {
                    let dot = CGPoint(x: glass.midX + CGFloat(k - 2) * 9, y: view.maxY + 26)
                    shown.fill(circle(dot, 2.6), with: .color(k < counted ? Theme.accent : .white.opacity(0.18)))
                }
            }
            if answer > 0.01 {
                var shown = c
                shown.opacity *= Double(answer)
                shown.draw(Text("Set \(fps) fps to").font(.system(size: 6.5, weight: .semibold)).foregroundStyle(.white.opacity(0.7)),
                           at: CGPoint(x: glass.midX, y: view.maxY + 12))
                shown.draw(Text("+\(IntroSyncRun.resultMs) ms").font(.system(size: 14, weight: .bold).monospacedDigit()).foregroundStyle(.white),
                           at: CGPoint(x: glass.midX, y: view.maxY + 30))
            }
            // The Measure button, pressed at the end of the pick.
            let button = CGRect(x: glass.minX + 8, y: glass.maxY - 26, width: glass.width - 16, height: 16)
            let pressed = picking ? clamp((p("pick") - 0.8) * 5) : 1
            c.fill(rr(button, 8), with: .color(Theme.accent.opacity(0.35 + 0.6 * Double(pressed))))
            c.draw(Text(measuring && answer < 0.5 ? "Stop" : "Measure").font(.system(size: 6.5, weight: .bold)).foregroundStyle(.white),
                   at: CGPoint(x: button.midX, y: button.midY))
        }
    }

    // MARK: 14. The result: the phone's number, set on the Sync tab

    func syncResult() {
        let fps = IntroSyncRun.fps
        let shown = clamp(p("answer") * 3) * (1 - e("reset"))
        let pick = e("choose") * (1 - e("reset"))
        let phoneRect = CGRect(x: 18, y: 8, width: 84, height: 154)
        let numberY = phoneRect.minY + 7 + 64
        phone(phoneRect) { c, glass in
            c.fill(Path(glass), with: .color(rgb(0x14141A)))
            var row = c
            row.opacity *= Double(shown)
            row.draw(Text("Set \(fps) fps to").font(.system(size: 7, weight: .semibold)).foregroundStyle(.white.opacity(0.7)),
                     at: CGPoint(x: glass.midX, y: glass.minY + 44))
            if pick > 0.01 {
                var lit = row
                lit.opacity *= Double(pick)
                lit.fill(rr(CGRect(x: glass.minX + 4, y: glass.minY + 54, width: glass.width - 8, height: 22), 6),
                         with: .color(Theme.accent.opacity(0.45)))
            }
            row.draw(Text("+\(IntroSyncRun.resultMs) ms").font(.system(size: 14, weight: .bold).monospacedDigit()).foregroundStyle(.white),
                     at: CGPoint(x: glass.midX, y: glass.minY + 65))
        }

        // Over to the TV: that rate's clip, then its Sync tab.
        let tv = CGRect(x: 150, y: 14, width: 172, height: 96)
        syncTV(tv, flash: 0, label: "\(fps) fps", stand: true)
        if pick > 0.01 {
            var arrow = Path()
            let x1 = lerp(phoneRect.maxX + 4, tv.minX - 6, pick)
            arrow.move(to: CGPoint(x: phoneRect.maxX + 4, y: numberY))
            arrow.addLine(to: CGPoint(x: x1, y: numberY))
            g.stroke(arrow, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [3, 3]))
            symbol("arrowtriangle.right.fill", at: CGPoint(x: x1, y: numberY), size: 7, color: Theme.accent)
        }
        // The Sync tab, come down over the clip.
        let tab = e("choose") * (1 - e("reset"))
        let panel = CGRect(x: tv.minX + 8, y: tv.maxY - 34 * tab, width: tv.width - 16, height: 30)
        var pc = g
        pc.clip(to: rr(tv, 5))
        pc.opacity *= Double(tab)
        pc.fill(rr(panel, 6), with: .color(rgb(0x1C1C22, 0.92)))
        let value = IntroClock.syncResultValue(at: time)
        let steps = ["−50", "−5", "", "+5", "+50"]
        let stepsDone = IntroClock.syncResultSteps
        let (beatName, bp) = animation.moment(at: time)
        var pressing: String?
        if beatName == "sync" {
            let k = bp * Double(stepsDone.count + 1)
            let i = Int(k)
            if i < stepsDone.count, k - Double(i) < 0.45 { pressing = stepsDone[i] == 50 ? "+50" : "+5" }
        }
        let places: [CGFloat] = [0.09, 0.24, 0.5, 0.76, 0.91]
        for (i, name) in steps.enumerated() {
            let x = panel.minX + panel.width * places[i]
            let centre = CGPoint(x: x, y: panel.midY)
            if name.isEmpty {
                text("\(value > 0 ? "+" : "")\(value) ms", at: centre, size: 9.5, weight: .bold, color: .white, in: pc)
            } else {
                let lit = pressing == name
                pc.fill(rr(CGRect(x: x - 11, y: centre.y - 8, width: 22, height: 16), 8),
                        with: .color(lit ? Theme.accent : .white.opacity(0.14)))
                text(name, at: centre, size: 7.5, weight: .semibold, color: .white, in: pc)
            }
        }
        let set = clamp(p("set") * 3) * (1 - clamp(p("reset") * 4))
        symbol("checkmark.circle.fill", at: CGPoint(x: tv.midX - 34, y: 140), size: 12, color: Theme.ok, opacity: set)
        text("\(fps) fps set", at: CGPoint(x: tv.midX + 4, y: 140), size: 10.5, weight: .semibold, color: Theme.text, opacity: set)
        caption("Each rate keeps its own", at: CGPoint(x: tv.midX, y: 156), opacity: set)
    }

    // MARK: 15. The warning: a beep and a flash, once a second

    func syncWarning() {
        let flashAt = 0.1
        let flash = pulse(flashAt, sharp: 7)
        let tv = CGRect(x: 22, y: 30, width: 104, height: 60)
        syncTV(tv, flash: flash * 0.45)
        symbol("sun.max.fill", at: CGPoint(x: tv.midX, y: tv.maxY + 30), size: 15, color: Theme.warn.opacity(0.5 + 0.5 * Double(flash)))
        caption("Flashes", at: CGPoint(x: tv.midX, y: tv.maxY + 50))

        let speaker = CGPoint(x: 262, y: 60)
        symbol("speaker.fill", at: speaker, size: 26, color: Theme.text, scale: 1 + 0.08 * flash)
        soundRings(from: CGPoint(x: speaker.x + 14, y: speaker.y), at: flashAt, reach: 34, colour: Theme.warn)
        symbol("speaker.wave.3.fill", at: CGPoint(x: speaker.x, y: speaker.y + 60), size: 15, color: Theme.warn.opacity(0.5 + 0.5 * Double(flash)))
        caption("Beeps", at: CGPoint(x: speaker.x, y: speaker.y + 80))

        let sign = CGPoint(x: 176, y: 76)
        let bob = CGFloat(sin(time * 2 * .pi / 4)) * 2
        symbol("exclamationmark.triangle.fill", at: CGPoint(x: sign.x, y: sign.y + bob), size: 40, color: Theme.warn)
        caption("Once a second", at: CGPoint(x: sign.x, y: sign.y + 42))
    }
}
