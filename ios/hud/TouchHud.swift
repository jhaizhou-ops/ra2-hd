import UIKit
import UIKit.UIGestureRecognizerSubclass

/// The iOS window layer over the match; the engine still owns selection,
/// orders, the original sidebar, the radar and the camera. The battlefield
/// keeps every touch the controls do not take: one finger taps and draws the
/// select box, a long press adds to the selection or shows a card, two
/// fingers pan, pinch and, with a tap, cancel.
///
/// The original sidebar floats down the right edge, translucent. Down the
/// left edge, under Base, the team keys 1 to 5 stay. Along the bottom, only
/// while something of the player's is selected, a bar holds what it can do:
/// units' types and orders, a factory's cameos and prices, a building's
/// repair and sell. Every key is small and translucent, without a frame.
final class TouchHud: UIView {
    private unowned let gameView: UIView
    private let tracker = TouchTracker()
    private var foreground = false
    private var state: Json = [:]
    private var lastWire = ""
    private var playing = false
    private weak var chatDialog: UIAlertController?
    private var pollTimer: Timer?
    /// The safe area the controls keep inside: it already clears the sensor
    /// housing, the rounded corners and the home indicator.
    private var cutout: UIEdgeInsets { safeAreaInsets }
    private var bitmaps: [String: UIImage?] = [:]
    private var waitingPictures = Set<String>()
    private var cells: [HudCameo] = []
    private var cellKeys: [String] = []
    private var appliedPalette = HudPalette.allied
    private var lastSafeWire = ""
    /// The empty team keys are lit, waiting for the selection: the bar's Team key.
    private var teamHint = false
    /// The team key tapped last and when: a second tap soon after jumps there.
    private var lastTeamTap: (team: Int, at: Date)?
    /// The team whose Join and Disband keys are open.
    private var poppedTeam: Int?

    /// A tablet, not a phone: larger cameos.
    private var wideScreen: Bool {
        let size = window?.bounds.size ?? bounds.size
        return min(size.width, size.height) >= 600
    }

    private var cameoSize: CGSize { wideScreen ? CGSize(width: 66, height: 53) : CGSize(width: 55, height: 44) }
    private let gap: CGFloat = 4
    private let margin: CGFloat = 6

    // MARK: Controls

    private lazy var event = HudButton(HudText.alert, symbol: "exclamationmark.triangle.fill") { [unowned self] in
        command("event")
    }
    private lazy var chat = HudButton(HudText.chat, symbol: "bubble.left.fill") { [unowned self] in openChat() }
    private lazy var mapTools = HudStack(.horizontal, [
        HudButton(HudText.base, symbol: "house.fill") { [unowned self] in command("base") }, event, chat,
    ])

    private lazy var teamKeys: [HudButton] = (1...5).map { team in
        let key = HudButton(String(team), showTitle: true) { [unowned self] in tapTeam(team) }
        key.accessibilityLabel = HudText.teamNumber(team)
        key.hold = { [unowned self] in popTeam(team) }
        return key
    }
    private lazy var teamColumn = HudStack(.vertical, teamKeys)
    private lazy var joinKey = HudButton(HudText.join, symbol: "plus", showTitle: true) { [unowned self] in
        if let team = poppedTeam { command("group", ["n": team, "add": true]) }
        closeTeamPopup()
    }
    private lazy var disbandKey = HudButton(HudText.disband, symbol: "xmark", showTitle: true) { [unowned self] in
        if let team = poppedTeam { command("group", ["n": team, "clear": true]) }
        closeTeamPopup()
    }
    private lazy var teamPopup = HudStack(.horizontal, [joinKey, disbandKey])

