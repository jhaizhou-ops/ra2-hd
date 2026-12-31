import UIKit

// The HUD's building blocks: labels, icon keys, the bottom bar's cameo cells
// and the info card's panel. Every key is at least 44 by 44 points.

/// Semibold lettering with a soft shadow, readable over any ground.
@MainActor func styleHudText(_ label: UILabel, size: CGFloat) {
    label.font = .systemFont(ofSize: size, weight: .semibold)
    label.shadowColor = UIColor.black.withAlphaComponent(0.6)
    label.shadowOffset = CGSize(width: 0, height: 1)
}

/// Anything the palette recolours.
@MainActor protocol HudTinted: AnyObject {
    func applyPalette(_ palette: HudPalette)
}

/// Text on a panel, 8/4 padding, at least 44 tall.
class HudLabel: UIView, HudTinted {
    let label = UILabel()
    var insets = UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10) {
        didSet { invalidateIntrinsicContentSize(); setNeedsLayout() }
    }
    var minHeight: CGFloat = 44
    /// Draw the panel behind it (the stats have one; the info card's title has not).
    var panelBackground = true {
        didSet {
            guard !panelBackground else { return applyPalette(palette) }
            backgroundColor = .clear
            layer.borderWidth = 0
        }
    }
    /// Colour the text with the palette's warning colour instead of its text colour.
    var warning = false { didSet { label.textColor = warning ? palette.warning : palette.text } }
    private(set) var palette = HudPalette.allied

    init(_ text: String = "") {
        super.init(frame: .zero)
        label.text = text
        styleHudText(label, size: 13)
        label.numberOfLines = 0
        addSubview(label)
        // Plain text is not a control: a touch on it plays the battlefield.
        isUserInteractionEnabled = false
        applyPalette(palette)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var text: String? {
        get { label.text }
        set {
            guard label.text != newValue else { return }
            label.text = newValue
            invalidateIntrinsicContentSize()
        }
    }

    override var intrinsicContentSize: CGSize {
        let size = label.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
        return CGSize(
            width: ceil(size.width) + insets.left + insets.right,
            height: max(ceil(size.height) + insets.top + insets.bottom, minHeight))
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize { intrinsicContentSize }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.inset(by: insets)
    }

    func applyPalette(_ palette: HudPalette) {
        self.palette = palette
        label.textColor = warning ? palette.warning : palette.text
        if panelBackground { HudArt.apply(self, .panel, palette) }
    }
}

/// A key: an SF Symbol, a title, or both, at least 44 by 44. A small badge
/// in its corner carries a count or a state; `hold` answers a long press
/// with a tap of the Taptic Engine.
final class HudButton: UIControl, HudTinted {
    private let label = UILabel()
    private let icon = UIImageView()
    private let badgeLabel = UILabel()
    private let action: () -> Void
    private var palette = HudPalette.allied
    private var longPress: UILongPressGestureRecognizer?
    /// Drawn in the palette's accent (the tab shown, an armed order).
    var active = false { didSet { if active != oldValue { updateFill() } } }
    /// A count or a state in the top-right corner; nil hides it.
    var badge: String? {
        didSet {
            badgeLabel.text = badge.map { " \($0) " }
            badgeLabel.isHidden = badge == nil
            setNeedsLayout()
        }
    }
    /// A long press, for the second meaning of a key (lock an order, assign a team).
    var hold: (() -> Void)? {
        didSet {
            if hold != nil && longPress == nil {
                let press = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
                press.minimumPressDuration = 0.4
                addGestureRecognizer(press)
                longPress = press
            }
            longPress?.isEnabled = hold != nil
        }
    }
    private let insets = UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
    private var symbolImage: UIImage?
    /// The original sidebar's own picture for the key (a build tab, repair,
    /// sell), shown in its own colours in place of the symbol once drawn.
    var picture: UIImage? {
        didSet {
            guard picture !== oldValue else { return }
            icon.image = picture ?? symbolImage
            icon.contentMode = picture == nil ? .center : .scaleAspectFit
            icon.isHidden = icon.image == nil
            setNeedsLayout()
        }
    }

