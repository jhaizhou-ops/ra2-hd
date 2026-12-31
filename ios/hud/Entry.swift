import UIKit

// The two calls the Rust side makes into Swift (C ABI). Both run on the main
// thread, where UIKit and winit's event loop live.

@MainActor private var installedHost: HudHost?

/// Called once on the main thread after the window is created. `view` is the
/// game's UIView (winit's, with the Metal layer); the overlay goes on top of it
/// and tells the engine it is ready.
@_cdecl("vera_ios_install_hud")
public func veraIosInstallHud(_ view: UnsafeMutableRawPointer?) {
    guard let address = view.map({ UInt(bitPattern: $0) }) else { return }
    MainActor.assumeIsolated {
        guard installedHost == nil, let pointer = UnsafeMutableRawPointer(bitPattern: address) else { return }
        let gameView = Unmanaged<UIView>.fromOpaque(pointer).takeUnretainedValue()
        // A hidden window draws no frame, so it joins the scene here, not on
        // the first frame's `vera_ios_fill_screen`.
        if let window = gameView.window { GameWindow.adopt(window) }
        let host = HudHost(gameView: gameView)
        installedHost = host
        host.refresh()
        vera_hud_ready()
    }
}

/// The battlefield's long press took hold off the player's own objects: the
/// phone overlay may take the finger for its order wheel.
@_cdecl("vera_ios_long_press")
public func veraIosLongPress() -> Bool {
    MainActor.assumeIsolated { installedHost?.claimLongPress() ?? false }
}

/// Which overlay a window plays: the phone's (WhiteHud) below a tablet's
/// size, the tablet's (TouchHud) from it. Change this one rule to give the
/// iPad the phone's overlay too.
enum HudChoice {
    static func phoneOverlay(for size: CGSize) -> Bool { min(size.width, size.height) < 600 }
}

/// Keeps the overlay `HudChoice` names on the game view, swapping it when
/// the window changes size class (an iPhone Duo opened or closed). It draws
/// nothing and takes no touch.
@MainActor final class HudHost: UIView {
    private unowned let gameView: UIView
    private var tablet: TouchHud?
    private var phone: WhiteHud?

    init(gameView: UIView) {
        self.gameView = gameView
        super.init(frame: gameView.bounds)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        isUserInteractionEnabled = false
        backgroundColor = .clear
        gameView.addSubview(self)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        refresh()
    }

    func refresh() {
        let size = gameView.window?.bounds.size ?? gameView.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        if HudChoice.phoneOverlay(for: size) {
            guard phone == nil else { return }
            tablet?.uninstall()
            tablet = nil
            let hud = WhiteHud(gameView: gameView)
            phone = hud
            hud.install()
            hud.start()
        } else {
            guard tablet == nil else { return }
            phone?.uninstall()
            phone = nil
            let hud = TouchHud(gameView: gameView)
            tablet = hud
            hud.install()
            hud.start()
        }
    }

    func claimLongPress() -> Bool { phone?.claimLongPress() ?? false }

    /// The phone overlay zooms from its view distance strip only: a pinch
    /// would catch the two-finger pan, as on Android's tablet overlay.
    var allowsPinch: Bool { phone == nil }
}

/// Whether two fingers may pinch the battlefield's zoom.
@_cdecl("vera_ios_pinch_allowed")
public func veraIosPinchAllowed() -> Bool {
    MainActor.assumeIsolated { installedHost?.allowsPinch ?? true }
}

/// One medium tap of the Taptic Engine: a long press took hold.
@_cdecl("vera_ios_haptic")
public func veraIosHaptic() {
    MainActor.assumeIsolated {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
}

/// The view's current safe area in points.
@_cdecl("vera_ios_safe_insets")
public func veraIosSafeInsets(
    _ view: UnsafeMutableRawPointer?,
    _ left: UnsafeMutablePointer<Double>?,
    _ top: UnsafeMutablePointer<Double>?,
    _ right: UnsafeMutablePointer<Double>?,
    _ bottom: UnsafeMutablePointer<Double>?
) {
    let address = view.map { UInt(bitPattern: $0) }
    let insets: (Double, Double, Double, Double) = MainActor.assumeIsolated {
        guard let address, let pointer = UnsafeMutableRawPointer(bitPattern: address) else { return (0, 0, 0, 0) }
        let insets = Unmanaged<UIView>.fromOpaque(pointer).takeUnretainedValue().safeAreaInsets
        return (Double(insets.left), Double(insets.top), Double(insets.right), Double(insets.bottom))
    }
    left?.pointee = insets.0
    top?.pointee = insets.1
    right?.pointee = insets.2
    bottom?.pointee = insets.3
}

/// The game's window covers the whole screen, menus and matches alike; the
/// engine keeps a menu's controls clear of the cutout and rounded corners
/// itself (`vera_ios_safe_insets`). Returns the window's width in points.
///
/// The window, not the view, is laid out: winit lays its view out over the
/// window's bounds on every pass and reports that size to the game.
@_cdecl("vera_ios_fill_screen")
public func veraIosFillScreen(_ view: UnsafeMutableRawPointer?) -> Double {
    guard let address = view.map({ UInt(bitPattern: $0) }) else { return 0 }
    return MainActor.assumeIsolated {
        guard let pointer = UnsafeMutableRawPointer(bitPattern: address),
              let window = Unmanaged<UIView>.fromOpaque(pointer).takeUnretainedValue().window
        else { return 0 }
        GameWindow.adopt(window)
        WindowFit.apply(window)
        return Double(window.bounds.width)
    }
}

@MainActor enum WindowFit {
    static func apply(_ window: UIWindow) {
        let screen = window.windowScene?.coordinateSpace.bounds ?? window.screen.bounds
        // winit sizes its window from the screen while the scene still
        // stands upright, and a landscape-only app is then turned: the
        // window keeps its bounds' origin half the length difference away
        // (236 points on an 874x402 iPhone), moving the picture and every
        // touch that far. Put it back on the scene's coordinates.
        if window.frame != screen { window.frame = screen }
        if window.bounds.origin != .zero { window.bounds.origin = .zero }
        // On an iPad the same turn leaves the root view (winit's) that far
        // down the window instead.
        if let root = window.rootViewController?.view, root.frame != window.bounds {
            root.frame = window.bounds
        }
    }
}