    private lazy var forceFire = orderKey("forceFire", HudText.forceFire, "target", lockable: true)
    private lazy var forceMove = orderKey("forceMove", HudText.forceMove, "arrow.up.right", lockable: true)
    private lazy var waypoint = orderKey("waypoint", HudText.waypoint, "point.topleft.down.to.point.bottomright.curvepath")
    private lazy var deployKey = orderKey("deploy", HudText.deploy, "arrow.down.to.line")
    private lazy var teamKey = HudButton(HudText.team, symbol: "person.2.badge.plus") { [unowned self] in
        teamHint.toggle()
        render()
    }
    private lazy var unitKeys: [HudButton] = [
        deployKey,
        orderKey("guard", HudText.guardOrder, "shield.fill"),
        orderKey("stop", HudText.stop, "stop.fill"),
        orderKey("scatter", HudText.scatter, "arrow.up.and.down.and.arrow.left.and.right"),
        forceFire, forceMove, waypoint, teamKey,
    ]
    private lazy var primaryKey = HudButton(HudText.primary, symbol: "star.fill") { [unowned self] in
        command("building", ["action": "primary"])
    }
    private lazy var buildingKeys: [HudButton] = [
        HudButton(HudText.repairSelected, symbol: "wrench.and.screwdriver.fill") { [unowned self] in
            command("building", ["action": "repair"])
        },
        HudButton(HudText.sellSelected, symbol: "dollarsign.arrow.circlepath") { [unowned self] in
            command("building", ["action": "sell"])
        },
        primaryKey,
    ]
    private lazy var deselectKey = HudButton(HudText.deselect, symbol: "xmark") { [unowned self] in
        command("deselect")
    }
    private let cellStack = HudStack(.horizontal)
    private lazy var barStack = HudStack(.horizontal, [cellStack] + unitKeys + buildingKeys + [deselectKey])
    /// The bottom bar scrolls sideways when a factory has more to build than fits.
    private lazy var bar: HudScrollView = {
        let bar = HudScrollView()
        bar.contentInsetAdjustmentBehavior = .never
        bar.showsHorizontalScrollIndicator = false
        bar.alwaysBounceHorizontal = false
        bar.delaysContentTouches = true
        bar.addSubview(barStack)
        return bar
    }()

    private lazy var aim = HudStack(.horizontal, [
        HudButton(HudText.confirm, symbol: "checkmark", showTitle: true) { [unowned self] in command("confirm") },
        HudButton(HudText.cancel, symbol: "xmark", showTitle: true) { [unowned self] in command("cancelAim") },
    ])
    private let infoName = HudLabel()
    private lazy var infoType = HudButton(HudText.selectAllType, symbol: "square.stack.3d.up.fill", showTitle: true) {
        [unowned self] in
        if let info = state.object("info") { command("selectAllType", ["id": info.string("type")]) }
    }
    private lazy var infoSelect = HudButton(HudText.select, symbol: "hand.tap.fill", showTitle: true) { [unowned self] in
        if let info = state.object("info") {
            command("selectObject", ["id": (info["id"] as? NSNumber) ?? NSNumber(value: 0)])
        }
    }
    private lazy var info: HudPanel = {
        infoName.panelBackground = false
        let buttons = HudStack(.horizontal, [
            infoSelect, infoType, HudButton(HudText.close, symbol: "xmark") { [unowned self] in command("closeInfo") },
        ])
        let column = HudStack(.vertical, [infoName, buttons])
        column.alignment = .leading
        return HudPanel(column)
    }()
    private var controls: [UIView] { [mapTools, teamColumn, bar, aim, info, teamPopup] }

    // MARK: Life cycle

    init(gameView: UIView) {
        self.gameView = gameView
        super.init(frame: gameView.bounds)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backgroundColor = .clear
        isOpaque = false
        // One finger per control; a second one joins the first one's target.
        isMultipleTouchEnabled = false
        isHidden = true
        // Menus and alerts the overlay opens match its dark glass.
        overrideUserInterfaceStyle = .dark
        controls.forEach(addSubview)
        teamPopup.isHidden = true
        retint(self, appliedPalette)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Puts the overlay over the game view and watches the battlefield's touches.
    func install() {
        frame = gameView.bounds
        gameView.addSubview(self)
        // wgpu adds its Metal layer to the game view's layer after this, as
        // a later sibling of this view's layer, which would draw over it.
        layer.zPosition = 1
        tracker.gameView = gameView
        tracker.hud = self
        gameView.addGestureRecognizer(tracker)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(becameActive),
                           name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(resignedActive),
                           name: UIApplication.willResignActiveNotification, object: nil)
    }

    /// Takes the overlay off the game view again (`HudHost` swaps overlays
    /// when the window turns from a tablet's size to a phone's).
    func uninstall() {
        setForeground(false)
        NotificationCenter.default.removeObserver(self)
        gameView.removeGestureRecognizer(tracker)
        removeFromSuperview()
    }

    /// Starts polling if the app is already in front; the notifications take it from there.
    func start() {
        setForeground(UIApplication.shared.applicationState == .active)
    }

