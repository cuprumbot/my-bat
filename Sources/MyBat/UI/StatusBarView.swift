import AppKit
import MyBatCore

enum StatusBarImageRenderer {
    static func render(label: BatteryStateLabel, percent: Int) -> NSImage {
        let clamped = max(0, min(100, percent))
        let topText = label.rawValue
        let bottomText = "\(clamped)%"

        let topFont = NSFont.systemFont(ofSize: 6.5, weight: .semibold)
        let bottomFont = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .semibold)

        let topAttributes: [NSAttributedString.Key: Any] = [
            .font: topFont,
            .foregroundColor: NSColor.black,
            .kern: 0.45
        ]
        let bottomAttributes: [NSAttributedString.Key: Any] = [
            .font: bottomFont,
            .foregroundColor: NSColor.black
        ]

        let topAttr = NSAttributedString(string: topText, attributes: topAttributes)
        let bottomAttr = NSAttributedString(string: bottomText, attributes: bottomAttributes)

        let topSize = topAttr.size()
        let bottomSize = bottomAttr.size()

        let height: CGFloat = 22
        let width = max(28, ceil(max(topSize.width, bottomSize.width)) + 2)
        let size = NSSize(width: width, height: height)

        let image = NSImage(size: size, flipped: false) { _ in
            // Center the two cap-height blocks vertically with a crisp 2pt gap.
            let visualGap: CGFloat = 2.0
            let totalCapHeight = bottomFont.capHeight + visualGap + topFont.capHeight
            let bottomBaseline = (height - totalCapHeight) / 2.0
            let topBaseline = bottomBaseline + bottomFont.capHeight + visualGap

            // NSAttributedString.draw(at:) places the bottom of the line box (baseline + descender).
            let bottomPoint = NSPoint(
                x: (width - bottomSize.width) / 2.0,
                y: bottomBaseline + bottomFont.descender
            )
            let topPoint = NSPoint(
                x: (width - topSize.width) / 2.0,
                y: topBaseline + topFont.descender
            )

            bottomAttr.draw(at: bottomPoint)
            topAttr.draw(at: topPoint)
            return true
        }
        image.isTemplate = true
        return image
    }
}
