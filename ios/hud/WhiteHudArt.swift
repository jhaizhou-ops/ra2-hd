import UIKit

// The phone overlay's drawing (Android's GlassStyle.java): clear white frost,
// crisp white lines and four-way ticks, each line laid over a wider faint dark
// one so it reads on snow and in black fog alike. Angles are degrees, 0 at
// three o'clock and growing clockwise, as on Android's canvas.

@MainActor enum Glass {
    static func white(_ alpha: CGFloat) -> UIColor { UIColor(white: 1, alpha: max(0, min(1, alpha))) }
    static func shade(_ alpha: CGFloat) -> UIColor { UIColor(white: 0, alpha: max(0, min(1, alpha))) }
    static func rad(_ degrees: CGFloat) -> CGFloat { degrees * .pi / 180 }

    /// `path` stroked white over a wider dark line.
    static func stroke(_ path: UIBezierPath, width: CGFloat, alpha: CGFloat, shadow: CGFloat = 0.42,
                       halo: CGFloat = 1.2) {
        guard alpha > 0.005 else { return }
        path.lineCapStyle = .square
        path.lineJoinStyle = .miter
        shade(alpha * shadow).setStroke()
        path.lineWidth = width + halo
        path.stroke()
        white(alpha).setStroke()
        path.lineWidth = width
        path.stroke()
    }

    static func line(_ a: CGPoint, _ b: CGPoint, width: CGFloat, alpha: CGFloat, shadow: CGFloat = 0.42) {
        let path = UIBezierPath()
        path.move(to: a)
        path.addLine(to: b)
        stroke(path, width: width, alpha: alpha, shadow: shadow)
    }

    /// A round key: frost, a white ring, a hairline inner ring and four ticks.
    static func circleButton(center c: CGPoint, radius r: CGFloat, fill: CGFloat, border: CGFloat,
                             borderWidth: CGFloat, inner: CGFloat, innerInset: CGFloat, tick: CGFloat,
                             tickIn: CGFloat, tickOut: CGFloat, overall: CGFloat) {
        guard overall > 0.01, r > 2 else { return }
        let ring = UIBezierPath(arcCenter: c, radius: r, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
        if fill > 0.002 {
            white(fill * overall).setFill()
            ring.fill()
        }
        stroke(ring, width: borderWidth, alpha: border * overall)
        let innerR = r - innerInset
        if inner > 0.005, innerR > 6 {
            let path = UIBezierPath(arcCenter: c, radius: innerR, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
            white(inner * overall).setStroke()
            path.lineWidth = 0.8
            path.stroke()
        }
        if tick > 0.005 {
            let ticks = UIBezierPath()
            for (dx, dy) in [(0, -1), (1, 0), (0, 1), (-1, 0)] as [(CGFloat, CGFloat)] {
                ticks.move(to: CGPoint(x: c.x + dx * (r - tickIn), y: c.y + dy * (r - tickIn)))
                ticks.addLine(to: CGPoint(x: c.x + dx * (r + tickOut), y: c.y + dy * (r + tickOut)))
            }
            stroke(ticks, width: 1.1, alpha: tick * overall, shadow: 0.40, halo: 1.0)
        }
    }

    /// A right-angled frame, hollow when `fill` is 0, with optional corner marks outside it.
    static func frame(_ rect: CGRect, fill: CGFloat, border: CGFloat, width: CGFloat,
                      brackets: CGFloat = 0, overall: CGFloat = 1) {
        guard overall > 0.01, rect.width > 1, rect.height > 1 else { return }
        if fill > 0.002 {
            white(fill * overall).setFill()
            UIRectFill(rect)
        }
        stroke(UIBezierPath(rect: rect), width: width, alpha: border * overall, shadow: 0.44, halo: 1.3)
        guard brackets > 0.5 else { return }
        let outer = rect.insetBy(dx: -3, dy: -3)
        let marks = UIBezierPath()
        for (corner, dx, dy) in [
            (CGPoint(x: outer.minX, y: outer.minY), CGFloat(1), CGFloat(1)),
            (CGPoint(x: outer.maxX, y: outer.minY), -1, 1),
            (CGPoint(x: outer.minX, y: outer.maxY), 1, -1),
            (CGPoint(x: outer.maxX, y: outer.maxY), -1, -1),
        ] {
            marks.move(to: CGPoint(x: corner.x + dx * brackets, y: corner.y))
            marks.addLine(to: corner)
            marks.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * brackets))
        }
        stroke(marks, width: 1.2, alpha: border * overall, shadow: 0.42, halo: 1.1)
    }

    private static func sectorPath(_ c: CGPoint, _ rIn: CGFloat, _ rOut: CGFloat,
                                   _ start: CGFloat, _ sweep: CGFloat) -> UIBezierPath {
        let path = UIBezierPath()
        path.addArc(withCenter: c, radius: rOut, startAngle: rad(start), endAngle: rad(start + sweep), clockwise: true)
        path.addArc(withCenter: c, radius: rIn, startAngle: rad(start + sweep), endAngle: rad(start), clockwise: false)
        path.close()
        return path
    }

