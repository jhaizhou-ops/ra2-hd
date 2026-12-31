import UIKit

// Shared pieces of the touch HUD: palette, strings, JSON reading and the pure
// layout rules (Android's AimLayout.kt).

// MARK: - Palette

/// The HUD's colours, the original sidebar's: its text in the side's colour
/// (light blue for the Allies, yellow for the Soviets and Yuri), which also
/// rims and fills an active key, and amber for warnings and counts.
struct HudPalette: Equatable {
    /// `allied`, `soviet` or `yuri`.
    let side: String
    let accent: UIColor
    let text: UIColor
    let warning: UIColor

    private init(side: String, text: UInt32) {
        self.side = side
        accent = UIColor(argb: text)
        self.text = UIColor(argb: text)
        warning = UIColor(argb: 0xFFFF_B627)
    }

    /// `[Colors] SideText` of the built-in veraui.ini.
    static let allied = HudPalette(side: "allied", text: 0xFFA4_D2FF)
    static let soviet = HudPalette(side: "soviet", text: 0xFFFF_FF00)
    static let yuri = HudPalette(side: "yuri", text: 0xFFFF_FF00)

    static func forSide(_ side: String?) -> HudPalette {
        switch side {
        case "soviet": return .soviet
        case "yuri": return .yuri
        default: return .allied
        }
    }
}

extension UIColor {
    convenience init(argb: UInt32) {
        self.init(
            red: CGFloat((argb >> 16) & 0xFF) / 255,
            green: CGFloat((argb >> 8) & 0xFF) / 255,
            blue: CGFloat(argb & 0xFF) / 255,
            alpha: CGFloat((argb >> 24) & 0xFF) / 255)
    }
}

// MARK: - Strings (Android's values/touch_hud.xml and values-zh-rCN/touch_hud.xml)

enum HudText {
    static let chinese: Bool = {
        guard let language = Locale.preferredLanguages.first?.lowercased() else { return false }
        return language.hasPrefix("zh")
    }()

    private static func pick(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    static var chat: String { pick("Chat", "聊天") }
    static var alert: String { pick("Alert", "警报") }
    static var base: String { pick("Base", "基地") }
    static var confirm: String { pick("Confirm", "确认") }
    static var cancel: String { pick("Cancel", "取消") }
    static var selectAllType: String { pick("Same type", "选择同类") }
    static var select: String { pick("Select", "选择") }
    static var close: String { pick("Close", "关闭") }
    static var ready: String { pick("Ready", "就绪") }
    static var held: String { pick("On hold", "暂停") }
    static var repairSelected: String { pick("Repair selected building", "维修选中建筑") }
    static var sellSelected: String { pick("Sell selected building", "出售选中建筑") }
    static var primary: String { pick("Make primary factory", "设为主要工厂") }
    static var forceFire: String { pick("Force fire", "强制开火") }
    static var stop: String { pick("Stop", "停止") }
    static var guardOrder: String { pick("Guard", "警戒") }
    static var deploy: String { pick("Deploy", "部署") }
    static var scatter: String { pick("Scatter", "散开") }
    static var deselect: String { pick("Deselect", "取消选择") }
    static var send: String { pick("Send", "发送") }
    static var forceMove: String { pick("Force move", "强制移动") }
    static var waypoint: String { pick("Waypoints", "路径点") }
    static var team: String { pick("Make team", "编队") }
    static var join: String { pick("Join", "加入") }
    static var disband: String { pick("Disband", "解散") }

    static var gettingReady: String {
        pick("Getting ready. The first launch takes a little longer.", "正在准备画面，首次打开需要多等一会儿")
    }

    static var startupFailed: String {
        pick("The game could not start. Close the app and open it again.", "启动失败，请关掉应用后重新打开")
    }

    // The phone overlay (WhiteHud).
    static var squad: String { pick("SQD", "队") }
    static var squadSub: String { pick("", "SQD") }
    static var layout: String { pick("Layout", "布局") }
    static var attackMove: String { pick("A-move", "攻击移动") }
    static var repairShort: String { pick("Repair", "维修") }
    static var primaryShort: String { pick("Primary", "主厂") }
    static var sellShort: String { pick("Sell", "出售") }
    static var deselectShort: String { pick("Deselect", "取消") }
    static var editCancelKey: String { pick("Cancel ×", "取消 ×") }
    static var editSquadKey: String { pick("Team", "编队 队") }
    static var editSize: String { pick("Size", "圆钮直径") }
    static var editRing: String { pick("Ring", "编队环厚") }
    static var editIdle: String { pick("Idle", "待机透明") }
    static var save: String { pick("Save", "保存") }
    static var reset: String { pick("Reset", "重置") }
    static var aligned: String { pick("Aligned", "中线已吸附") }

    static func teamNumber(_ n: Int) -> String { chinese ? "第 \(n) 队" : "Team \(n)" }
    static func healthValues(_ hp: Int, _ max: Int) -> String {
        chinese ? "生命 \(hp) / \(max)" : "Health \(hp) / \(max)"
    }

    private static let grouping: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        return formatter
    }()

    static func money(_ amount: Int) -> String {
        let digits = grouping.string(from: NSNumber(value: amount)) ?? String(amount)
        return chinese ? "资金 \(digits)" : "$\(digits)"
    }

