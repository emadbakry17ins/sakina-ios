import AVFoundation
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
    private var levelBar: UIView?
    private var volumeObservation: NSKeyValueObservation?

    func hide() {
        slider?.isHidden = true
        levelBar?.isHidden = true
    }

    /// A slimmer thumb than the system one, drawn here so it stays a
    /// single vector-free capsule at any screen scale.
    private static func thumbImage(diameter: CGFloat) -> UIImage {
        let size = CGSize(width: diameter, height: diameter)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor.white.setFill()
            context.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size))
        }.withRenderingMode(.alwaysTemplate)
    }

    /// Apply the thin thumb once per slider and start watching the real
    /// output level, so the bar under the slider shows where the level is.
    private func styleSlider(_ view: MPVolumeView) {
        guard let system = view.subviews.compactMap({ $0 as? UISlider }).first,
              system.tag != 0x5341 else { return }
        system.tag = 0x5341
        let thumb = Self.thumbImage(diameter: 12)
        system.setThumbImage(thumb, for: .normal)
        system.setThumbImage(thumb, for: .highlighted)
        volumeObservation = AVAudioSession.sharedInstance()
            .observe(\.outputVolume, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { self?.layoutLevelBar() }
            }
        layoutLevelBar()
    }

    /// Thin capsule under the slider whose width is the system output
    /// level. It never takes touches; the MPVolumeView keeps them all.
    private func layoutLevelBar() {
        guard let slider, let host = slider.superview else { return }
        let frame = slider.frame
        guard frame.width > 20, frame.height > 8 else { return }
        let bar: UIView
        if let levelBar {
            bar = levelBar
        } else {
            bar = UIView()
            bar.isUserInteractionEnabled = false
            bar.layer.cornerRadius = 1.5
            bar.tag = 0x5342
            host.addSubview(bar)
            levelBar = bar
        }
        let level = CGFloat(AVAudioSession.sharedInstance().outputVolume)
        let height: CGFloat = 3
        bar.frame = CGRect(x: frame.minX + 6,
                           y: frame.maxY - height - 1,
                           width: max(0, (frame.width - 12) * level),
                           height: height)
        bar.backgroundColor = slider.tintColor.withAlphaComponent(0.55)
        bar.isHidden = slider.isHidden
        host.bringSubviewToFront(bar)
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
        styleSlider(view)
        if let bar = levelBar, let host = view.superview {
            host.bringSubviewToFront(bar)
            layoutLevelBar()
        }
    }
}
