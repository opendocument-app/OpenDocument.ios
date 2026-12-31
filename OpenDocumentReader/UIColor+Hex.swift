import UIKit

extension UIColor {

    /// From `#rrggbb`.
    convenience init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: String(hex.dropFirst())).scanHexInt64(&value)

        self.init(
            red: CGFloat((value >> 16) & 0xff) / 255,
            green: CGFloat((value >> 8) & 0xff) / 255,
            blue: CGFloat(value & 0xff) / 255,
            alpha: 1)
    }

    /// As `#rrggbb`, which is what the page takes.
    var hexString: String {
        let rgb = deviceRGB.map { Int(($0 * 255).rounded()) }

        return String(format: "#%02x%02x%02x", rgb[0], rgb[1], rgb[2])
    }

    /// As the `[r, g, b]` in 0...1 that the pdf markers take. A wide-gamut
    /// colour from the picker is clamped into sRGB.
    var deviceRGB: [Double] {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        getRed(&red, green: &green, blue: &blue, alpha: nil)

        return [red, green, blue].map { Double(min(max($0, 0), 1)) }
    }
}