    @objc private func becameActive() { setForeground(true) }
    @objc private func resignedActive() { setForeground(false) }

    func setForeground(_ resumed: Bool) {
        foreground = resumed
        pollTimer?.invalidate()
        pollTimer = nil
        if resumed {
            lastWire = ""
            lastSafeWire = ""
            schedulePoll(after: 0)
        } else {
            isHidden = true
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
        // `.common` keeps polling while the bar is being scrolled.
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
            render()
        }
        schedulePoll(after: playing && !state.isNull("aim") ? 0.033 : playing ? 0.1 : 0.25)
    }

    private func readState() -> String {
        guard let pointer = vera_hud_state() else { return "" }
        defer { vera_hud_free_string(pointer) }
        return String(cString: pointer)
    }

    // MARK: Touch routing

    /// Only a touch that lands on a control or the bar belongs to the
    /// overlay; the rest fall through to the game view. A second finger joins
    /// the first one's target: over the battlefield it stays the
    /// battlefield's, and while a control is held it is swallowed.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled, alpha > 0.01 else { return nil }
        // A mouse's right or middle press always plays the battlefield.
        if let event, event.buttonMask.contains(.secondary) || event.buttonMask.contains(.button(3)) {
            return nil
        }
        if !tracker.battlefield.isEmpty { return nil }
        let hit = super.hitTest(point, with: event).flatMap { owns($0) ? $0 : nil }
        // A touch anywhere else closes the team's Join and Disband keys.
        if poppedTeam != nil, hit.map({ !$0.isDescendant(of: teamPopup) }) ?? true, tracker.overlay.isEmpty {
            closeTeamPopup()
        }
        if let hit { return hit }
        return tracker.overlay.isEmpty ? nil : self
    }

    private func owns(_ hit: UIView) -> Bool {
        var view: UIView? = hit
        while let current = view, current !== self {
            // The bar's gaps between keys are the bar's, not the ground's under it.
            if current is UIControl || current is UIScrollView { return true }
            view = current.superview
        }
        return false
    }

    // A touch the overlay itself took (a second finger while a control is
    // held) is swallowed rather than passed up to the game view.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}

    // MARK: Layout

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeControls()
        reportSafeArea()
    }

    private func fitting(_ view: UIView) -> CGSize {
        view.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
    }

    /// The original sidebar, in points, while the engine draws it.
    private func columnRect() -> CGRect? {
        guard let column = state.array("column"), column.count >= 4 else { return nil }
        return CGRect(x: column.double(0) * bounds.width, y: column.double(1) * bounds.height,
                      width: column.double(2) * bounds.width, height: column.double(3) * bounds.height)
    }

    /// Base, Alert and Chat at the top left with the team keys under them;
    /// the bar against the bottom between them and the sidebar. The keys keep
    /// inside the safe area.
    private func placeControls() {
        let width = bounds.width
        let height = bounds.height
        guard width > 0, height > 0 else { return }
        let start = cutout.left + gap
        let upper = cutout.top + gap
        let floor = height - max(cutout.bottom, gap)
        let right = (columnRect()?.minX ?? width - cutout.right) - gap

        let mapSize = fitting(mapTools)
        mapTools.frame = CGRect(x: start, y: upper, width: mapSize.width, height: mapSize.height)
        let teamSize = fitting(teamColumn)
        teamColumn.frame = CGRect(x: start, y: mapTools.frame.maxY + gap,
                                  width: teamSize.width, height: teamSize.height)
        if let team = poppedTeam, teamKeys.indices.contains(team - 1) {
            let key = teamKeys[team - 1].frame.offsetBy(dx: teamColumn.frame.minX, dy: teamColumn.frame.minY)
            let size = fitting(teamPopup)
            teamPopup.frame = CGRect(x: key.maxX + gap, y: key.midY - size.height / 2,
                                     width: size.width, height: size.height)
        }

        // The bar starts right of the team keys unless it lies below them.
        let content = fitting(barStack)
        let barTop = floor - content.height
        let barStart = barTop < teamColumn.frame.maxY + gap ? teamColumn.frame.maxX + gap : start
        let barWidth = min(content.width, max(right - barStart, 0))
        bar.frame = CGRect(x: barStart, y: barTop, width: barWidth, height: content.height)
        barStack.frame = CGRect(origin: .zero, size: content)
        bar.contentSize = content

        let infoSize = fitting(info)
        let infoFloor = bar.isHidden ? floor : bar.frame.minY - gap
        let infoStart = infoFloor - infoSize.height < teamColumn.frame.maxY + gap ? teamColumn.frame.maxX + gap : start
        info.frame = CGRect(x: infoStart, y: infoFloor - infoSize.height, width: infoSize.width, height: infoSize.height)
        placeAim(upper: upper, lower: height - floor)
    }

    /// The confirm/cancel row above the aimed target: the building's SHP or the
    /// superweapon icon, moved aside from the controls and the sidebar; the
    /// bottom centre only when the engine publishes no target rectangle.
    private func placeAim(upper: CGFloat, lower: CGFloat) {
        let size = fitting(aim)
        if !state.isNull("aim"), let json = state.object("aimAt") {
            let anchor = AimAnchor(
                x: json.double("x"), y: json.double("y"), w: json.double("w"), h: json.double("h"),
                fieldX: json.double("fieldX"), fieldY: json.double("fieldY"),
                fieldW: json.double("fieldW"), fieldH: json.double("fieldH"))
            aim.frame = aimRect(
                anchor, screenW: bounds.width, screenH: bounds.height, rowW: size.width, rowH: size.height,
                insetLeft: cutout.left, insetRight: cutout.right, insetTop: upper, margin: margin,
                obstacles: aimObstacles())
        } else {
            aim.frame = CGRect(x: ((bounds.width - size.width) / 2).rounded(),
                               y: bounds.height - lower - 49 - size.height,
                               width: size.width, height: size.height)
        }
    }

    /// The controls the aim row must not cover, the sidebar included.
    private func aimObstacles() -> [CGRect] {
        var obstacles: [CGRect] = []
        if let column = columnRect() { obstacles.append(column) }
        for view in [mapTools, teamColumn] where !view.isHidden {
            let rect = view.frame.intersection(bounds)
            if !rect.isNull && !rect.isEmpty { obstacles.append(rect) }
        }
        return obstacles
    }

    // MARK: Rendering

    private func render() {
        applyPalette(state.string("side", "allied"))
        let visible = foreground && playing && !state.bool("menu")
        isHidden = !visible
        if !visible { return }
        let replay = state.bool("replay")
        let observer = state.bool("observer") || replay
        let aiming = !state.isNull("aim")
        chat.isHidden = replay
        event.isHidden = state.array("alert") == nil
        aim.isHidden = !(aiming && !observer)
        teamColumn.isHidden = observer
        if observer { closeTeamPopup() }
        renderBar(hidden: observer || aiming)
        renderTeams()
        renderInfo(aiming ? nil : state.object("info"))
        placeControls()
        reportSafeArea()
    }

    /// The bottom bar: the selection's types and orders, or a selected
    /// building's cameos and keys, while something of the player's is selected.
    private func renderBar(hidden: Bool) {
        let owned = state.objects("selection").filter { !$0.bool("building") && $0.bool("mine") }
        let units = !owned.isEmpty
        let building = units ? nil : state.object("building")
        bar.isHidden = hidden || (!units && building == nil)
        if !units { teamHint = false }
        guard !bar.isHidden else { return }
        unitKeys.forEach { $0.isHidden = !units }
        deployKey.isHidden = !owned.contains { $0.bool("deploy") }
        buildingKeys.forEach { $0.isHidden = building == nil }
        primaryKey.isHidden = !(building?.bool("factory") ?? false)
        for (key, view) in [("forceFire", forceFire), ("forceMove", forceMove)] {
            view.active = state.bool(key)
            view.badge = state.string("orderLock") == key ? "🔒" : nil
        }
        waypoint.active = state.bool("planning")
        teamKey.active = teamHint

        let data: [HudCameoData]
        if units {
            data = owned.map { selected in
                let id = selected.string("id")
                return HudCameoData(
                    key: "unit:" + id, title: selected.string("name", id), picture: id, count: selected.int("count"),
                    tap: { [unowned self] in command("selectType", ["id": id]) },
                    hold: { [unowned self] in command("selectAllType", ["id": id]) })
            }
        } else {
            let makes = Set((building?.array("makes") ?? []).compactMap { $0 as? String })
            data = state.objects("items").filter { makes.contains($0.string("kind")) }.map(buildCameo)
        }
        let keys = data.map(\.key)
        if keys != cellKeys {
            cells.forEach { $0.removeFromSuperview() }
            cells = data.map { _ in
                let cell = HudCameo()
                cell.applyPalette(appliedPalette)
                cell.widthAnchor.constraint(equalToConstant: cameoSize.width).isActive = true
                cell.heightAnchor.constraint(equalToConstant: cameoSize.height).isActive = true
                cellStack.addArrangedSubview(cell)
                return cell
            }
            if !units { bar.contentOffset = .zero }
            cellKeys = keys
        }
        for (cameo, cell) in zip(data, cells) {
            cell.bind(cameo, cameo.picture.flatMap(picture))
        }
        cellStack.isHidden = cells.isEmpty
    }

    /// A factory's cameo: its clock wipe, and its price until it is ready.
    private func buildCameo(_ item: Json) -> HudCameoData {
        let id = item.string("id")
        let count = item.int("queued")
        let busy = item.bool("building")
        let hold = item.bool("hold")
        let ready = item.bool("ready")
        return HudCameoData(
            key: "item:" + id, title: item.string("name", id), picture: id,
            enabled: item.bool("enabled") || ready || busy || hold || count > 0,
            progress: busy || hold ? item.double("progress") : nil,
            status: ready ? HudText.ready : hold ? HudText.held : HudText.price(item.int("cost")),
            count: count, lit: ready,
            tap: { [unowned self] in command("cameo", ["id": id]) },
            hold: { [unowned self] in command("cameo", ["id": id, "right": true]) })
    }

    /// The team keys' counts; while the bar's Team key is on, the empty ones
    /// are lit, waiting for the selection.
    private func renderTeams() {
        for (index, key) in teamKeys.enumerated() {
            let size = teamSize(index + 1)
            key.badge = size > 0 ? String(size) : nil
            key.active = teamHint && size == 0
        }
        joinKey.isEnabled = hasSelection
        disbandKey.isEnabled = poppedTeam.map { teamSize($0) > 0 } ?? false
    }

    private func teamSize(_ team: Int) -> Int { state.array("groups")?.int(team - 1) ?? 0 }

    private var hasSelection: Bool {
        state.objects("selection").contains { !$0.bool("building") && $0.bool("mine") }
    }

    /// A tap selects the team, or makes the selection the team when it is
    /// empty; a second tap soon after selects it and moves the camera there.
    private func tapTeam(_ team: Int) {
        let now = Date()
        defer { render() }
        if let last = lastTeamTap, last.team == team, now.timeIntervalSince(last.at) < 0.35 {
            lastTeamTap = nil
            command("group", ["n": team, "center": true])
            return
        }
        lastTeamTap = (team, now)
        if teamSize(team) == 0 {
            if hasSelection {
                command("group", ["n": team, "assign": true])
                teamHint = false
            }
        } else {
            command("group", ["n": team])
        }
    }

    /// A long press on a team key opens its Join and Disband keys beside it.
    private func popTeam(_ team: Int) {
        lastTeamTap = nil
        poppedTeam = team
        teamPopup.isHidden = false
        bringSubviewToFront(teamPopup)
        render()
    }

    private func closeTeamPopup() {
        poppedTeam = nil
        teamPopup.isHidden = true
    }

    private func renderInfo(_ objectInfo: Json?) {
        info.isHidden = objectInfo == nil
        guard let objectInfo else { return }
        let name = objectInfo.string("name", objectInfo.string("type"))
        let cost = objectInfo.isNull("cost") ? "" : " · " + HudText.money(objectInfo.int("cost"))
        infoName.text = name + "\n" + HudText.healthValues(objectInfo.int("hp"), objectInfo.int("max")) + cost
        let mine = objectInfo.bool("mine")
        infoSelect.isHidden = !mine
        infoType.isHidden = !mine
    }

    private func applyPalette(_ side: String) {
        let next = HudPalette.forSide(side)
        guard next != appliedPalette else { return }
        appliedPalette = next
        retint(self, next)
    }

    private func retint(_ view: UIView, _ palette: HudPalette) {
        (view as? HudTinted)?.applyPalette(palette)
        view.subviews.forEach { retint($0, palette) }
    }

    // MARK: Reports to the engine

    /// The safe rect, so the superweapon timer lines end at its bottom right.
    /// Sent only when it changes.
    private func reportSafeArea() {
        let width = bounds.width
        let height = bounds.height
        guard foreground, playing, !state.bool("menu"), width > 0, height > 0 else { return }
        let left = safeAreaInsets.left
        let topEdge = safeAreaInsets.top
        let right = width - safeAreaInsets.right
        let floor = height - safeAreaInsets.bottom
        guard right > left, floor > topEdge else { return }
        let wire = "\(left),\(topEdge),\(right),\(floor),\(width),\(height)"
        guard wire != lastSafeWire else { return }
        lastSafeWire = wire
        command("safe", [
            "x": Double(left / width), "y": Double(topEdge / height),
            "w": Double((right - left) / width), "h": Double((floor - topEdge) / height),
        ])
    }

    // MARK: Pictures

    private func picture(_ id: String) -> UIImage? {
        if let cached = bitmaps[id] { return cached }
        var w: UInt32 = 0
        var h: UInt32 = 0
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
                image = makeImage(rgba, Int(w), Int(h), length)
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

    /// Straight-alpha RGBA bytes as an image.
    private func makeImage(_ rgba: UnsafeMutablePointer<UInt8>, _ w: Int, _ h: Int, _ length: Int) -> UIImage? {
        guard w > 0, h > 0, w * h * 4 == length,
              let provider = CGDataProvider(data: Data(bytes: rgba, count: length) as CFData),
              let image = CGImage(
                  width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: image, scale: 1, orientation: .up)
    }

    // MARK: Commands

    private func command(_ name: String, _ params: [String: Any] = [:]) {
        guard foreground, playing, !state.bool("menu") else { return }
        var json = params
        json["c"] = name
        guard JSONSerialization.isValidJSONObject(json),
              let data = try? JSONSerialization.data(withJSONObject: json),
              let text = String(data: data, encoding: .utf8)
        else { return }
        text.withCString { vera_hud_command($0) }
    }

    private func orderKey(_ id: String, _ label: String, _ symbol: String, lockable: Bool = false) -> HudButton {
        let key = HudButton(label, symbol: symbol) { [unowned self] in command("order", ["order": id]) }
        if lockable {
            key.hold = { [unowned self] in command("order", ["order": id, "lock": state.string("orderLock") != id]) }
        }
        return key
    }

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
        cells.forEach { $0.removeFromSuperview() }
        cells = []
        cellKeys = []
        teamHint = false
        lastTeamTap = nil
        closeTeamPopup()
        lastSafeWire = ""
        bitmaps.removeAll()
        waitingPictures.removeAll()
        chatDialog?.dismiss(animated: false)
        chatDialog = nil
    }
}