    /// `symbol` is an SF Symbol; with one, `title` is spoken, not shown,
    /// unless `showTitle`.
    init(_ title: String, symbol: String? = nil, showTitle: Bool = false, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        label.text = title
        styleHudText(label, size: 14)
        label.textAlignment = .center
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.isHidden = symbol != nil && !showTitle
        symbolImage = symbol.flatMap {
            UIImage(systemName: $0, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
        }
        icon.image = symbolImage
        icon.contentMode = .center
        icon.isHidden = icon.image == nil
        badgeLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .bold)
        badgeLabel.textColor = .black
        badgeLabel.textAlignment = .center
        badgeLabel.layer.cornerRadius = 7
        badgeLabel.layer.masksToBounds = true
        badgeLabel.isHidden = true
        for view in [label, icon, badgeLabel] as [UIView] {
            view.isUserInteractionEnabled = false
            addSubview(view)
        }
        isAccessibilityElement = true
        accessibilityLabel = title
        accessibilityTraits = .button
        addTarget(self, action: #selector(fire), for: .touchUpInside)
        applyPalette(palette)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func fire() { action() }

    @objc private func held(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, isEnabled, let hold else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        hold()
    }

    private var showsBoth: Bool { !label.isHidden && !icon.isHidden }

    override var intrinsicContentSize: CGSize {
        let text = label.isHidden ? .zero : label.intrinsicContentSize
        let glyph: CGFloat = icon.isHidden ? 0 : 22
        let gap: CGFloat = showsBoth ? 6 : 0
        return CGSize(
            width: max(ceil(text.width) + glyph + gap + insets.left + insets.right, 44),
            height: max(ceil(text.height) + insets.top + insets.bottom, 44))
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize { intrinsicContentSize }

    override func layoutSubviews() {
        super.layoutSubviews()
        if showsBoth {
            let content = bounds.inset(by: insets)
            icon.frame = CGRect(x: content.minX, y: content.minY, width: 22, height: content.height)
            label.frame = CGRect(x: content.minX + 28, y: content.minY,
                                 width: max(content.width - 28, 0), height: content.height)
        } else {
            icon.frame = picture == nil ? bounds : bounds.insetBy(dx: 3, dy: 3)
            label.frame = bounds.inset(by: insets)
        }
        let size = badgeLabel.intrinsicContentSize
        let width = max(size.width, 14)
        badgeLabel.frame = CGRect(x: bounds.width - width - 2, y: 2, width: width, height: 14)
    }

    override var isHighlighted: Bool { didSet { updateFill() } }

    override var isEnabled: Bool {
        didSet {
            alpha = isEnabled ? 1 : 0.35
            accessibilityTraits = isEnabled ? .button : [.button, .notEnabled]
        }
    }

    private func updateFill() {
        let down = active || isHighlighted
        HudArt.apply(self, down ? .keyDown : .key, palette)
        icon.tintColor = down ? .white : palette.text
        label.textColor = down ? .white : palette.text
    }

    func applyPalette(_ palette: HudPalette) {
        self.palette = palette
        badgeLabel.backgroundColor = palette.warning
        updateFill()
    }
}

/// A stack of HUD keys, sized by its content.
final class HudStack: UIStackView {
    init(_ axis: NSLayoutConstraint.Axis, _ views: [UIView] = []) {
        super.init(frame: .zero)
        self.axis = axis
        alignment = axis == .horizontal ? .center : .fill
        spacing = 4
        views.forEach(addArrangedSubview)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// A panel with a stack inside (the info card).
final class HudPanel: UIView, HudTinted {
    let stack: UIStackView

    init(_ stack: UIStackView, padding: UIEdgeInsets = UIEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)) {
        self.stack = stack
        super.init(frame: .zero)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding.left),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padding.right),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: padding.top),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -padding.bottom),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func applyPalette(_ palette: HudPalette) { HudArt.apply(self, .panel, palette) }
}

/// The bottom bar: a drag that starts on a cameo still scrolls it.
final class HudScrollView: UIScrollView {
    override func touchesShouldCancel(in view: UIView) -> Bool { true }
}

// MARK: - Cameos

/// One cameo of a factory or the selection: what it shows and what it does.
struct HudCameoData {
    let key: String
    let title: String
    var picture: String? = nil
    var enabled: Bool = true
    /// 0...1 while building or charging: the unfinished part is shaded by a
    /// clock wipe, as on the original sidebar.
    var progress: Double? = nil
    /// A word over the picture: Ready, On hold.
    var status: String? = nil
    /// How many are queued, or selected.
    var count: Int = 0
    /// Rimmed in the accent: ready to place, or armed.
    var lit: Bool = false
    var tap: (() -> Void)? = nil
    var hold: (() -> Void)? = nil
}

/// A cameo cell, reused while the game updates a queue so progress never
/// steals a pending long press.
final class HudCameo: UIControl, HudTinted {
    private var current: HudCameoData?
    private let image = UIImageView()
    private let name = UILabel()
    private let wipe = CAShapeLayer()
    private let status = UILabel()
    private let count = UILabel()
    private var longPress: UILongPressGestureRecognizer!
    private var palette = HudPalette.allied

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        layer.cornerRadius = 6
        layer.cornerCurve = .continuous
        backgroundColor = UIColor.black.withAlphaComponent(0.32)
        image.contentMode = .scaleAspectFill
        image.clipsToBounds = true
        styleHudText(name, size: 10)
        name.numberOfLines = 3
        name.textAlignment = .center
        name.adjustsFontSizeToFitWidth = true
        name.minimumScaleFactor = 0.7
        wipe.fillColor = UIColor.black.withAlphaComponent(0.6).cgColor
        styleHudText(status, size: 11)
        status.textAlignment = .center
        status.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .heavy)
        count.textColor = .black
        count.textAlignment = .center
        count.layer.cornerRadius = 7
        count.layer.masksToBounds = true
        addSubview(image)
        addSubview(name)
        layer.addSublayer(wipe)
        addSubview(status)
        addSubview(count)
        for view in [image, name, status, count] { view.isUserInteractionEnabled = false }
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        longPress = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        longPress.minimumPressDuration = 0.4
        addGestureRecognizer(longPress)
        isAccessibilityElement = true
        applyPalette(palette)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func tapped() { current?.tap?() }

