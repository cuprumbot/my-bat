import AppKit
import MyBatCore

final class AppearanceObserverView: NSView {
    var onAppearanceChange: (() -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }
}

enum StatusBarImageRenderer {
    static func render(
        label: BatteryStateLabel,
        percent: Int,
        isDarkMenuBar: Bool
    ) -> NSImage {
        let clamped = max(0, min(100, percent))
        let topText = label.rawValue
        let bottomText = "\(clamped)%"

        // Non-template pure white/black avoids macOS template double-dimming on unfocused displays,
        // matching Stats app brightness on both active (1.00) and inactive (0.66) menu bars.
        let inkColor: NSColor = isDarkMenuBar ? .white : .black

        let topFont = NSFont.systemFont(ofSize: 7.5, weight: .regular)
        let bottomFont = NSFont.monospacedDigitSystemFont(ofSize: 13.0, weight: .regular)

        let topAttributes: [NSAttributedString.Key: Any] = [
            .font: topFont,
            .foregroundColor: inkColor
        ]
        let bottomAttributes: [NSAttributedString.Key: Any] = [
            .font: bottomFont,
            .foregroundColor: inkColor
        ]

        let topAttr = NSAttributedString(string: topText, attributes: topAttributes)
        let bottomAttr = NSAttributedString(string: bottomText, attributes: bottomAttributes)

        let topSize = topAttr.size()
        let bottomSize = bottomAttr.size()

        let height: CGFloat = 22
        let sideInset: CGFloat = 1.0
        let width = ceil(max(topSize.width, bottomSize.width)) + sideInset * 2
        let size = NSSize(width: width, height: height)

        let image = NSImage(size: size, flipped: false) { _ in
            // Match Stats vertical geometry (measured at 2x Retina):
            // bottom ~18-19px cap height, 2pt gap, top ~10-11px cap height, flush-left aligned.
            let visualGap: CGFloat = 2.0
            let totalCapHeight = bottomFont.capHeight + visualGap + topFont.capHeight
            let bottomBaseline = (height - totalCapHeight) / 2.0 - 0.5
            let topBaseline = bottomBaseline + bottomFont.capHeight + visualGap

            let bottomPoint = NSPoint(
                x: sideInset,
                y: bottomBaseline + bottomFont.descender
            )
            let topPoint = NSPoint(
                x: sideInset,
                y: topBaseline + topFont.descender
            )

            bottomAttr.draw(at: bottomPoint)
            topAttr.draw(at: topPoint)
            return true
        }
        image.isTemplate = false
        return image
    }
}
