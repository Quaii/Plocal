import SwiftUI

extension EnvironmentValues {
    /// The color the user picked. Nil keeps the app black and white.
    @Entry var accent: Color?
    /// What is readable on a surface filled with the accent color.
    @Entry var accentText: Color = .white
}

private struct SwitchTint: ViewModifier {
    @Environment(\.accent) private var accent
    func body(content: Content) -> some View { content.tint(accent ?? .green) }
}

private struct OnAccent: ViewModifier {
    @Environment(\.accentText) private var color
    func body(content: Content) -> some View { content.foregroundStyle(color) }
}

extension View {
    /// Switches are green, as everywhere on iOS, until the user picks a color.
    func switchTint() -> some View { modifier(SwitchTint()) }
    /// For words on a surface filled with the tint.
    func onAccent() -> some View { modifier(OnAccent()) }
}

#if os(iOS)
extension Color {
    /// What takes the accent's place without one: black on white, white on black. On glass, `.primary` would turn grey.
    static let plain = Color(.label)
}

/// The accent color as it is saved: nothing, the name of one of Apple's colors, or the user's own as six hex digits.
struct Accent: RawRepresentable, Hashable {
    static let key = "accent"
    static let none = Accent(rawValue: "")
    static let named = ["blue", "indigo", "purple", "pink", "red", "orange", "yellow", "green", "teal"].map(Accent.init(rawValue:))
    var rawValue: String

    init(rawValue: String) { self.rawValue = rawValue }
    init(_ color: Color) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: nil)
        rawValue = [red, green, blue].map { String(format: "%02X", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
    }

    var isOwn: Bool { rawValue.count == 6 && UInt32(rawValue, radix: 16) != nil && !Self.named.contains(self) }

    var name: String {
        switch rawValue {
        case "blue": tr("Blue"); case "indigo": tr("Indigo"); case "purple": tr("Purple"); case "pink": tr("Pink"); case "red": tr("Red")
        case "orange": tr("Orange"); case "yellow": tr("Yellow"); case "green": tr("Green"); case "teal": tr("Teal")
        default: isOwn ? tr("Own color") : tr("Black and white")
        }
    }

    /// Exactly what was picked.
    var picked: UIColor? {
        switch rawValue {
        case "blue": return .systemBlue; case "indigo": return .systemIndigo; case "purple": return .systemPurple; case "pink": return .systemPink; case "red": return .systemRed
        case "orange": return .systemOrange; case "yellow": return .systemYellow; case "green": return .systemGreen; case "teal": return .systemTeal
        default:
            guard isOwn, let hex = UInt32(rawValue, radix: 16) else { return nil }
            return UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
    }

    /// The picked color, darker on white and lighter on black where it would be hard to read.
    var color: Color? {
        picked.map { picked in Color(UIColor { Self.readable(picked, $0) }) }
    }

    var text: Color {
        guard let picked else { return Color(.systemBackground) }
        return Color(UIColor { Self.brightness(Self.readable(picked, $0)) > 0.5 ? .black : .white })
    }

    /// The color for the black of the Dynamic Island and the Lock Screen, which don't know the app's settings.
    static var onBlack: String? {
        Accent(rawValue: UserDefaults.standard.string(forKey: key) ?? "").picked.map { Accent(Color(readable($0, UITraitCollection(userInterfaceStyle: .dark)))).rawValue }
    }

    static func readable(_ picked: UIColor, _ traits: UITraitCollection) -> UIColor {
        var color = picked.resolvedColor(with: traits)
        let isDark = traits.userInterfaceStyle == .dark
        for _ in 0..<20 {
            let brightness = brightness(color)
            if isDark, brightness < 0.17 { color = mix(color, 1) } else if !isDark, brightness > 0.48 { color = mix(color, 0) } else { break }
        }
        return color
    }

    private static func parts(_ color: UIColor) -> [CGFloat] {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: nil)
        return [red, green, blue].map { min(max($0, 0), 1) }
    }
    private static func mix(_ color: UIColor, _ target: CGFloat) -> UIColor {
        let mixed = parts(color).map { $0 + (target - $0) * 0.1 }
        return UIColor(red: mixed[0], green: mixed[1], blue: mixed[2], alpha: 1)
    }
    /// How bright it looks, from 0 to 1.
    static func brightness(_ color: UIColor) -> CGFloat {
        let linear = parts(color).map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }
}

struct AccentPicker: View {
    @AppStorage(Accent.key) private var accent = Accent.none

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 46), spacing: 6)], spacing: 10) {
            ForEach([.none] + Accent.named, id: \.self) { item in
                Button { accent = item } label: {
                    Circle().fill(item.picked.map { Color($0) } ?? .primary).frame(width: 32, height: 32).modifier(Ring(isOn: accent == item)).contentShape(.circle)
                }
                .buttonStyle(.plain).accessibilityLabel(item.name).accessibilityAddTraits(accent == item ? .isSelected : [])
            }
            ColorPicker("Own color", selection: Binding { accent.picked.map { Color($0) } ?? .blue } set: { accent = Accent($0) }, supportsOpacity: false).labelsHidden()
                .modifier(Ring(isOn: accent.isOwn))
        }
        .padding(.vertical, 6)
        .haptic(.selection, trigger: accent)
    }

    private struct Ring: ViewModifier {
        let isOn: Bool
        func body(content: Content) -> some View {
            content.frame(width: 44, height: 44).overlay { if isOn { Circle().strokeBorder(.primary, lineWidth: 2.5) } }
        }
    }
}
#endif
