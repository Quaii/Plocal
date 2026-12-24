import SwiftUI

/// The app icon in all its colors. Each is an Icon Composer document in AppIcons, written by tools/make_icons.py.
/// iOS makes the default, dark, clear and tinted looks from it, so the app only picks the color.
enum HomeIcon: String, CaseIterable {
    case coral, mono, blue, indigo, purple, pink, red, orange, yellow, green, teal

    static let matchesKey = "iconMatchesAccent"

    /// The name iOS knows it by. The first one is the app's own icon and has none.
    var file: String? { self == .coral ? nil : "Icon" + rawValue.capitalized }

    var name: String { self == .coral ? tr("Coral") : self == .mono ? tr("Black and white") : Accent(rawValue: rawValue).name }

    /// The icon closest to an accent color. Without one, the app keeps its own.
    init(matching accent: Accent) {
        guard let picked = accent.picked else { self = .coral; return }
        if let same = HomeIcon(rawValue: accent.rawValue) { self = same; return }
        let color = Self.parts(picked)
        guard color.saturation > 0.18, color.brightness > 0.15 else { self = .mono; return }
        self = Self.allCases.filter { $0 != .mono }.min { Self.distance(Self.parts($0.color), color) < Self.distance(Self.parts($1.color), color) } ?? .coral
    }

    @MainActor static var current: HomeIcon { allCases.first { $0.file == UIApplication.shared.alternateIconName } ?? .coral }

    /// Puts it on the Home Screen. iOS then shows a short message of its own.
    @MainActor func use() async {
        guard UIApplication.shared.supportsAlternateIcons, UIApplication.shared.alternateIconName != file else { return }
        do { try await UIApplication.shared.setAlternateIconName(file) } catch { PlaudLog.write("The app icon stayed as it was: \(error.localizedDescription)") }
    }

    /// The sound bars, as in make_icons.py.
    var color: UIColor {
        switch self {
        case .coral: UIColor(red: 1, green: 0.31, blue: 0.22, alpha: 1)
        case .mono: .systemGray
        default: Accent(rawValue: rawValue).picked ?? .systemGray
        }
    }

    private typealias Parts = (hue: CGFloat, saturation: CGFloat, brightness: CGFloat)
    /// Mostly the hue. How strong the colors are decides between neighbours: a strong blue is blue and not indigo.
    private static func distance(_ one: Parts, _ other: Parts) -> CGFloat {
        let hue = abs(one.hue - other.hue)
        return min(hue, 1 - hue) + abs(one.saturation - other.saturation) * 0.1
    }
    private static func parts(_ color: UIColor) -> Parts {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
        color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        return (hue, saturation, brightness)
    }
}

/// The app icon drawn by the app itself: sound that turns into the letter P.
struct AppMark: View {
    let icon: HomeIcon
    var size: CGFloat = 60
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ink = Color(red: 0.08, green: 0.08, blue: 0.08), paper = Color(red: 0.965, green: 0.957, blue: 0.949), isDark = scheme == .dark
        Canvas { context, area in
            // The same shapes and the same place as in make_icons.py, on a square of 100.
            context.translateBy(x: area.width / 2, y: area.height / 2)
            context.scaleBy(x: area.width / 100 * 0.94, y: area.width / 100 * 0.94)
            context.translateBy(x: -50.25, y: -51.5)
            for bar in [CGRect(x: 14, y: 41, width: 8, height: 16), CGRect(x: 27, y: 31, width: 8, height: 36)] { context.fill(Path(roundedRect: bar, cornerRadius: 4), with: .color(Color(icon.color))) }
            var letter = Path()
            letter.move(to: CGPoint(x: 44, y: 80))
            letter.addLine(to: CGPoint(x: 44, y: 42))
            letter.addArc(center: CGPoint(x: 63, y: 42), radius: 19, startAngle: .degrees(180), endAngle: .degrees(90), clockwise: false)
            letter.addLine(to: CGPoint(x: 60, y: 61))
            context.stroke(letter, with: .color(isDark ? paper : ink), style: StrokeStyle(lineWidth: 9, lineCap: .round))
        }
        .frame(width: size, height: size).background(isDark ? ink : paper)
        .clipShape(.rect(cornerRadius: size * 0.235)).overlay { RoundedRectangle(cornerRadius: size * 0.235).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5) }
        .accessibilityHidden(true)
    }
}

/// Which icon the app has on the Home Screen: the one that goes with the accent color, or one of them all.
struct HomeIconPicker: View {
    @AppStorage(HomeIcon.matchesKey) private var matches = true
    @State private var current = HomeIcon.current

    var body: some View {
        Toggle("Match accent color", isOn: $matches).switchTint()
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 62), spacing: 8)], spacing: 10) {
            ForEach(HomeIcon.allCases, id: \.self) { icon in
                Button {
                    matches = false
                    current = icon
                    Task { await icon.use(); current = .current }
                } label: {
                    AppMark(icon: icon, size: 54).padding(4)
                        .overlay { if icon == current { RoundedRectangle(cornerRadius: 17).strokeBorder(.primary, lineWidth: 2.5) } }.contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel(icon.name).accessibilityAddTraits(icon == current ? .isSelected : [])
            }
        }
        .padding(.vertical, 8)
        .haptic(.selection, trigger: current)
        .onReceive(NotificationCenter.default.publisher(for: HomeIconFollower.changed)) { _ in current = .current }
    }
}

/// Changes the icon together with the accent color, if that is wanted.
struct HomeIconFollower: ViewModifier {
    static let changed = Notification.Name("HomeIconChanged")
    let accent: Accent, isReady: Bool
    @AppStorage(HomeIcon.matchesKey) private var matches = true

    private struct Wish: Equatable { let accent: Accent, matches: Bool, isReady: Bool }

    func body(content: Content) -> some View {
        content.task(id: Wish(accent: accent, matches: matches, isReady: isReady)) {
            guard matches, isReady, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
            // Whoever tries out colors gets one message in the end, and none while the color picker is still open.
            repeat { try? await Task.sleep(for: .seconds(0.8)); if Task.isCancelled { return } } while isCovered
            await HomeIcon(matching: accent).use()
            NotificationCenter.default.post(name: Self.changed, object: nil)
        }
    }

    private var isCovered: Bool {
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        return scene?.activationState != .foregroundActive || scene?.keyWindow?.rootViewController?.presentedViewController != nil
    }
}