    @objc private func held(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, isEnabled, let action = current?.hold else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        action()
    }

    override var isHighlighted: Bool { didSet { image.alpha = isHighlighted ? 0.6 : 1 } }

    override func layoutSubviews() {
        super.layoutSubviews()
        image.frame = bounds
        name.frame = bounds.insetBy(dx: 3, dy: 2)
        wipe.frame = bounds
        status.frame = CGRect(x: 0, y: bounds.height - 15, width: bounds.width, height: 15)
        let size = count.intrinsicContentSize
        let width = max(size.width, 14)
        count.frame = CGRect(x: bounds.width - width - 2, y: 2, width: width, height: 14)
        updateWipe()
    }

    private func updateWipe() {
        guard let progress = current?.progress, progress < 1 else {
            wipe.path = nil
            return
        }
        // The unfinished share, swept clockwise from twelve o'clock past the
        // finished one, reaching past the corners.
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = hypot(bounds.width, bounds.height)
        let start = -CGFloat.pi / 2 + 2 * .pi * CGFloat(max(progress, 0))
        let path = UIBezierPath()
        path.move(to: center)
        path.addArc(withCenter: center, radius: radius, startAngle: start, endAngle: 1.5 * .pi, clockwise: true)
        path.close()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wipe.path = path.cgPath
        CATransaction.commit()
    }

    func bind(_ data: HudCameoData, _ picture: UIImage?) {
        current = data
        if let picture, image.image !== picture { image.image = picture }
        image.isHidden = picture == nil
        name.text = data.title
        name.isHidden = picture != nil
        status.text = data.status
        status.isHidden = data.status == nil
        count.text = data.count > 1 ? " \(data.count) " : nil
        count.isHidden = data.count <= 1
        isEnabled = data.enabled && data.tap != nil
        longPress.isEnabled = data.hold != nil
        alpha = isEnabled ? 1 : 0.4
        // Only a cameo ready to place or armed wears a rim.
        layer.borderWidth = data.lit ? 2 : 0
        layer.borderColor = palette.accent.cgColor
        status.textColor = data.lit ? palette.accent : palette.text
        accessibilityLabel = [data.title, data.status, data.count > 1 ? "×\(data.count)" : nil]
            .compactMap { $0 }.joined(separator: ", ")
        accessibilityTraits = isEnabled ? .button : [.button, .notEnabled]
        setNeedsLayout()
    }

    func applyPalette(_ palette: HudPalette) {
        self.palette = palette
        name.textColor = palette.text
        count.backgroundColor = palette.warning
        if let current { bind(current, image.isHidden ? nil : image.image) }
    }
}