    /// A ring sector: 10% frost idle, 32% and a bright inner bar when chosen.
    static func sector(center c: CGPoint, inner rIn: CGFloat, outer rOut: CGFloat, start: CGFloat,
                       sweep: CGFloat, active: Bool, dim: Bool = false, overall: CGFloat) {
        guard overall > 0.01, rOut > rIn + 1, sweep > 0.5 else { return }
        let path = sectorPath(c, rIn, rOut, start, sweep)
        let scale: CGFloat = dim ? 0.55 : 1
        white((active ? 0.32 : 0.10) * overall * scale).setFill()
        path.fill()
        stroke(path, width: active ? 1.5 : 1.0, alpha: (active ? 1.0 : 0.64) * overall * scale)
        let mid = rad(start + sweep / 2)
        line(CGPoint(x: c.x + cos(mid) * (rOut - 3.8), y: c.y + sin(mid) * (rOut - 3.8)),
             CGPoint(x: c.x + cos(mid) * rOut, y: c.y + sin(mid) * rOut),
             width: 1.0, alpha: (active ? 1.0 : 0.68) * overall * scale, shadow: 0)
        guard active else { return }
        let inset = min(2.0, sweep * 0.12)
        let bar = UIBezierPath(arcCenter: c, radius: rIn + 2.5, startAngle: rad(start + inset),
                               endAngle: rad(start + sweep - inset), clockwise: true)
        bar.lineCapStyle = .butt
        bar.lineWidth = 2.3
        white(overall).setStroke()
        bar.stroke()
    }

    /// The pale red dashed band past a team's sector: release there to disband it.
    static func disbandSector(center c: CGPoint, inner rIn: CGFloat, outer rOut: CGFloat, start: CGFloat,
                              sweep: CGFloat, armed: Bool, overall: CGFloat) {
        guard overall > 0.01, rOut > rIn + 1, sweep > 0.5 else { return }
        let path = sectorPath(c, rIn, rOut, start, sweep)
        UIColor(red: 1, green: 0x5C / 255, blue: 0x6C / 255, alpha: (armed ? 0.46 : 0.22) * overall).setFill()
        path.fill()
        path.lineWidth = armed ? 1.5 : 1.15
        path.setLineDash([5, 3.5], count: 2, phase: 0)
        UIColor(red: 1, green: (armed ? 0xE6 : 0xC4) / 255, blue: (armed ? 0xEA : 0xCC) / 255,
                alpha: (armed ? 0.96 : 0.78) * overall).setStroke()
        path.stroke()
    }

    static func progressArc(center c: CGPoint, radius: CGFloat, start: CGFloat, sweep: CGFloat,
                            width: CGFloat, alpha: CGFloat) {
        guard alpha > 0.01, radius > 1, sweep > 0.5 else { return }
        let path = UIBezierPath(arcCenter: c, radius: radius, startAngle: rad(start), endAngle: rad(start + sweep),
                                clockwise: true)
        path.lineCapStyle = .butt
        shade(alpha * 0.45).setStroke()
        path.lineWidth = width + 1.2
        path.stroke()
        white(alpha).setStroke()
        path.lineWidth = width
        path.stroke()
    }

    static func dot(_ c: CGPoint, radius: CGFloat, alpha: CGFloat) {
        guard alpha > 0.01 else { return }
        shade(alpha * 0.45).setFill()
        UIBezierPath(arcCenter: c, radius: radius + 0.6, startAngle: 0, endAngle: 2 * .pi, clockwise: true).fill()
        white(alpha).setFill()
        UIBezierPath(arcCenter: c, radius: radius, startAngle: 0, endAngle: 2 * .pi, clockwise: true).fill()
    }

    // MARK: Lettering

