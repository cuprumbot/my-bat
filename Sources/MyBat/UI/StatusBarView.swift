import AppKit
import MyBatCore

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
        let scale: CGFloat = 2.0
        let pixelWidth = Int(ceil(width * scale))
        let pixelHeight = Int(ceil(height * scale))

        // Pre-rasterize into a crisp 2x bitmap so CoreText never re-runs during status bar repaints.
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return NSImage(size: NSSize(width: width, height: height))
        }
        rep.size = NSSize(width: width, height: height)

        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = context

            let visualGap: CGFloat = 2.0
            let totalCapHeight = bottomFont.capHeight + visualGap + topFont.capHeight
            let bottomBaseline = (height - totalCapHeight) / 2.0 - 0.5
            let topBaseline = bottomBaseline + bottomFont.capHeight + visualGap

            bottomAttr.draw(at: NSPoint(
                x: sideInset,
                y: bottomBaseline + bottomFont.descender
            ))
            topAttr.draw(at: NSPoint(
                x: sideInset,
                y: topBaseline + topFont.descender
            ))
        }
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: NSSize(width: width, height: height))
        image.addRepresentation(rep)
        image.isTemplate = false
        return image
    }
}
