import AppKit
import MyBatCore

enum StatusBarImageRenderer {
    static func render(label: BatteryStateLabel, percent: Int) -> NSImage {
        let clamped = max(0, min(100, percent))
        let text = "\(clamped)%"
        let symbolName = stateSymbolName(for: label, percent: clamped)
        let symbolPointSize: CGFloat = (label == .battery) ? 11.0 : 11.5

        let font = NSFont.monospacedDigitSystemFont(ofSize: 14.0, weight: .medium)
        let textSize = NSAttributedString(string: text, attributes: [.font: font]).size()

        let iconGap: CGFloat = 3.5
        let sideInset: CGFloat = 2.0
        let height: CGFloat = 22.0

        let sampleConfig = NSImage.SymbolConfiguration(pointSize: symbolPointSize, weight: .medium)
        let sampleSymbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(sampleConfig)
        let iconSize = sampleSymbol?.size ?? NSSize(width: 14, height: 11)

        let width = ceil(sideInset + iconSize.width + iconGap + textSize.width + sideInset)
        let size = NSSize(width: width, height: height)

        // Pre-render crisp 2x white and black bitmaps once per value/state change.
        // Selecting via NSAppearance.currentDrawing() follows the actual menu bar wallpaper
        // (white over black wallpaper even in Light Mode, black over light wallpaper),
        // avoids macOS template double-dimming on unfocused displays, and keeps CPU at 0.0%.
        let whiteRep = rasterize(
            symbolName: symbolName,
            symbolPointSize: symbolPointSize,
            iconSize: iconSize,
            text: text,
            font: font,
            textSize: textSize,
            inkColor: .white,
            size: size,
            sideInset: sideInset,
            iconGap: iconGap
        )
        let blackRep = rasterize(
            symbolName: symbolName,
            symbolPointSize: symbolPointSize,
            iconSize: iconSize,
            text: text,
            font: font,
            textSize: textSize,
            inkColor: .black,
            size: size,
            sideInset: sideInset,
            iconGap: iconGap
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

    private static func stateSymbolName(for label: BatteryStateLabel, percent: Int) -> String {
        switch label {
        case .charging:
            return "bolt.fill"
        case .plugged:
            return "powerplug.fill"
        case .battery:
            switch percent {
            case 88...100: return "battery.100percent"
            case 63...87:  return "battery.75percent"
            case 38...62:  return "battery.50percent"
            case 13...37:  return "battery.25percent"
            default:       return "battery.0percent"
            }
        }
    }

    private static func rasterize(
        symbolName: String,
        symbolPointSize: CGFloat,
        iconSize: NSSize,
        text: String,
        font: NSFont,
        textSize: NSSize,
        inkColor: NSColor,
        size: NSSize,
        sideInset: CGFloat,
        iconGap: CGFloat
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

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: symbolPointSize, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [inkColor]))
        let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(symbolConfig)

        let textAttr = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: inkColor
        ])

        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = context

            // Center text cap height vertically in the 22pt menu bar, align icon midY to cap center.
            let textBaseline = (size.height - font.capHeight) / 2.0
            let capCenterY = textBaseline + font.capHeight / 2.0

            if let symbol {
                let iconRect = NSRect(
                    x: sideInset,
                    y: capCenterY - iconSize.height / 2.0,
                    width: iconSize.width,
                    height: iconSize.height
                )
                symbol.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            }

            let textPoint = NSPoint(
                x: sideInset + iconSize.width + iconGap,
                y: textBaseline + font.descender
            )
            textAttr.draw(at: textPoint)
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }
}