    private static let textShadow: NSShadow = {
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.6)
        shadow.shadowOffset = CGSize(width: 0, height: 0.75)
        shadow.shadowBlurRadius = 2
        return shadow
    }()

    /// `text` centred on `c`. `mono` digits for numbers.
    static func text(_ text: String, _ c: CGPoint, size: CGFloat, alpha: CGFloat, bold: Bool = false,
                     mono: Bool = false, color: UIColor = .white) {
        guard !text.isEmpty, alpha > 0.01 else { return }
        let font = mono
            ? UIFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .medium)
            : UIFont.systemFont(ofSize: size, weight: bold ? .bold : .semibold)
        let string = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color.withAlphaComponent(alpha), .shadow: textShadow,
        ])
        let size = string.size()
        string.draw(at: CGPoint(x: c.x - size.width / 2, y: c.y - size.height / 2))
    }

    static func textWidth(_ text: String, size: CGFloat, bold: Bool = false) -> CGFloat {
        let font = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .semibold)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    // MARK: Icons, drawn in a box `r` from the centre

    private static func icon(_ path: UIBezierPath, _ alpha: CGFloat, width: CGFloat = 1.35) {
        stroke(path, width: width, alpha: alpha, shadow: 0.48, halo: 1.3)
    }

    static func iconX(_ c: CGPoint, _ r: CGFloat, width: CGFloat, alpha: CGFloat) {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: c.x - r, y: c.y - r))
        path.addLine(to: CGPoint(x: c.x + r, y: c.y + r))
        path.move(to: CGPoint(x: c.x + r, y: c.y - r))
        path.addLine(to: CGPoint(x: c.x - r, y: c.y + r))
        icon(path, alpha, width: width)
    }

    static func iconCheck(_ c: CGPoint, _ r: CGFloat, width: CGFloat, alpha: CGFloat) {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: c.x - r * 0.92, y: c.y + r * 0.06))
        path.addLine(to: CGPoint(x: c.x - r * 0.22, y: c.y + r * 0.72))
        path.addLine(to: CGPoint(x: c.x + r * 0.98, y: c.y - r * 0.68))
        icon(path, alpha, width: width)
    }

    static func iconAttackMove(_ c: CGPoint, _ r: CGFloat, alpha: CGFloat) {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: c.x - r, y: c.y + r * 0.7))
        path.addLine(to: CGPoint(x: c.x + r * 0.8, y: c.y - r * 0.8))
        path.move(to: CGPoint(x: c.x + r * 0.1, y: c.y - r * 0.8))
        path.addLine(to: CGPoint(x: c.x + r * 0.8, y: c.y - r * 0.8))
        path.addLine(to: CGPoint(x: c.x + r * 0.8, y: c.y - r * 0.1))
        icon(path, alpha)
    }

    static func iconForceFire(_ c: CGPoint, _ r: CGFloat, alpha: CGFloat) {
        let path = UIBezierPath(arcCenter: c, radius: r * 0.66, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
        for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] as [(CGFloat, CGFloat)] {
            path.move(to: CGPoint(x: c.x + dx * r, y: c.y + dy * r))
            path.addLine(to: CGPoint(x: c.x + dx * r * 0.35, y: c.y + dy * r * 0.35))
        }
        icon(path, alpha, width: 1.3)
    }

    static func iconForceMove(_ c: CGPoint, _ r: CGFloat, alpha: CGFloat) {
        let path = UIBezierPath()
        for top in [-0.5, 0.1] as [CGFloat] {
            path.move(to: CGPoint(x: c.x - r * 0.65, y: c.y + r * top))
            path.addLine(to: CGPoint(x: c.x, y: c.y + r * (top + 0.65)))
            path.addLine(to: CGPoint(x: c.x + r * 0.65, y: c.y + r * top))
        }
        icon(path, alpha)
    }

    static func iconGuard(_ c: CGPoint, _ r: CGFloat, alpha: CGFloat) {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: c.x, y: c.y - r))
        path.addLine(to: CGPoint(x: c.x + r * 0.8, y: c.y - r * 0.45))
        path.addLine(to: CGPoint(x: c.x + r * 0.65, y: c.y + r * 0.38))
        path.addLine(to: CGPoint(x: c.x, y: c.y + r))
        path.addLine(to: CGPoint(x: c.x - r * 0.65, y: c.y + r * 0.38))
        path.addLine(to: CGPoint(x: c.x - r * 0.8, y: c.y - r * 0.45))
        path.close()
        icon(path, alpha, width: 1.3)
    }

    static func iconRepair(_ c: CGPoint, _ r: CGFloat, alpha: CGFloat) {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: c.x - r * 0.72, y: c.y))
        path.addLine(to: CGPoint(x: c.x + r * 0.72, y: c.y))
        path.move(to: CGPoint(x: c.x, y: c.y - r * 0.72))
        path.addLine(to: CGPoint(x: c.x, y: c.y + r * 0.72))
        icon(path, alpha, width: 1.5)
    }

    static func iconSell(_ c: CGPoint, _ r: CGFloat, alpha: CGFloat) {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: c.x, y: c.y - r))
        path.addLine(to: CGPoint(x: c.x, y: c.y + r))
        path.move(to: CGPoint(x: c.x + r * 0.55, y: c.y - r * 0.55))
        path.addLine(to: CGPoint(x: c.x - r * 0.45, y: c.y - r * 0.55))
        path.addLine(to: CGPoint(x: c.x - r * 0.45, y: c.y))
        path.addLine(to: CGPoint(x: c.x + r * 0.45, y: c.y))
        path.addLine(to: CGPoint(x: c.x + r * 0.45, y: c.y + r * 0.55))
        path.addLine(to: CGPoint(x: c.x - r * 0.55, y: c.y + r * 0.55))
        icon(path, alpha)
    }

    static func iconPrimary(_ c: CGPoint, _ r: CGFloat, alpha: CGFloat) {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: c.x, y: c.y - r))
        path.addLine(to: CGPoint(x: c.x, y: c.y + r))
        path.move(to: CGPoint(x: c.x - r, y: c.y))
        path.addLine(to: CGPoint(x: c.x + r, y: c.y))
        path.move(to: CGPoint(x: c.x - r * 0.6, y: c.y - r * 0.6))
        path.addLine(to: CGPoint(x: c.x + r * 0.6, y: c.y + r * 0.6))
        path.move(to: CGPoint(x: c.x + r * 0.6, y: c.y - r * 0.6))
        path.addLine(to: CGPoint(x: c.x - r * 0.6, y: c.y + r * 0.6))
        icon(path, alpha)
    }
}
