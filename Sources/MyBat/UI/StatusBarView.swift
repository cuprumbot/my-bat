import AppKit
import MyBatCore

enum StatusBarImageRenderer {
    static func render(label: BatteryStateLabel, percent: Int) -> NSImage {
        let clamped = max(0, min(100, percent))
        let topText = label.rawValue
        let bottomText = "\(clamped)%"

        let topFont = NSFont.systemFont(ofSize: 7.5, weight: .regular)
        let bottomFont = NSFont.monospacedDigitSystemFont(ofSize: 13.0, weight: .regular)

        let topMeasure = NSAttributedString(string: topText, attributes: [.font: topFont]).size()
        let bottomMeasure = NSAttributedString(string: bottomText, attributes: [.font: bottomFont]).size()

        let height: CGFloat = 22
        let sideInset: CGFloat = 1.0
        let width = ceil(max(topMeasure.width, bottomMeasure.width)) + sideInset * 2
        let size = NSSize(width: width, height: height)

        // Pre-render crisp 2x white and black bitmaps once per value change.
        // Selecting the bitmap from NSAppearance.currentDrawing() at draw time follows the actual
        // menu bar wallpaper (staying white on black wallpaper even in Light Mode), avoids macOS
        // template double-dimming on unfocused displays, and never mutates button.image in a loop.
        let whiteRep = rasterize(
            topText: topText,
            bottomText: bottomText,
            topFont: topFont,
            bottomFont: bottomFont,
            inkColor: .white,
            size: size,
            sideInset: sideInset
        )
        let blackRep = rasterize(
            topText: topText,
            bottomText: bottomText,
            topFont: topFont,
            bottomFont: bottomFont,
            inkColor: .black,
            size: size,
            sideInset: sideInset
        )

        let image = NSImage(size: size, flipped: false) { rect in
            let isDarkMenuBar = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let rep = isDarkMenuBar ? whiteRep : blackRep
            rep?.draw(in: rect)
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func rasterize(
        topText: String,
        bottomText: String,
        topFont: NSFont,
        bottomFont: NSFont,
        inkColor: NSColor,
        size: NSSize,
        sideInset: CGFloat
    ) -> NSBitmapImageRep? {
        let scale: CGFloat = 2.0
        let pixelWidth = Int(ceil(size.width * scale))
        let pixelHeight = Int(ceil(size.height * scale))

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
            return nil
        }
        rep.size = size

        let topAttr = NSAttributedString(string: topText, attributes: [
            .font: topFont,
            .foregroundColor: inkColor
        ])
        let bottomAttr = NSAttributedString(string: bottomText, attributes: [
            .font: bottomFont,
            .foregroundColor: inkColor
        ])

        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = context

            let visualGap: CGFloat = 2.0
            let totalCapHeight = bottomFont.capHeight + visualGap + topFont.capHeight
            let bottomBaseline = (size.height - totalCapHeight) / 2.0 - 0.5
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
        return rep
    }
}