    /// A cameo's price, short enough for its bottom line.
    static func price(_ amount: Int) -> String { "$\(amount)" }
}

// MARK: - JSON reading, with org.json's opt* semantics

typealias Json = [String: Any]

extension Dictionary where Key == String, Value == Any {
    /// Missing or JSON null, like `JSONObject.isNull`.
    func isNull(_ key: String) -> Bool { self[key] == nil || self[key] is NSNull }

    func int(_ key: String, _ fallback: Int = 0) -> Int {
        switch self[key] {
        case let number as NSNumber: return number.intValue
        case let text as String: return Int(text) ?? Double(text).map { Int($0) } ?? fallback
        default: return fallback
        }
    }

    func double(_ key: String, _ fallback: Double = 0) -> Double {
        switch self[key] {
        case let number as NSNumber: return number.doubleValue
        case let text as String: return Double(text) ?? fallback
        default: return fallback
        }
    }

    func bool(_ key: String) -> Bool {
        switch self[key] {
        case let number as NSNumber: return CFGetTypeID(number) == CFBooleanGetTypeID() && number.boolValue
        case let text as String: return text.lowercased() == "true"
        default: return false
        }
    }

    func string(_ key: String, _ fallback: String = "") -> String {
        switch self[key] {
        case let text as String: return text
        case let number as NSNumber: return number.stringValue
        default: return fallback
        }
    }

    func object(_ key: String) -> Json? { self[key] as? Json }
    func array(_ key: String) -> [Any]? { self[key] as? [Any] }
    func objects(_ key: String) -> [Json] { (self[key] as? [Any])?.compactMap { $0 as? Json } ?? [] }
}

extension Array where Element == Any {
    func double(_ index: Int, _ fallback: Double = 0) -> Double {
        guard indices.contains(index), let number = self[index] as? NSNumber else { return fallback }
        return number.doubleValue
    }
    func int(_ index: Int, _ fallback: Int = 0) -> Int {
        guard indices.contains(index), let number = self[index] as? NSNumber else { return fallback }
        return number.intValue
    }
}

// MARK: - Aim row placement (AimLayout.kt)

/// Where the aimed building or superweapon icon is, as window fractions.
struct AimAnchor {
    let x: Double, y: Double, w: Double, h: Double
    let fieldX: Double, fieldY: Double, fieldW: Double, fieldH: Double
}

/// The aimed target's SHP rectangle in overlay points.
func aimTargetRect(_ anchor: AimAnchor, _ screenW: CGFloat, _ screenH: CGFloat) -> CGRect {
    CGRect(
        x: (anchor.x * screenW).rounded(), y: (anchor.y * screenH).rounded(),
        width: (anchor.w * screenW).rounded(), height: (anchor.h * screenH).rounded())
}

/// The confirm row's rectangle above the aimed target, always above it (the
/// target's SHP y decides the height), kept in the safe area and moved aside
/// from the corner controls, the minimap and the target itself where possible.
func aimRect(
    _ anchor: AimAnchor, screenW: CGFloat, screenH: CGFloat, rowW: CGFloat, rowH: CGFloat,
    insetLeft: CGFloat, insetRight: CGFloat, insetTop: CGFloat, margin: CGFloat,
    obstacles: [CGRect]
) -> CGRect {
    let target = aimTargetRect(anchor, screenW, screenH)
    let safeLeft = insetLeft + margin
    let maxLeft = max(screenW - insetRight - margin - rowW, safeLeft)
    let minTop = insetTop + margin
    let centerX = (target.minX + target.width / 2 - rowW / 2).rounded()
    let aboveTop = max(target.minY - rowH - margin, minTop)
    // Ordered and de-duplicated, like Kotlin's linkedSetOf.
    var xs: [CGFloat] = []
    func addX(_ x: CGFloat) { if !xs.contains(x) { xs.append(x) } }
    [centerX, safeLeft, maxLeft].forEach(addX)
    for obstacle in obstacles {
        addX(obstacle.minX - rowW - margin)
        addX(obstacle.maxX + margin)
    }
    addX(target.minX - rowW - margin)
    addX(target.maxX + margin)
    let ys = aboveTop == minTop ? [aboveTop] : [aboveTop, minTop]
    func clampX(_ x: CGFloat) -> CGFloat { min(max(x, safeLeft), maxLeft) }
    var best = CGRect(x: clampX(centerX), y: aboveTop, width: rowW, height: rowH)
    var bestScore = Double.greatestFiniteMagnitude
    for x in xs {
        for y in ys {
            let candidate = CGRect(x: clampX(x), y: max(y, minTop), width: rowW, height: rowH)
            var score = Double(abs(candidate.minX - centerX)) * 0.01
            for obstacle in obstacles { score += overlapArea(candidate, obstacle) }
            // Covering the target is worse than covering a control.
            score += overlapArea(candidate, target) * 4
            if score < bestScore {
                bestScore = score
                best = candidate
            }
        }
    }
    return best
}

private func overlapArea(_ a: CGRect, _ b: CGRect) -> Double {
    let width = max(min(a.maxX, b.maxX) - max(a.minX, b.minX), 0)
    let height = max(min(a.maxY, b.maxY) - max(a.minY, b.minY), 0)
    return Double(width * height)
}
