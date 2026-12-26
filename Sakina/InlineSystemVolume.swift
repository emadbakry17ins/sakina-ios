import CoreFoundation
import MediaPlayer
import UIKit
import WebKit

/// One actual system output slider, placed in the visible web player slot.
/// Moving it between the players keeps the system in charge of the level,
/// including hardware buttons and routes. There is no JS volume setter.
final class InlineSystemVolume {
    static let capability = WKUserScript(source: """
        if (location.origin === 'https://alsakina.neocities.org')
          Object.defineProperty(window, '__sakinaInlineSystemVolume', {value: true});
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true)

    private var slider: MPVolumeView?

    func hide() {
        slider?.isHidden = true
    }

    func update(_ body: [String: Any], in webView: WKWebView) {
        func number(_ key: String) -> CGFloat? {
            guard let n = body[key] as? NSNumber,
                  CFGetTypeID(n) != CFBooleanGetTypeID(),
                  n.doubleValue.isFinite else { return nil }
            return CGFloat(n.doubleValue)
        }
        guard let style = body["style"] as? String,
              ["light", "dark", "mono"].contains(style),
              let x = number("x"), let y = number("y"),
              let w = number("width"), let h = number("height"),
              let vw = number("viewportWidth"), (100...8000).contains(vw),
              x >= 0, y >= 0, w > 0, h > 0, x + w <= vw + 1,
              webView.bounds.width > 0 else { hide(); return }
        // CSS visual-viewport coordinates -> UIKit points. Use only
        // the width ratio; changing toolbars/keyboard need not scale y.
        let scale = webView.bounds.width / vw
        let frame = CGRect(x: x * scale, y: y * scale,
                           width: w * scale, height: h * scale)
        guard frame.width >= 46, (32...90).contains(frame.height),
              frame.maxX <= webView.bounds.width + 1,
              frame.maxY <= webView.bounds.height + 1 else { hide(); return }

        let view: MPVolumeView
        if let slider {
            view = slider
        } else {
            view = MPVolumeView(frame: frame)
            view.backgroundColor = .clear
            view.showsVolumeSlider = true
            view.showsRouteButton = false
            view.semanticContentAttribute = .forceLeftToRight
            view.accessibilityLabel = "مستوى صوت الوسائط"
            webView.addSubview(view)
            slider = view
        }
        if view.frame != frame { view.frame = frame }
        let appearance: UIUserInterfaceStyle = style == "light" ? .light : .dark
        if view.overrideUserInterfaceStyle != appearance {
            view.overrideUserInterfaceStyle = appearance
        }
        let tint: UIColor = style == "mono" ? .white
            : (style == "light" ? UIColor(red: 0.04, green: 0.42, blue: 0.31, alpha: 1)
                                : UIColor(red: 0.92, green: 0.80, blue: 0.50, alpha: 1))
        if view.tintColor != tint { view.tintColor = tint }
        if view.isHidden { view.isHidden = false }
        webView.bringSubviewToFront(view)
    }
}
