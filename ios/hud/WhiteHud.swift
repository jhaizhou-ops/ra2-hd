import UIKit

/// The phone's overlay (Android's Y700HudView, docs/zh-CN/tablet-touch-hud.md):
/// thin white frost and lines, nearly invisible at rest and solid while held.
/// Always shown: a small view distance tag at the top left and two round
/// keys at the left, Team and Cancel. On demand: the aimed building's ✓, the
/// selection's Deploy, Stop and Scatter, the mixed selection's type chips,
/// and the long press's order wheel. The engine still plays the battlefield
/// (`src/app/input/touch.rs`): taps, the select box and two-finger pan; it
/// has no pinch (`vera_ios_pinch_allowed`), the strip zooms. Nothing is drawn over or taken from the original sidebar.
final class WhiteHud: UIView {
    private unowned let gameView: UIView
    private let tracker = TouchTracker()
    private var foreground = false
    private var state: Json = [:]
    private var lastWire = ""
    private var playing = false
    private var pollTimer: Timer?
    private var lastSafeWire = ""
    private weak var chatDialog: UIAlertController?
    private var bitmaps: [String: UIImage?] = [:]
    private var waitingPictures = Set<String>()
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private let feel = UISelectionFeedbackGenerator()
    private let impact = UIImpactFeedbackGenerator(style: .medium)
    private let notice = UINotificationFeedbackGenerator()

    private var layoutSpec = WhiteHudLayout.load()
    /// The layout before the editor opened, for its Cancel.
    private var editSnapshot = WhiteHudLayout.defaults

    // MARK: Geometry (points), refreshed by `computeLayout`

    private var playfieldRight: CGFloat = 0
    private var groupCenter = CGPoint.zero, groupR: CGFloat = 0
    private var cancelCenter = CGPoint.zero, cancelR: CGFloat = 0
    private var chipRect = CGRect.zero
    private var barRect = CGRect.zero
    private var trackRect = CGRect.zero
    private var barKeys: [(BarKey, CGRect)] = []
    private var orderKeys: [(OrderKey, CGRect)] = []
    private var confirmRect = CGRect.null
    private var filterRects: [CGRect] = []
    private var filterIds: [String] = []
    private var infoRect = CGRect.null
    private var panel = EditorPanel()

    private enum BarKey { case base, alert, chat, layout, collapse }
    private enum OrderKey { case deploy, stop, scatter }

    // MARK: Interaction state

    /// What the overlay's own finger holds.
    private enum Held: Equatable {
        case none
        /// The touch that opened the view distance strip: its lift does nothing.
        case opened
        case fan
        case zoomTrack
        case tap(Target)
        case edit(EditDrag)
    }

    private enum Target: Equatable {
        case cancel, confirm, info
        case bar(BarKey)
        case order(OrderKey)
        case chip(Int)
    }

    private enum EditDrag: Equatable { case none, cancel, group, slider(Int) }

    private var held = Held.none
    private var heldInside = false
    private var heldPoint = CGPoint.zero
    private var editDragOffset = CGPoint.zero
    private var editTarget = 0  // 0 Cancel, 1 Team
    private var editing = false
    private var snapGuideX: CGFloat?

    private var zoomOpen = false
    private var zoomTouchedAt: CFTimeInterval = 0
    private var dragZoom: CGFloat?

    private struct FanItem {
        let slot: Int
        let add: Bool
        let label: String
        let center: CGFloat
        let step: CGFloat
    }

    private var fanItems: [FanItem] = []
    private var fanHover = -1
    private var fanHoverSince: CFTimeInterval = 0
    private var fanDisband = false
    private var fanJoin = false
    private var fanFinger = CGPoint.zero
    private var lastTeam: (slot: Int, at: CFTimeInterval)?

    private enum WheelContext { case units, building }
    private var wheelTouch: UITouch?
    private var wheelContext = WheelContext.units
    private var wheelCenter = CGPoint.zero
    private var wheelHold = CGPoint.zero
    private var wheelFinger = CGPoint.zero
    private var wheelSector = -1

    /// A lone battlefield finger resting, while a long press would open the wheel.
    private var restTouch: UITouch?
    private var restStart: CFTimeInterval = 0
    private var restPoint = CGPoint.zero

    // Eased in and out, 0...1.
    private var fanAnim: CGFloat = 0
    private var zoomAnim: CGFloat = 0
    private var wheelAnim: CGFloat = 0
    private var ordersAnim: CGFloat = 0

    private static let holdFeedback: CFTimeInterval = 0.11
    /// `LONG_PRESS` of `src/app/input/touch.rs`: the engine decides the long press.
    private static let longPress: CFTimeInterval = 0.4
    private static let joinHold: CFTimeInterval = 0.42
    private static let zoomCollapse: CFTimeInterval = 4.5
    private static let zoomLevels: [CGFloat] = [0.75, 1.0, 1.25]
    private static let tapSlop: CGFloat = 16
    private static let snap: CGFloat = 14

    // MARK: Life cycle

    init(gameView: UIView) {
        self.gameView = gameView
        super.init(frame: gameView.bounds)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        isMultipleTouchEnabled = false
        isHidden = true
        overrideUserInterfaceStyle = .dark
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func install() {
        frame = gameView.bounds
        gameView.addSubview(self)
        // wgpu's Metal layer joins the game view's layer later and would draw over it.
        layer.zPosition = 1
        tracker.gameView = gameView
        tracker.hud = self
        tracker.began = { [unowned self] touch in fingerBegan(touch) }
        tracker.moved = { [unowned self] touch in fingerMoved(touch) }
        tracker.ended = { [unowned self] touch, cancelled in fingerEnded(touch, cancelled: cancelled) }
        gameView.addGestureRecognizer(tracker)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(becameActive),
                           name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(resignedActive),
                           name: UIApplication.willResignActiveNotification, object: nil)
    }

    func uninstall() {
        setForeground(false)
        NotificationCenter.default.removeObserver(self)
        gameView.removeGestureRecognizer(tracker)
        removeFromSuperview()
    }

    func start() { setForeground(UIApplication.shared.applicationState == .active) }

    @objc private func becameActive() { setForeground(true) }
    @objc private func resignedActive() { setForeground(false) }

    private func setForeground(_ resumed: Bool) {
        foreground = resumed
        pollTimer?.invalidate()
        pollTimer = nil
        if resumed {
            lastWire = ""
            lastSafeWire = ""
            schedulePoll(after: 0)
        } else {
            resetGestures()
            if editing { closeEditor(save: false) }
            isHidden = true
            stopLink()
            chatDialog?.dismiss(animated: false)
            chatDialog = nil
        }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil && window != nil { setForeground(false) }
    }

    // MARK: Polling

    private func schedulePoll(after seconds: TimeInterval) {
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func poll() {
        guard foreground else { return }
        let wire = readState()
        if wire != lastWire {
            lastWire = wire
            state = wire.isEmpty ? [:] : ((try? JSONSerialization.jsonObject(with: Data(wire.utf8))) as? Json ?? [:])
            let nowPlaying = state.int("v") == 1 && state.bool("inGame")
            if playing && !nowPlaying { resetMatch() }
            playing = nowPlaying
            render()
        } else if !isHidden && !waitingPictures.isEmpty {
            setNeedsDisplay()
        }
        schedulePoll(after: playing && aiming ? 0.033 : playing ? 0.1 : 0.25)
    }

    private func readState() -> String {
        guard let pointer = vera_hud_state() else { return "" }
        defer { vera_hud_free_string(pointer) }
        return String(cString: pointer)
    }

    // MARK: Reading the state

    private var visible: Bool { foreground && playing && !state.bool("menu") }
    private var replay: Bool { state.bool("replay") }
    private var watching: Bool { state.bool("observer") || replay }
    private var aiming: Bool { !state.isNull("aim") }
    private var ownUnits: [Json] { state.objects("selection").filter { $0.bool("mine") && !$0.bool("building") } }
    private var ownBuilding: Json? { state.object("building") }
    private var deployable: Bool { ownUnits.contains { $0.bool("deploy") } }
    private func teamSize(_ slot: Int) -> Int { state.array("groups")?.int(slot - 1) ?? 0 }
    private var teamCount: Int { state.array("groups")?.count ?? 0 }
    private var zoomBase: CGFloat { CGFloat(max(state.double("zoomBase", 1), 0.1)) }
    /// The camera's zoom as a share of the zoom a match starts at.
    private var zoomShare: CGFloat { CGFloat(state.double("zoom", Double(zoomBase))) / zoomBase }

    private func render() {
        let show = visible
        if isHidden == show { isHidden = !show }
        if !show {
            resetGestures()
            if editing { closeEditor(save: false) }
            stopLink()
            return
        }
        if watching {
            if held == .fan { held = .none }
            abortWheel()
        }
        reportSafeArea()
        // The display link's next tick eases toward what this state shows (the
        // order row, the ✓): lay it out now, not at the next draw, which runs after
        // that tick and would leave the row eased toward the previous selection.
        computeLayout()
        needAnimation()
        setNeedsDisplay()
    }

    // MARK: Layout

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        reportSafeArea()
        setNeedsDisplay()
    }

