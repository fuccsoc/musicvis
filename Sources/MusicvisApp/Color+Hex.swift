import AppKit
import SwiftUI

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var rgb: UInt64 = 0
        guard cleaned.count == 6, Scanner(string: cleaned).scanHexInt64(&rgb) else {
            self = .white
            return
        }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        self = Color(red: r, green: g, blue: b)
    }

    func toHexString() -> String {
        guard let nsColor = NSColor(self).usingColorSpace(.sRGB) else {
            return "#ffffff"
        }
        let r = Int((max(0, min(1, nsColor.redComponent)) * 255.0).rounded())
        let g = Int((max(0, min(1, nsColor.greenComponent)) * 255.0).rounded())
        let b = Int((max(0, min(1, nsColor.blueComponent)) * 255.0).rounded())
        return String(format: "#%02x%02x%02x", r, g, b)
    }
}
