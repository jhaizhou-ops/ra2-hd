import UIKit

// The HUD's material: translucent black over the battlefield, without a rim,
// so the field shows through every key. The side's colour fills a pressed or
// active key.

enum HudArt {
    enum Kind: Hashable { case key, keyDown, panel }

    /// Dresses `view` in the `kind` material of `palette`'s side.
    @MainActor static func apply(_ view: UIView, _ kind: Kind, _ palette: HudPalette) {
        let layer = view.layer
        layer.contents = nil
        layer.cornerRadius = 8
        layer.cornerCurve = .continuous
        layer.borderWidth = 0
        switch kind {
        case .panel:
            view.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        case .key:
            view.backgroundColor = UIColor.black.withAlphaComponent(0.32)
        case .keyDown:
            view.backgroundColor = palette.accent.withAlphaComponent(0.45)
        }
    }
}
