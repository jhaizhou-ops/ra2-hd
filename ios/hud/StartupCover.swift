import UIKit

@MainActor private var startupCover: StartupCover?

/// The cover over the game's view while the engine builds its renderers on a
/// worker thread (`InitializationStep::pending_renderers`): `cover` is
/// src/ios.rs's `StartupCover`, 0 none, 1 waiting, 2 startup failed.
@_cdecl("vera_ios_startup_cover")
public func veraIosStartupCover(_ view: UnsafeMutableRawPointer?, _ cover: Int32) {
    guard let address = view.map({ UInt(bitPattern: $0) }) else { return }
    MainActor.assumeIsolated {
        startupCover?.removeFromSuperview()
        startupCover = nil
        guard cover != 0, let pointer = UnsafeMutableRawPointer(bitPattern: address) else { return }
        let gameView = Unmanaged<UIView>.fromOpaque(pointer).takeUnretainedValue()
        let shown = StartupCover(frame: gameView.bounds, failed: cover == 2)
        gameView.addSubview(shown)
        startupCover = shown
    }
}

/// The launch screen's black. A launch with compiled shaders is through in well
/// under a second; only a longer one fades the spinner and its line in.
@MainActor private final class StartupCover: UIView {
    init(frame: CGRect, failed: Bool) {
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backgroundColor = .black

        let spinner = UIActivityIndicatorView(style: .large)
        spinner.color = .white
        if !failed { spinner.startAnimating() }
        let line = UILabel()
        line.text = failed ? HudText.startupFailed : HudText.gettingReady
        line.textColor = UIColor(white: 1, alpha: 0.85)
        line.font = .systemFont(ofSize: 16)
        line.textAlignment = .center
        line.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [spinner, line])
        stack.axis = .vertical
        stack.spacing = 18
        stack.alignment = .center
        stack.alpha = failed ? 1 : 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.8),
        ])
        if !failed { UIView.animate(withDuration: 0.3, delay: 0.8) { stack.alpha = 1 } }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
