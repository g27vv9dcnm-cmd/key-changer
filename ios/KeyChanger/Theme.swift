import SwiftUI

/// PC 版(static/style.css)と同じ色
enum Theme {
    static let background = color(light: 0xF6F5F2, dark: 0x161615)
    static let card = color(light: 0xFFFFFF, dark: 0x222220)
    static let text = color(light: 0x1D1C1A, dark: 0xEFEDE8)
    static let muted = color(light: 0x6B6862, dark: 0xA19D95)
    static let accent = color(light: 0x2F6FDB, dark: 0x6A9CF0)
    static let accentText = color(light: 0xFFFFFF, dark: 0x0E1420)
    static let accentSoft = color(light: 0xE6EEFC, dark: 0x24324A)
    static let track = color(light: 0xDAD8D2, dark: 0x3B3A37)
    static let caution = color(light: 0xB25E00, dark: 0xF2A541)
    static let danger = color(light: 0xC22F1E, dark: 0xFF7B68)
    static let errorBackground = color(light: 0xFDECEA, dark: 0x3D1F1B)
    static let errorText = color(light: 0xA12A1F, dark: 0xFFB4AA)

    private static func color(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}

/// 上下に送る画面の中に置く、ボタンの形。
/// iOS 18 では、下から出した画面の中を、ボタンの上から指で送ると、送っただけでボタンが押される(iPhone 側の不具合)。
/// 指が動いたら押したことにならない「タップ」で受けて、選んだ設定が勝手に変わらないようにする
struct TapOnlyButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .onTapGesture { configuration.trigger() }
            .accessibilityAddTraits(.isButton)
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