    /// The original sidebar, in points, while the engine draws it.
    private func columnRect() -> CGRect? {
        guard let column = state.array("column"), column.count >= 4 else { return nil }
        return CGRect(x: column.double(0) * bounds.width, y: column.double(1) * bounds.height,
                      width: column.double(2) * bounds.width, height: column.double(3) * bounds.height)
    }

    private func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        min(max(value, low), max(low, high))
    }

    private func computeLayout() {
        let w = bounds.width, h = bounds.height
        guard w > 0, h > 0 else { return }
        let inset = safeAreaInsets
        if let column = columnRect(), column.minX > w * 0.45 {
            playfieldRight = column.minX
        } else {
            playfieldRight = w - inset.right
        }
        let pf = playfieldRight

        // The view distance tag, and the strip it opens into.
        let x0 = inset.left + 10
        chipRect = CGRect(x: x0, y: inset.top + 8, width: 58, height: 24)
        var keys: [(BarKey, String)] = [(.base, HudText.base), (.alert, HudText.alert)]
        if !replay { keys.append((.chat, HudText.chat)) }
        if !watching { keys.append((.layout, HudText.layout)) }
        let keyW: CGFloat = HudText.chinese ? 44 : 54
        let trackW: CGFloat = 132
        let collapseW: CGFloat = 30
        let barH: CGFloat = 32
        let barY = inset.top + 6
        let barW = min(trackW + keyW * CGFloat(keys.count) + collapseW, pf - x0 - 8)
        barRect = CGRect(x: x0, y: barY, width: barW, height: barH)
        trackRect = CGRect(x: x0, y: barY, width: trackW, height: barH)
        barKeys = []
        var kx = trackRect.maxX
        for (key, _) in keys {
            barKeys.append((key, CGRect(x: kx, y: barY, width: keyW, height: barH)))
            kx += keyW
        }
        barKeys.append((.collapse, CGRect(x: kx, y: barY, width: max(barRect.maxX - kx, collapseW), height: barH)))

        // The two round keys, inside the battlefield and the safe area.
        let spec = layoutSpec
        groupR = spec.groupD / 2
        groupCenter = CGPoint(
            x: clamp(inset.left + spec.groupX, inset.left + groupR + 6, pf - groupR - 8),
            y: clamp(h * spec.groupY, inset.top + groupR + 40, h - inset.bottom - groupR - 6))
        cancelR = spec.cancelD / 2
        cancelCenter = CGPoint(
            x: clamp(inset.left + spec.cancelX, inset.left + cancelR + 6, pf - cancelR - 8),
            y: clamp(h * spec.cancelY, inset.top + cancelR + 40, h - inset.bottom - cancelR - 6))

        // The selection's orders, in a row right of Cancel.
        orderKeys = []
        if !watching && !ownUnits.isEmpty {
            var list: [OrderKey] = []
            if deployable { list.append(.deploy) }
            list += [.stop, .scatter]
            let keyW: CGFloat = HudText.chinese ? 54 : 66, keyH: CGFloat = 30, gap: CGFloat = 8
            var x = cancelCenter.x + cancelR + 14
            let y = clamp(cancelCenter.y - keyH / 2, inset.top + 48, h - inset.bottom - keyH - 8)
            for key in list where x + keyW <= pf - 8 {
                orderKeys.append((key, CGRect(x: x, y: y, width: keyW, height: keyH)))
                x += keyW + gap
            }
        }

        // The aimed building's ✓, just under where it lands.
        confirmRect = .null
        if aiming && !watching {
            let size = CGSize(width: 68, height: 30)
            var anchor = CGPoint(x: pf / 2, y: h * 0.72)
            if let json = state.object("aimAt") {
                let target = aimTargetRect(AimAnchor(
                    x: json.double("x"), y: json.double("y"), w: json.double("w"), h: json.double("h"),
                    fieldX: json.double("fieldX"), fieldY: json.double("fieldY"),
                    fieldW: json.double("fieldW"), fieldH: json.double("fieldH")), w, h)
                anchor = CGPoint(x: target.midX, y: target.maxY + 12)
            }
            confirmRect = CGRect(
                x: clamp(anchor.x - size.width / 2, inset.left + 12, pf - size.width - 12),
                y: clamp(anchor.y, inset.top + 48, h - inset.bottom - size.height - 10),
                width: size.width, height: size.height)
        }

        // The mixed selection's type chips, along the bottom.
        filterRects = []
        filterIds = []
        let types = ownUnits
        if !watching && !aiming && types.count >= 2 && !editing {
            let shown = Array(types.prefix(8))
            let itemW: CGFloat = 46, itemH: CGFloat = 38, gap: CGFloat = 4
            let total = CGFloat(shown.count) * itemW + CGFloat(shown.count - 1) * gap
            let floorX = max(inset.left + 12, cancelCenter.x + cancelR + 10)
            let startX = clamp((pf - total) / 2, floorX, pf - total - 12)
            let top = h - inset.bottom - itemH - 6
            for (index, item) in shown.enumerated() {
                let x = startX + CGFloat(index) * (itemW + gap)
                guard x + itemW <= pf - 4 else { break }
                filterRects.append(CGRect(x: x, y: top, width: itemW, height: itemH))
                filterIds.append(item.string("id"))
            }
        }

        // What a long press on someone else's object showed.
        infoRect = .null
        if let info = state.object("info") {
            let lines = infoLines(info)
            let width = max(Glass.textWidth(lines.0, size: 12, bold: true),
                            Glass.textWidth(lines.1, size: 11)) + 44
            let y = (zoomOpen ? barRect.maxY : chipRect.maxY) + 10
            infoRect = CGRect(x: x0, y: y, width: min(width, pf - x0 - 8), height: 42)
        }

        if editing { panel.layout(in: CGRect(x: inset.left, y: inset.top, width: pf - inset.left, height: h)) }
    }

    private func infoLines(_ info: Json) -> (String, String) {
        (info.string("name", info.string("type")), HudText.healthValues(info.int("hp"), info.int("max")))
    }

    // MARK: The order wheel (the engine's long press, `vera_ios_long_press`)

    /// Takes the battlefield's long press that rests off the player's own
    /// objects while units or a building of theirs are selected.
    func claimLongPress() -> Bool {
        guard visible, !watching, !editing, !aiming, held == .none, wheelTouch == nil,
              tracker.battlefield.count == 1, let touch = tracker.battlefield.first
        else { return false }
        if !ownUnits.isEmpty {
            wheelContext = .units
        } else if ownBuilding != nil {
            wheelContext = .building
        } else {
            return false
        }
        computeLayout()
        wheelTouch = touch
        wheelHold = restTouch === touch ? restPoint : touch.location(in: self)
        wheelFinger = touch.location(in: self)
        let margin: CGFloat = 82
        let inset = safeAreaInsets
        wheelCenter = CGPoint(
            x: clamp(wheelHold.x, inset.left + margin, playfieldRight - margin),
            y: clamp(wheelHold.y, inset.top + margin, bounds.height - inset.bottom - margin))
        wheelSector = -1
        wheelAnim = 0
        restTouch = nil
        needAnimation()
        return true
    }

    private func fingerBegan(_ touch: UITouch) {
        if wheelTouch != nil, touch !== wheelTouch {
            // A second finger: the hand pans or pinches instead.
            abortWheel()
        }
        if tracker.battlefield.count == 1, visible, !watching, !aiming, !editing,
           !ownUnits.isEmpty || ownBuilding != nil {
            restTouch = touch
            restStart = CACurrentMediaTime()
            restPoint = touch.location(in: self)
            needAnimation()
        } else if restTouch != nil {
            restTouch = nil
            setNeedsDisplay()
        }
    }

    private func fingerMoved(_ touch: UITouch) {
        if touch === wheelTouch {
            wheelFinger = touch.location(in: self)
            let dx = wheelFinger.x - wheelCenter.x, dy = wheelFinger.y - wheelCenter.y
            var next = -1
            if hypot(dx, dy) >= 24 { next = abs(dy) >= abs(dx) ? (dy < 0 ? 0 : 2) : (dx > 0 ? 1 : 3) }
            if next != wheelSector {
                wheelSector = next
                if next >= 0 { feel.selectionChanged() }
            }
            setNeedsDisplay()
        } else if touch === restTouch {
            let point = touch.location(in: self)
            if hypot(point.x - restPoint.x, point.y - restPoint.y) > 12 {
                restTouch = nil
                setNeedsDisplay()
            }
        }
    }

    private func fingerEnded(_ touch: UITouch, cancelled: Bool) {
        if touch === restTouch {
            restTouch = nil
            setNeedsDisplay()
        }
        guard touch === wheelTouch else { return }
        let sector = wheelSector
        let context = wheelContext
        let hold = wheelHold
        wheelTouch = nil
        wheelSector = -1
        needAnimation()
        guard !cancelled, sector >= 0 else { return }
        switch context {
        case .units:
            let at = [Double(hold.x / max(bounds.width, 1)), Double(hold.y / max(bounds.height, 1))]
            switch sector {
            case 0: command("order", ["order": "attackMove", "at": at])
            case 1: command("order", ["order": "forceFire", "at": at])
            case 2: command("order", ["order": "forceMove", "at": at])
            default: command("order", ["order": "guard"])
            }
            impact.impactOccurred()
        case .building:
            switch sector {
            case 0: command("building", ["action": "repair"])
            case 1: if ownBuilding?.bool("factory") ?? false { command("building", ["action": "primary"]) }
            case 2: command("building", ["action": "sell"])
            default: command("deselect")
            }
            impact.impactOccurred()
        }
    }

    private func abortWheel() {
        guard wheelTouch != nil else { return }
        wheelTouch = nil
        wheelSector = -1
        needAnimation()
    }

    // MARK: Touch routing

    /// Only the overlay's own controls take a touch; the rest fall through to
    /// the battlefield. A second finger joins the first one's target.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled, alpha > 0.01 else { return nil }
        if let event, event.buttonMask.contains(.secondary) || event.buttonMask.contains(.button(3)) {
            return nil
        }
        if editing { return self }
        if !tracker.battlefield.isEmpty { return nil }
        if !tracker.overlay.isEmpty { return self }
        computeLayout()
        return control(at: point) != nil ? self : nil
    }

    private enum Control { case group, zoomTag, track, held(Target) }

    private func control(at p: CGPoint) -> Control? {
        guard p.x < playfieldRight else { return nil }
        if zoomOpen || zoomAnim > 0.5 {
            if barRect.insetBy(dx: 0, dy: -6).contains(p) {
                if trackRect.insetBy(dx: 0, dy: -6).contains(p) { return replay ? nil : .track }
                for (key, rect) in barKeys where rect.insetBy(dx: 0, dy: -6).contains(p) {
                    if key == .alert && state.array("alert") == nil { return nil }
                    return .held(.bar(key))
                }
            }
        } else if chipRect.insetBy(dx: -6, dy: -6).contains(p) {
            return .zoomTag
        }
        if !watching {
            if hypot(p.x - groupCenter.x, p.y - groupCenter.y) <= groupR + 4 { return .group }
            if held != .fan, fanAnim < 0.15, hypot(p.x - cancelCenter.x, p.y - cancelCenter.y) <= cancelR + 4 {
                return .held(.cancel)
            }
            if !confirmRect.isNull, confirmRect.insetBy(dx: -8, dy: -8).contains(p) { return .held(.confirm) }
            if ordersAnim > 0.2, fanAnim < 0.15 {
                for (key, rect) in orderKeys where rect.insetBy(dx: -3, dy: -6).contains(p) { return .held(.order(key)) }
            }
            for (index, rect) in filterRects.enumerated() where rect.insetBy(dx: -2, dy: -4).contains(p) {
                return .held(.chip(index))
            }
        }
        if !infoRect.isNull, infoRect.contains(p) { return .held(.info) }
        return nil
    }

    private func rect(of target: Target) -> CGRect? {
        switch target {
        case .cancel:
            return CGRect(x: cancelCenter.x - cancelR, y: cancelCenter.y - cancelR, width: cancelR * 2, height: cancelR * 2)
        case .confirm: return confirmRect.isNull ? nil : confirmRect
        case .info: return infoRect.isNull ? nil : infoRect
        case let .bar(key): return barKeys.first { $0.0 == key }?.1
        case let .order(key): return orderKeys.first { $0.0 == key }?.1
        case let .chip(index): return filterRects.indices.contains(index) ? filterRects[index] : nil
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let point = touch.location(in: self)
        computeLayout()
        if editing {
            editBegan(point)
            return
        }
        guard held == .none else { return }
        switch control(at: point) {
        case .group:
            rebuildFan()
            held = .fan
            fanHover = -1
            fanDisband = false
            fanJoin = false
            fanFinger = point
            feel.selectionChanged()
        case .zoomTag:
            zoomOpen = true
            zoomTouchedAt = CACurrentMediaTime()
            held = .opened
            feel.selectionChanged()
        case .track:
            held = .zoomTrack
            zoomTouchedAt = CACurrentMediaTime()
            dragZoom(to: point.x)
        case let .held(target):
            held = .tap(target)
            heldInside = true
            if case .bar = target { zoomTouchedAt = CACurrentMediaTime() }
        case nil:
            break
        }
        heldPoint = point
        needAnimation()
        setNeedsDisplay()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let point = touch.location(in: self)
        if editing {
            editMoved(point)
            return
        }
        switch held {
        case .fan:
            updateFan(point)
        case .zoomTrack:
            dragZoom(to: point.x)
        case let .tap(target):
            if let rect = rect(of: target) {
                let inside = target == .cancel
                    ? hypot(point.x - cancelCenter.x, point.y - cancelCenter.y) <= cancelR + Self.tapSlop
                    : rect.insetBy(dx: -Self.tapSlop, dy: -Self.tapSlop).contains(point)
                heldInside = inside
            }
        default:
            break
        }
        setNeedsDisplay()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if editing {
            editEnded()
            return
        }
        switch held {
        case .fan: commitFan()
        case .zoomTrack:
            dragZoom = nil
            zoomTouchedAt = CACurrentMediaTime()
        case let .tap(target): if heldInside { fire(target) }
        default: break
        }
        held = .none
        heldInside = false
        needAnimation()
        setNeedsDisplay()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if editing {
            editEnded()
            return
        }
        held = .none
        heldInside = false
        dragZoom = nil
        needAnimation()
        setNeedsDisplay()
    }

    private func fire(_ target: Target) {
        switch target {
        case .cancel:
            command(aiming ? "cancelAim" : "deselect")
            feel.selectionChanged()
        case .confirm:
            command("confirm")
            notice.notificationOccurred(.success)
        case .info:
            command("closeInfo")
        case let .bar(key):
            zoomTouchedAt = CACurrentMediaTime()
            switch key {
            case .base: command("base")
            case .alert: command("event")
            case .chat: openChat()
            case .layout: openEditor()
            case .collapse: zoomOpen = false
            }
            feel.selectionChanged()
        case let .order(key):
            switch key {
            case .deploy: command("order", ["order": "deploy"])
            case .stop: command("order", ["order": "stop"])
            case .scatter: command("order", ["order": "scatter"])
            }
            feel.selectionChanged()
        case let .chip(index):
            if filterIds.indices.contains(index) { command("selectType", ["id": filterIds[index]]) }
            feel.selectionChanged()
        }
    }

    private func resetGestures() {
        held = .none
        heldInside = false
        dragZoom = nil
        fanHover = -1
        fanDisband = false
        fanJoin = false
        wheelTouch = nil
        wheelSector = -1
        restTouch = nil
    }

    // MARK: View distance

    /// The track's x for a share of the start zoom, 0.75 at the left to 1.25 at the right.
    private func trackX(_ share: CGFloat) -> CGFloat {
        let left = trackRect.minX + 16, right = trackRect.maxX - 16
        return left + (right - left) * clamp((share - 0.75) / 0.5, 0, 1)
    }

    /// A drag on the track: the knob follows, caught by the three marks, and
    /// the zoom eases to the nearest one.
    private func dragZoom(to x: CGFloat) {
        let left = trackRect.minX + 16, right = trackRect.maxX - 16
        let t = clamp((x - left) / max(right - left, 1), 0, 1)
        let nearest = t < 0.28 ? 0 : t > 0.72 ? 2 : 1
        let mark = CGFloat(nearest) * 0.5
        dragZoom = 0.75 + 0.5 * (abs(t - mark) < 0.19 ? mark : t)
        zoomTouchedAt = CACurrentMediaTime()
        let level = Self.zoomLevels[nearest]
        if abs(zoomShare - level) > 0.01 {
            command("zoom", ["to": Double(zoomBase * level)])
            // Shown at once; the next state confirms it.
            state["zoom"] = NSNumber(value: Double(zoomBase * level))
            feel.selectionChanged()
        }
    }

    private static func shareLabel(_ share: CGFloat) -> String {
        let rounded = (share * 100).rounded() / 100
        var text = String(format: "%.2f", Double(rounded))
        if text.hasSuffix("0") { text.removeLast() }
        return text + "×"
    }

    // MARK: Team ring

    private var fanInner: CGFloat { groupR + 7 }
    private var fanOuter: CGFloat { fanInner + layoutSpec.ring }

    /// Two teams or fewer: 01 at twelve, 02 at three, + at six (nine stays
    /// empty). More: every team and + around the whole circle from twelve.
    private func rebuildFan() {
        fanItems = []
        let slots = Array(1...max(teamCount, 1))
        let populated = slots.filter { teamSize($0) > 0 }
        let empty = slots.filter { teamSize($0) == 0 }
        func label(_ slot: Int) -> String { String(format: "%02d", slot) }
        if populated.count <= 2 {
            var s0 = 1, s1 = 2
            if !populated.allSatisfy({ $0 <= 2 }) {
                s0 = populated[0]
                s1 = populated.count >= 2 ? populated[1] : (s0 == 1 ? 2 : 1)
            }
            let add = empty.first { $0 != s0 && $0 != s1 } ?? 3
            fanItems = [
                FanItem(slot: s0, add: false, label: label(s0), center: -90, step: 90),
                FanItem(slot: s1, add: false, label: label(s1), center: 0, step: 90),
                FanItem(slot: add, add: true, label: "+", center: 90, step: 90),
            ]
            return
        }
        let total = populated.count + (empty.isEmpty ? 0 : 1)
        let step = 360 / CGFloat(total)
        for (index, slot) in populated.enumerated() {
            fanItems.append(FanItem(slot: slot, add: false, label: label(slot), center: -90 + CGFloat(index) * step, step: step))
        }
        if let first = empty.first {
            fanItems.append(FanItem(slot: first, add: true, label: "+", center: -90 + CGFloat(populated.count) * step, step: step))
        }
    }

    /// The signed angle from `mid` to `angle`, in -180..<180: no seam at nine o'clock.
    private static func wrapDelta(_ angle: CGFloat, _ mid: CGFloat) -> CGFloat {
        let d = (angle - mid).truncatingRemainder(dividingBy: 360)
        return (d + 540).truncatingRemainder(dividingBy: 360) - 180
    }

    private func updateFan(_ point: CGPoint) {
        fanFinger = point
        let dx = point.x - groupCenter.x, dy = point.y - groupCenter.y
        let distance = hypot(dx, dy)
        guard distance >= fanInner - 6 else {
            fanHover = -1
            fanDisband = false
            fanJoin = false
            return
        }
        let degrees = atan2(dy, dx) * 180 / .pi
        var best = -1
        var bestDelta = CGFloat.greatestFiniteMagnitude
        for (index, item) in fanItems.enumerated() {
            let delta = abs(Self.wrapDelta(degrees, item.center))
            if delta <= item.step / 2 && delta < bestDelta {
                best = index
                bestDelta = delta
            }
        }
        guard best >= 0 else {
            fanHover = -1
            fanDisband = false
            fanJoin = false
            return
        }
        let item = fanItems[best]
        let populated = !item.add && teamSize(item.slot) > 0
        if best != fanHover {
            fanHover = best
            fanHoverSince = CACurrentMediaTime()
            fanDisband = false
            fanJoin = false
            feel.selectionChanged()
            needAnimation()
        }
        // Only a team that exists has the disband band.
        let disband = populated && distance > fanOuter + 2
        if disband != fanDisband {
            fanDisband = disband
            if disband {
                fanJoin = false
                impact.impactOccurred()
            }
        }
    }

    private func commitFan() {
        let hover = fanHover
        let disband = fanDisband
        let join = fanJoin
        fanHover = -1
        fanDisband = false
        fanJoin = false
        guard fanItems.indices.contains(hover) else { return }
        let item = fanItems[hover]
        let populated = !item.add && teamSize(item.slot) > 0
        let units = !ownUnits.isEmpty
        if disband && populated {
            command("group", ["n": item.slot, "clear": true])
            notice.notificationOccurred(.warning)
        } else if join && populated && units {
            command("group", ["n": item.slot, "add": true])
            notice.notificationOccurred(.success)
        } else if !populated {
            guard units else { return }
            command("group", ["n": item.slot, "assign": true])
            notice.notificationOccurred(.success)
        } else {
            let now = CACurrentMediaTime()
            let center = lastTeam.map { $0.slot == item.slot && now - $0.at < 1.2 } ?? false
            command("group", center ? ["n": item.slot, "center": true] : ["n": item.slot])
            lastTeam = center ? nil : (item.slot, now)
            feel.selectionChanged()
        }
    }

    // MARK: Layout editor

    private func openEditor() {
        editSnapshot = layoutSpec
        editing = true
        editTarget = 0
        held = .none
        zoomOpen = false
        abortWheel()
        restTouch = nil
        impact.impactOccurred()
        setNeedsDisplay()
    }

    private func closeEditor(save: Bool) {
        if save {
            layoutSpec.save()
            notice.notificationOccurred(.success)
        } else {
            layoutSpec = editSnapshot
        }
        editing = false
        held = .none
        snapGuideX = nil
        setNeedsDisplay()
    }

    private func editBegan(_ p: CGPoint) {
        held = .edit(.none)
        snapGuideX = nil
        if hypot(p.x - cancelCenter.x, p.y - cancelCenter.y) <= cancelR + 8 {
            editTarget = 0
            held = .edit(.cancel)
            editDragOffset = CGPoint(x: p.x - cancelCenter.x, y: p.y - cancelCenter.y)
        } else if hypot(p.x - groupCenter.x, p.y - groupCenter.y) <= groupR + 8 {
            editTarget = 1
            held = .edit(.group)
            editDragOffset = CGPoint(x: p.x - groupCenter.x, y: p.y - groupCenter.y)
        } else if panel.cancelTab.contains(p) {
            editTarget = 0
        } else if panel.groupTab.contains(p) {
            editTarget = 1
        } else if let row = panel.rows.firstIndex(where: { $0.contains(p) }) {
            held = .edit(.slider(row))
            applySlider(row, p.x)
        } else if panel.save.contains(p) {
            closeEditor(save: true)
            return
        } else if panel.reset.contains(p) {
            layoutSpec = WhiteHudLayout.defaults
            impact.impactOccurred()
        } else if panel.cancel.contains(p) {
            closeEditor(save: false)
            return
        } else {
            return
        }
        feel.selectionChanged()
        setNeedsDisplay()
    }

    private func editMoved(_ p: CGPoint) {
        guard case let .edit(drag) = held else { return }
        let inset = safeAreaInsets
        let h = bounds.height
        switch drag {
        case .cancel, .group:
            let moving = drag == .cancel
            let r = moving ? cancelR : groupR
            let other = moving ? groupCenter : cancelCenter
            var x = p.x - editDragOffset.x
            let y = p.y - editDragOffset.y
            if abs(x - other.x) <= Self.snap {
                if snapGuideX == nil { feel.selectionChanged() }
                x = other.x
                snapGuideX = other.x
            } else {
                snapGuideX = nil
            }
            x = clamp(x, inset.left + r + 6, playfieldRight - r - 8)
            let cy = clamp(y, inset.top + r + 40, h - inset.bottom - r - 6)
            if moving {
                layoutSpec.cancelX = x - inset.left
                layoutSpec.cancelY = cy / max(h, 1)
            } else {
                layoutSpec.groupX = x - inset.left
                layoutSpec.groupY = cy / max(h, 1)
            }
        case let .slider(row):
            applySlider(row, p.x)
        case .none:
            break
        }
        computeLayout()
        setNeedsDisplay()
    }

    private func editEnded() {
        held = .none
        snapGuideX = nil
        setNeedsDisplay()
    }

    private func applySlider(_ row: Int, _ x: CGFloat) {
        let track = panel.tracks[row]
        let t = clamp((x - track.minX) / max(track.width, 1), 0, 1)
        let r = WhiteHudLayout.self
        switch row {
        case 0:
            let value = (r.minD + t * (r.maxD - r.minD)).rounded()
            if editTarget == 0 { layoutSpec.cancelD = value } else { layoutSpec.groupD = value }
        case 1:
            layoutSpec.ring = (r.minRing + t * (r.maxRing - r.minRing)).rounded()
        default:
            let value = ((r.minIdle + t * (r.maxIdle - r.minIdle)) * 100).rounded() / 100
            if editTarget == 0 { layoutSpec.cancelIdle = value } else { layoutSpec.groupIdle = value }
        }
    }

    // MARK: Animation

    /// Runs the display link while anything eases, waits or charges.
    private func needAnimation() {
        guard !isHidden else { return }
        if link == nil {
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
            lastTick = 0
        }
        link?.isPaused = false
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    private static func step(_ value: CGFloat, to target: CGFloat, by delta: CGFloat) -> CGFloat {
        abs(value - target) <= delta ? target : value + (target > value ? delta : -delta)
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastTick > 0 ? CGFloat(min(0.05, now - lastTick)) : 0.016
        lastTick = now
        var busy = false
        var dirty = false

        if zoomOpen && held != .zoomTrack && !editing {
            if CACurrentMediaTime() - zoomTouchedAt >= Self.zoomCollapse {
                zoomOpen = false
                dirty = true
            } else {
                busy = true
            }
        }
        // A team held long enough with units selected: they join it.
        if held == .fan, fanItems.indices.contains(fanHover), !fanDisband, !fanJoin, !ownUnits.isEmpty {
            let item = fanItems[fanHover]
            if !item.add && teamSize(item.slot) > 0 {
                if CACurrentMediaTime() - fanHoverSince >= Self.joinHold {
                    fanJoin = true
                    impact.impactOccurred()
                } else {
                    busy = true
                }
                dirty = true
            }
        }
        if restTouch != nil {
            let rested = CACurrentMediaTime() - restStart
            if rested < Self.longPress + 0.05 {
                busy = true
                if rested >= Self.holdFeedback { dirty = true }
            } else {
                restTouch = nil
                dirty = true
            }
        }

        func ease(_ value: inout CGFloat, _ target: CGFloat, _ rate: CGFloat) {
            guard value != target else { return }
            value = Self.step(value, to: target, by: dt * rate)
            dirty = true
            busy = true
        }
        ease(&fanAnim, !editing && held == .fan ? 1 : 0, 13)
        ease(&zoomAnim, !editing && zoomOpen ? 1 : 0, 11)
        ease(&wheelAnim, wheelTouch != nil ? 1 : 0, 13)
        ease(&ordersAnim, !editing && !orderKeys.isEmpty && !aiming && held != .fan ? 1 : 0, 10)
        if dirty { setNeedsDisplay() }
        if !busy { link.isPaused = true }
    }

    // MARK: Drawing

    override func draw(_ rect: CGRect) {
        guard visible else { return }
        computeLayout()
        UIGraphicsGetCurrentContext()?.clip(to: CGRect(x: 0, y: 0, width: playfieldRight, height: bounds.height))
        if editing {
            drawRoundKeys()
            drawEditor()
            return
        }
        drawHoldRing()
        drawZoom()
        drawInfo()
        if !watching {
            drawRoundKeys()
            drawOrders()
            drawConfirm()
            drawChips()
            drawFan()
            drawWheel()
        }
    }

    private func pressed(_ target: Target) -> Bool { held == .tap(target) && heldInside }

    private func drawHoldRing() {
        guard restTouch != nil, wheelTouch == nil else { return }
        let rested = CACurrentMediaTime() - restStart
        guard rested >= Self.holdFeedback else { return }
        let p = CGFloat(min(1, (rested - Self.holdFeedback) / (Self.longPress - Self.holdFeedback)))
        Glass.progressArc(center: restPoint, radius: 18, start: -90, sweep: 360 * p, width: 1.8, alpha: 0.9)
    }

    private func drawZoom() {
        let share = dragZoom ?? zoomShare
        if zoomAnim <= 0.02 {
            Glass.frame(chipRect, fill: 0.04, border: 0.34, width: 0.95)
            Glass.text(Self.shareLabel(share) + " ›", CGPoint(x: chipRect.midX, y: chipRect.midY),
                       size: 10.5, alpha: 0.72, mono: true)
            return
        }
        let a = zoomAnim
        let width = chipRect.width + (barRect.width - chipRect.width) * a
        let height = chipRect.height + (barRect.height - chipRect.height) * a
        Glass.frame(CGRect(x: barRect.minX, y: barRect.minY, width: width, height: height),
                    fill: 0.10, border: 0.62, width: 1)
        guard a > 0.55 else { return }
        let ca = (a - 0.55) / 0.45
        let cy = trackRect.midY
        let left = trackX(0.75), right = trackX(1.25)
        let trackAlpha: CGFloat = replay ? 0.4 : 1
        Glass.line(CGPoint(x: left, y: cy + 5), CGPoint(x: right, y: cy + 5), width: 1.1,
                   alpha: 0.38 * ca * trackAlpha, shadow: 0.3)
        let nearest = Self.zoomLevels.enumerated().min { abs($0.1 - share) < abs($1.1 - share) }?.0 ?? 1
        for (index, level) in Self.zoomLevels.enumerated() {
            let x = trackX(level)
            let active = index == nearest
            Glass.line(CGPoint(x: x, y: cy + 2), CGPoint(x: x, y: cy + 8), width: active ? 1.5 : 1,
                       alpha: (active ? 1 : 0.45) * ca * trackAlpha, shadow: 0.3)
            Glass.text(Self.shareLabel(level).dropLast().description, CGPoint(x: x, y: cy - 6), size: 9,
                       alpha: (active ? 1 : 0.55) * ca * trackAlpha, bold: active, mono: true)
        }
        let knob = trackX(share)
        let k: CGFloat = dragZoom != nil ? 3.8 : 3
        Glass.frame(CGRect(x: knob - k, y: cy + 5 - k, width: k * 2, height: k * 2), fill: 0.9, border: 1,
                    width: 1, overall: ca * trackAlpha)
        let labels: [BarKey: String] = [.base: HudText.base, .alert: HudText.alert, .chat: HudText.chat,
                                        .layout: HudText.layout, .collapse: "‹"]
        for (key, rect) in barKeys {
            Glass.line(CGPoint(x: rect.minX, y: rect.minY + 5), CGPoint(x: rect.minX, y: rect.maxY - 5),
                       width: 0.8, alpha: 0.30 * ca, shadow: 0)
            let down = pressed(.bar(key))
            if down { Glass.frame(rect, fill: 0.28, border: 0.95, width: 1, overall: ca) }
            let off = key == .alert && state.array("alert") == nil
            Glass.text(labels[key] ?? "", CGPoint(x: rect.midX, y: rect.midY), size: 11,
                       alpha: (down ? 1 : off ? 0.35 : 0.86) * ca, bold: down)
        }
    }

    private func drawInfo() {
        guard !infoRect.isNull, let info = state.object("info") else { return }
        let down = pressed(.info)
        Glass.frame(infoRect, fill: down ? 0.2 : 0.08, border: 0.7, width: 1)
        let lines = infoLines(info)
        let textX = infoRect.minX + (infoRect.width - 26) / 2
        Glass.text(lines.0, CGPoint(x: textX, y: infoRect.minY + 13), size: 12, alpha: 0.95, bold: true)
        Glass.text(lines.1, CGPoint(x: textX, y: infoRect.minY + 29), size: 11, alpha: 0.8)
        Glass.iconX(CGPoint(x: infoRect.maxX - 14, y: infoRect.midY), 4.5, width: 1.3, alpha: 0.85)
    }

    private func drawRoundKeys() {
        let spec = layoutSpec
        let defaults = WhiteHudLayout.defaults
        // Cancel fades to 14% while the team ring is open.
        let cancelOverall = editing ? 1 : 1 - 0.86 * fanAnim
        let cDown = (!editing && pressed(.cancel)) || (editing && editTarget == 0)
        let cScale = spec.cancelIdle / defaults.cancelIdle
        Glass.circleButton(
            center: cancelCenter, radius: cancelR,
            fill: cDown ? (editing ? 0.2 : 0.28) : clamp(0.03 * cScale, 0.01, 0.14),
            border: cDown ? 0.98 : spec.cancelIdle, borderWidth: cDown ? 1.5 : 1.2,
            inner: cDown ? 0.36 : clamp(0.11 * cScale, 0.05, 0.3), innerInset: 5,
            tick: cDown ? 0.95 : clamp(0.45 * cScale, 0.18, 0.85), tickIn: 2, tickOut: 5, overall: cancelOverall)
        Glass.iconX(cancelCenter, clamp(spec.cancelD * 0.135, 6.5, 14), width: cDown ? 2 : 1.55,
                    alpha: (cDown ? 1 : clamp(0.62 * cScale, 0.28, 0.95)) * cancelOverall)

        let gDown = held == .fan || (editing && editTarget == 1)
        let gScale = spec.groupIdle / defaults.groupIdle
        Glass.circleButton(
            center: groupCenter, radius: groupR,
            fill: gDown ? 0.24 : clamp(0.03 * gScale, 0.01, 0.14),
            border: gDown ? 0.96 : spec.groupIdle, borderWidth: gDown ? 1.5 : 1.2,
            inner: gDown ? 0.34 : clamp(0.11 * gScale, 0.05, 0.3), innerInset: 4.5,
            tick: gDown ? 0.95 : clamp(0.45 * gScale, 0.18, 0.85), tickIn: 2, tickOut: 4.5, overall: 1)
        let ratio = spec.groupD / defaults.groupD
        let sub = HudText.squadSub
        let mainY = groupCenter.y - (sub.isEmpty ? 0 : 4 * ratio)
        Glass.text(HudText.squad, CGPoint(x: groupCenter.x, y: mainY), size: clamp(15 * ratio, 11, 22),
                   alpha: gDown ? 1 : clamp(0.62 * gScale, 0.28, 0.95), bold: gDown, mono: sub.isEmpty)
        if !sub.isEmpty {
            Glass.text(sub, CGPoint(x: groupCenter.x, y: groupCenter.y + 10 * ratio), size: clamp(8 * ratio, 6.8, 11.5),
                       alpha: gDown ? 0.82 : clamp(0.42 * gScale, 0.18, 0.78), mono: true)
        }
        // A dot per team along the bottom inner arc.
        guard !editing, held != .fan else { return }
        let teams = (1...max(teamCount, 1)).filter { teamSize($0) > 0 }.count
        guard teams > 0 else { return }
        let dots = min(5, teams)
        let start: CGFloat = 90 - CGFloat(dots - 1) * 6
        for index in 0..<dots {
            let angle = Glass.rad(start + CGFloat(index) * 12)
            Glass.dot(CGPoint(x: groupCenter.x + cos(angle) * (groupR - 7), y: groupCenter.y + sin(angle) * (groupR - 7)),
                      radius: 1.3, alpha: 0.72)
        }
    }

    private func drawOrders() {
        guard ordersAnim > 0.02 else { return }
        let labels: [OrderKey: String] = [.deploy: HudText.deploy, .stop: HudText.stop, .scatter: HudText.scatter]
        for (key, rect) in orderKeys {
            let down = pressed(.order(key))
            Glass.frame(rect, fill: down ? 0.14 : 0, border: down ? 1 : 0.9, width: 1.35, brackets: 4,
                        overall: ordersAnim)
            Glass.text(labels[key] ?? "", CGPoint(x: rect.midX, y: rect.midY), size: 11.5,
                       alpha: (down ? 1 : 0.94) * ordersAnim, bold: down)
        }
    }

    private func drawConfirm() {
        guard !confirmRect.isNull else { return }
        let down = pressed(.confirm)
        Glass.frame(confirmRect, fill: down ? 0.14 : 0, border: 1, width: 1.4, brackets: 4)
        Glass.iconCheck(CGPoint(x: confirmRect.midX, y: confirmRect.midY), 6.5, width: 1.8, alpha: 1)
    }

    private func drawChips() {
        let types = ownUnits
        for (index, rect) in filterRects.enumerated() {
            let down = pressed(.chip(index))
            Glass.frame(rect, fill: down ? 0.22 : 0.05, border: down ? 0.96 : 0.48, width: 1)
            let item = types.first { $0.string("id") == filterIds[index] } ?? [:]
            if let image = picture(filterIds[index]) {
                image.draw(in: rect.insetBy(dx: 3, dy: 3))
            } else {
                let name = item.string("name", filterIds[index])
                Glass.text(String(name.prefix(3)), CGPoint(x: rect.midX, y: rect.midY - 2), size: 9, alpha: 0.9)
            }
            Glass.text("×\(item.int("count", 1))", CGPoint(x: rect.maxX - 10, y: rect.maxY - 7), size: 8.5,
                       alpha: 0.96, bold: true, mono: true)
        }
    }

    private func drawFan() {
        guard fanAnim > 0.02 else { return }
        if fanItems.isEmpty { rebuildFan() }
        let a = fanAnim
        let scale = 0.76 + 0.24 * a
        let rIn = fanInner * scale, rOut = fanOuter * scale, rMid = (rIn + rOut) / 2
        let disIn = rOut + 5 * scale, disOut = rOut + 28 * scale
        let gap: CGFloat = 5
        let units = !ownUnits.isEmpty
        var hovered: FanItem?
        for (index, item) in fanItems.enumerated() {
            let populated = !item.add && teamSize(item.slot) > 0
            let over = index == fanHover
            let start = item.center - item.step / 2 + gap / 2
            let sweep = max(8, item.step - gap)
            if over && populated { hovered = item }
            Glass.sector(center: groupCenter, inner: rIn, outer: rOut, start: start, sweep: sweep, active: over,
                         dim: !populated && !units, overall: a)
            if over && populated && units && !fanDisband && !fanJoin {
                let charge = CACurrentMediaTime() - fanHoverSince
                if charge > 0.07 {
                    let p = CGFloat(min(1, (charge - 0.07) / (Self.joinHold - 0.07)))
                    Glass.progressArc(center: groupCenter, radius: rOut - 2, start: start + 1.5,
                                      sweep: max(1, (sweep - 3) * p), width: 2.2, alpha: a)
                }
            }
            let mid = Glass.rad(item.center)
            let c = CGPoint(x: groupCenter.x + cos(mid) * rMid, y: groupCenter.y + sin(mid) * rMid)
            if over && fanJoin {
                Glass.text(HudText.join, CGPoint(x: c.x, y: c.y - 5), size: 9.5, alpha: a, bold: true)
                Glass.text(item.label, CGPoint(x: c.x, y: c.y + 6.5), size: 9.5, alpha: a, bold: true, mono: true)
            } else if populated {
                Glass.text(item.label, CGPoint(x: c.x, y: c.y - 5), size: 11.5, alpha: (over ? 1 : 0.86) * a, bold: over, mono: true)
                Glass.text("×\(teamSize(item.slot))", CGPoint(x: c.x, y: c.y + 7), size: 8,
                           alpha: (over ? 0.92 : 0.62) * a, mono: true)
            } else if item.add {
                Glass.text("+", c, size: 16, alpha: (units ? (over ? 1 : 0.88) : 0.48) * a, bold: over, mono: true)
            } else {
                Glass.text(item.label, c, size: 11.5, alpha: (units ? (over ? 1 : 0.72) : 0.46) * a, bold: over, mono: true)
            }
        }
        if let item = hovered {
            let sweep = max(item.step - gap, 44)
            Glass.disbandSector(center: groupCenter, inner: disIn, outer: disOut, start: item.center - sweep / 2,
                                sweep: sweep, armed: fanDisband, overall: a)
            let mid = Glass.rad(item.center)
            let r = (disIn + disOut) / 2
            Glass.text(HudText.disband, CGPoint(x: groupCenter.x + cos(mid) * r, y: groupCenter.y + sin(mid) * r),
                       size: 10, alpha: (fanDisband ? 1 : 0.88) * a, bold: fanDisband,
                       color: fanDisband ? .white : UIColor(argb: 0xFFFF_E0E4))
        }
        // A thin line from the key towards the finger.
        let v = CGPoint(x: fanFinger.x - groupCenter.x, y: fanFinger.y - groupCenter.y)
        let length = hypot(v.x, v.y)
        let reach = disOut + 4
        let end = length > reach && length > 1
            ? CGPoint(x: groupCenter.x + v.x * reach / length, y: groupCenter.y + v.y * reach / length) : fanFinger
        let path = UIBezierPath()
        path.move(to: groupCenter)
        path.addLine(to: end)
        path.lineWidth = 1
        (fanDisband ? UIColor(red: 1, green: 0x9A / 255, blue: 0xA4 / 255, alpha: 0.85 * a) : Glass.white(0.5 * a)).setStroke()
        path.stroke()
    }

    private func drawWheel() {
        guard wheelAnim > 0.02 else { return }
        let a = wheelAnim
        let scale = 0.78 + 0.22 * a
        let rIn = 26 * scale, rOut = 78 * scale, hub = 18 * scale, rMid = (rIn + rOut) / 2
        let labels: [String]
        switch wheelContext {
        case .units: labels = [HudText.attackMove, HudText.forceFire, HudText.forceMove, HudText.guardOrder]
        case .building: labels = [HudText.repairShort, HudText.primaryShort, HudText.sellShort, HudText.deselectShort]
        }
        let factory = ownBuilding?.bool("factory") ?? false
        let mids: [CGFloat] = [-90, 0, 90, 180]
        for index in 0..<4 {
            let active = wheelSector == index
            let off = wheelContext == .building && index == 1 && !factory
            Glass.sector(center: wheelCenter, inner: rIn, outer: rOut, start: mids[index] - 42.5, sweep: 85,
                         active: active && !off, dim: off, overall: a)
            let mid = Glass.rad(mids[index])
            let c = CGPoint(x: wheelCenter.x + cos(mid) * rMid, y: wheelCenter.y + sin(mid) * rMid)
            let alpha = (active ? 1 : 0.82) * a * (off ? 0.45 : 1)
            let icon = CGPoint(x: c.x, y: c.y - 8)
            switch (wheelContext, index) {
            case (.units, 0): Glass.iconAttackMove(icon, 5.2, alpha: alpha)
            case (.units, 1): Glass.iconForceFire(icon, 5.2, alpha: alpha)
            case (.units, 2): Glass.iconForceMove(icon, 5.2, alpha: alpha)
            case (.units, _): Glass.iconGuard(icon, 5.2, alpha: alpha)
            case (.building, 0): Glass.iconRepair(icon, 5, alpha: alpha)
            case (.building, 1): Glass.iconPrimary(icon, 5.2, alpha: alpha)
            case (.building, 2): Glass.iconSell(icon, 5.2, alpha: alpha)
            case (.building, _): Glass.iconX(icon, 4.5, width: 1.35, alpha: alpha)
            }
            Glass.text(labels[index], CGPoint(x: c.x, y: c.y + 9), size: 10, alpha: alpha, bold: active)
        }
        let cancelling = wheelSector < 0
        Glass.circleButton(center: wheelCenter, radius: hub, fill: cancelling ? 0.22 : 0.04,
                           border: cancelling ? 0.96 : 0.6, borderWidth: cancelling ? 1.3 : 1, inner: 0,
                           innerInset: 0, tick: 0, tickIn: 0, tickOut: 0, overall: a)
        Glass.iconX(wheelCenter, 4.8, width: 1.4, alpha: (cancelling ? 1 : 0.72) * a)
        let dx = wheelFinger.x - wheelCenter.x, dy = wheelFinger.y - wheelCenter.y
        let length = hypot(dx, dy)
        let reach = rOut + 4
        let end = length > reach && length > 1
            ? CGPoint(x: wheelCenter.x + dx * reach / length, y: wheelCenter.y + dy * reach / length) : wheelFinger
        let path = UIBezierPath()
        path.move(to: wheelCenter)
        path.addLine(to: end)
        path.lineWidth = 1
        Glass.white(0.55 * a).setStroke()
        path.stroke()
    }

    private func drawEditor() {
        let spec = layoutSpec
        let h = bounds.height
        let inset = safeAreaInsets
        if editTarget == 1 || held == .edit(.slider(1)) {
            for r in [fanInner, fanOuter] {
                let ring = UIBezierPath(arcCenter: groupCenter, radius: r, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
                ring.lineWidth = 1
                Glass.white(0.42).setStroke()
                ring.stroke()
            }
        }
        let center = editTarget == 0 ? cancelCenter : groupCenter
        let radius = (editTarget == 0 ? cancelR : groupR) + 7
        let halo = UIBezierPath(arcCenter: center, radius: radius, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
        halo.lineWidth = 1.4
        halo.setLineDash([5, 4], count: 2, phase: 0)
        Glass.white(0.9).setStroke()
        halo.stroke()
        if let x = snapGuideX {
            let guide = UIBezierPath()
            guide.move(to: CGPoint(x: x, y: inset.top + 12))
            guide.addLine(to: CGPoint(x: x, y: h - inset.bottom - 12))
            guide.lineWidth = 1.2
            guide.setLineDash([6, 4], count: 2, phase: 0)
            UIColor(argb: 0xE0C8_F6FF).setStroke()
            guide.stroke()
            let tagX = x + 98 > playfieldRight ? x - 56 : x + 56
            let tagY = clamp((cancelCenter.y + groupCenter.y) / 2, panel.frame.maxY + 16, h - inset.bottom - 24)
            let tag = CGRect(x: tagX - 38, y: tagY - 11, width: 76, height: 22)
            Glass.frame(tag, fill: 0.18, border: 0.92, width: 1)
            Glass.text(HudText.aligned, CGPoint(x: tag.midX, y: tag.midY), size: 9, alpha: 1, bold: true,
                       color: UIColor(argb: 0xFFC8_F6FF))
        }

        Glass.frame(panel.frame, fill: 0.14, border: 0.78, width: 1.15, brackets: 5)
        for (rect, label, on) in [(panel.cancelTab, HudText.editCancelKey, editTarget == 0),
                                  (panel.groupTab, HudText.editSquadKey, editTarget == 1)] {
            Glass.frame(rect, fill: on ? 0.28 : 0.04, border: on ? 1 : 0.44, width: 1.1)
            Glass.text(label, CGPoint(x: rect.midX, y: rect.midY), size: 10.5, alpha: on ? 1 : 0.72, bold: on)
        }
        let r = WhiteHudLayout.self
        let diameter = editTarget == 0 ? spec.cancelD : spec.groupD
        let idle = editTarget == 0 ? spec.cancelIdle : spec.groupIdle
        let rows: [(String, CGFloat, String)] = [
            (HudText.editSize, (diameter - r.minD) / (r.maxD - r.minD), "\(Int(diameter))pt"),
            (HudText.editRing, (spec.ring - r.minRing) / (r.maxRing - r.minRing), "\(Int(spec.ring))pt"),
            (HudText.editIdle, (idle - r.minIdle) / (r.maxIdle - r.minIdle), "\(Int((idle * 100).rounded()))%"),
        ]
        for (index, row) in rows.enumerated() {
            let track = panel.tracks[index]
            let cy = track.midY
            let dragging = held == .edit(.slider(index))
            Glass.text(row.0, CGPoint(x: panel.frame.minX + 40, y: cy), size: 10, alpha: 0.88)
            Glass.line(CGPoint(x: track.minX, y: cy), CGPoint(x: track.maxX, y: cy), width: 1.6, alpha: 0.32, shadow: 0.3)
            let kx = track.minX + track.width * clamp(row.1, 0, 1)
            Glass.line(CGPoint(x: track.minX, y: cy), CGPoint(x: kx, y: cy), width: 2, alpha: dragging ? 1 : 0.82, shadow: 0.3)
            let k: CGFloat = dragging ? 6 : 4.8
            Glass.frame(CGRect(x: kx - k, y: cy - k, width: k * 2, height: k * 2), fill: dragging ? 0.95 : 0.8,
                        border: 1, width: 1.1)
            Glass.text(row.2, CGPoint(x: panel.frame.maxX - 26, y: cy), size: 9.5, alpha: 0.96, bold: dragging, mono: true)
        }
        for (rect, label, strong) in [(panel.save, HudText.save, true), (panel.reset, HudText.reset, false),
                                      (panel.cancel, HudText.cancel, false)] {
            Glass.frame(rect, fill: strong ? 0.24 : 0.08, border: strong ? 0.96 : 0.68, width: strong ? 1.15 : 1)
            Glass.text(label, CGPoint(x: rect.midX, y: rect.midY), size: 11, alpha: strong ? 1 : 0.9, bold: strong)
        }
    }

    // MARK: Reports to the engine

    /// The safe rect, so the superweapon timer lines end at its bottom right.
    private func reportSafeArea() {
        let width = bounds.width, height = bounds.height
        guard visible, width > 0, height > 0 else { return }
        let left = safeAreaInsets.left, top = safeAreaInsets.top
        let right = width - safeAreaInsets.right, floor = height - safeAreaInsets.bottom
        guard right > left, floor > top else { return }
        let wire = "\(left),\(top),\(right),\(floor),\(width),\(height)"
        guard wire != lastSafeWire else { return }
        lastSafeWire = wire
        command("safe", [
            "x": Double(left / width), "y": Double(top / height),
            "w": Double((right - left) / width), "h": Double((floor - top) / height),
        ])
    }

    private func command(_ name: String, _ params: [String: Any] = [:]) {
        guard visible else { return }
        var json = params
        json["c"] = name
        guard JSONSerialization.isValidJSONObject(json),
              let data = try? JSONSerialization.data(withJSONObject: json),
              let text = String(data: data, encoding: .utf8)
        else { return }
        text.withCString { vera_hud_command($0) }
    }

    // MARK: Pictures

    private func picture(_ id: String) -> UIImage? {
        if let cached = bitmaps[id] { return cached }
        var w: UInt32 = 0, h: UInt32 = 0
        var rgba: UnsafeMutablePointer<UInt8>?
        var length = 0
        let status = id.withCString { vera_hud_picture($0, &w, &h, &rgba, &length) }
        switch status {
        case 0:
            waitingPictures.insert(id)
            return nil
        case 1:
            waitingPictures.remove(id)
            var image: UIImage?
            if let rgba {
                let width = Int(w), height = Int(h)
                if width > 0, height > 0, width * height * 4 == length,
                   let provider = CGDataProvider(data: Data(bytes: rgba, count: length) as CFData),
                   let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                    provider: provider, decode: nil, shouldInterpolate: true,
                                    intent: .defaultIntent) {
                    image = UIImage(cgImage: cg)
                }
                vera_hud_free_pixels(rgba, length)
            }
            bitmaps[id] = .some(image)
            return image
        default:
            waitingPictures.remove(id)
            bitmaps[id] = .some(nil)
            return nil
        }
    }

    // MARK: Chat

    private func openChat() {
        guard chatDialog == nil, let presenter = topViewController() else { return }
        let dialog = UIAlertController(title: HudText.chat, message: nil, preferredStyle: .alert)
        let delegate = ChatFieldDelegate { [weak self, weak dialog] text in
            self?.sendChat(text)
            dialog?.dismiss(animated: true)
        }
        dialog.addTextField { field in
            field.returnKeyType = .send
            field.autocorrectionType = .no
            field.delegate = delegate
        }
        dialog.addAction(UIAlertAction(title: HudText.cancel, style: .cancel) { _ in _ = delegate })
        dialog.addAction(UIAlertAction(title: HudText.send, style: .default) { [weak self, weak dialog] _ in
            self?.sendChat(dialog?.textFields?.first?.text ?? "")
        })
        chatDialog = dialog
        presenter.present(dialog, animated: true)
    }

    private func sendChat(_ text: String) {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !line.isEmpty { command("chat", ["text": line]) }
    }

    private func topViewController() -> UIViewController? {
        var controller = window?.rootViewController
        while let presented = controller?.presentedViewController { controller = presented }
        return controller
    }

    private func resetMatch() {
        resetGestures()
        if editing { closeEditor(save: false) }
        zoomOpen = false
        lastTeam = nil
        lastSafeWire = ""
        bitmaps.removeAll()
        waitingPictures.removeAll()
        chatDialog?.dismiss(animated: false)
        chatDialog = nil
    }
}

/// The layout editor's panel at the top of the battlefield.
private struct EditorPanel {
    var frame = CGRect.zero
    var cancelTab = CGRect.zero
    var groupTab = CGRect.zero
    var rows = [CGRect](repeating: .zero, count: 3)
    var tracks = [CGRect](repeating: .zero, count: 3)
    var save = CGRect.zero
    var reset = CGRect.zero
    var cancel = CGRect.zero

    mutating func layout(in area: CGRect) {
        let width = min(320, max(240, area.width - 40))
        let height: CGFloat = 196
        frame = CGRect(x: area.minX + max((area.width - width) / 2, 16), y: area.minY + 10, width: width, height: height)
        let pad: CGFloat = 12
        let tabW = (width - pad * 2 - 8) / 2
        let tabY = frame.minY + 10
        cancelTab = CGRect(x: frame.minX + pad, y: tabY, width: tabW, height: 30)
        groupTab = CGRect(x: cancelTab.maxX + 8, y: tabY, width: tabW, height: 30)
        let rowTop = tabY + 30 + 8
        let rowH: CGFloat = 34
        for index in 0..<3 {
            let y = rowTop + CGFloat(index) * rowH
            rows[index] = CGRect(x: frame.minX + pad, y: y, width: width - pad * 2, height: rowH)
            tracks[index] = CGRect(x: frame.minX + 80, y: y + rowH / 2 - 10, width: width - 80 - 54, height: 20)
        }
        let buttonY = frame.maxY - 40
        let gap: CGFloat = 8
        let buttonW = (width - pad * 2 - gap * 2) / 3
        save = CGRect(x: frame.minX + pad, y: buttonY, width: buttonW, height: 30)
        reset = CGRect(x: save.maxX + gap, y: buttonY, width: buttonW, height: 30)
        cancel = CGRect(x: reset.maxX + gap, y: buttonY, width: buttonW, height: 30)
    }
}

/// Where the round keys sit and how they look, kept in `UserDefaults`. X is
/// points from the safe area's left, Y a share of the screen's height.
struct WhiteHudLayout: Equatable {
    var cancelX: CGFloat, cancelY: CGFloat, cancelD: CGFloat, cancelIdle: CGFloat
    var groupX: CGFloat, groupY: CGFloat, groupD: CGFloat, groupIdle: CGFloat
    var ring: CGFloat

    static let defaults = WhiteHudLayout(
        cancelX: 62, cancelY: 0.76, cancelD: 62, cancelIdle: 0.36,
        groupX: 62, groupY: 0.55, groupD: 52, groupIdle: 0.36, ring: 30)

    static let minD: CGFloat = 40, maxD: CGFloat = 96
    static let minRing: CGFloat = 22, maxRing: CGFloat = 48
    static let minIdle: CGFloat = 0.15, maxIdle: CGFloat = 0.85
    private static let key = "hud.phone.layout.v1"

    static func load() -> WhiteHudLayout {
        guard let values = UserDefaults.standard.array(forKey: key) as? [Double], values.count == 9 else {
            return defaults
        }
        let v = values.map { CGFloat($0) }
        func fit(_ x: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { x.isFinite ? min(max(x, low), high) : low }
        return WhiteHudLayout(
            cancelX: fit(v[0], 0, 2000), cancelY: fit(v[1], 0.1, 0.95), cancelD: fit(v[2], minD, maxD),
            cancelIdle: fit(v[3], minIdle, maxIdle),
            groupX: fit(v[4], 0, 2000), groupY: fit(v[5], 0.1, 0.95), groupD: fit(v[6], minD, maxD),
            groupIdle: fit(v[7], minIdle, maxIdle), ring: fit(v[8], minRing, maxRing))
    }

    func save() {
        let values = [cancelX, cancelY, cancelD, cancelIdle, groupX, groupY, groupD, groupIdle, ring].map(Double.init)
        UserDefaults.standard.set(values, forKey: Self.key)
    }
}