/// The chat field's Return key sends the line, like Android's IME_ACTION_SEND.
final class ChatFieldDelegate: NSObject, UITextFieldDelegate {
    private let send: (String) -> Void
    init(send: @escaping (String) -> Void) { self.send = send }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        send(textField.text ?? "")
        return false
    }
}

/// Watches which touches the battlefield and the overlay hold, without ever
/// recognising or delaying anything, so `TouchHud.hitTest` can keep a second
/// finger with the first one's target.
final class TouchTracker: UIGestureRecognizer {
    weak var gameView: UIView?
    weak var hud: UIView?
    private(set) var battlefield = Set<UITouch>()
    private(set) var overlay = Set<UITouch>()
    /// The phone overlay follows battlefield fingers (its order wheel and hold ring).
    var began: ((UITouch) -> Void)?
    var moved: ((UITouch) -> Void)?
    /// A battlefield finger lifted (`false`) or was cancelled (`true`).
    var ended: ((UITouch, Bool) -> Void)?

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            if let hud, let view = touch.view, view.isDescendant(of: hud) {
                overlay.insert(touch)
            } else if let view = touch.view, view === gameView {
                battlefield.insert(touch)
                began?(touch)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches where battlefield.contains(touch) { moved?(touch) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        report(touches, cancelled: false)
        forget(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        report(touches, cancelled: true)
        forget(touches)
    }

    private func report(_ touches: Set<UITouch>, cancelled: Bool) {
        for touch in touches where battlefield.contains(touch) { ended?(touch, cancelled) }
    }

    private func forget(_ touches: Set<UITouch>) {
        battlefield.subtract(touches)
        overlay.subtract(touches)
        // Done with this sequence: failing lets UIKit reset it for the next.
        if battlefield.isEmpty && overlay.isEmpty { state = .failed }
    }

    override func reset() {
        super.reset()
        battlefield.removeAll()
        overlay.removeAll()
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}
