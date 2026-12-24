import SwiftUI

/// The app's look on the black of the Dynamic Island and the Lock Screen: black, white and the accent color, always solid.
struct ActivityLook {
    /// Six hex digits, already light enough for black. Nil or empty means that the user has no accent color.
    let accent: String?

    private var parts: (red: Double, green: Double, blue: Double)? {
        guard let accent, accent.count == 6, let hex = UInt32(accent, radix: 16) else { return nil }
        return (Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255)
    }

    var color: Color { parts.map { Color(red: $0.red, green: $0.green, blue: $0.blue) } ?? .white }
    /// What can be read on a surface in that color.
    var ink: Color { isBright ? .black : .white }
    var isBright: Bool {
        guard let parts else { return true }
        func linear(_ part: Double) -> Double { part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(parts.red) + 0.7152 * linear(parts.green) + 0.0722 * linear(parts.blue) > 0.5
    }

    /// A quiet button or tile.
    static let surface = Color(white: 0.17)
}

/// The app's mark without its paper: sound that turns into the letter P.
struct SoundMark: View {
    let sound: Color, letter: Color
    var size: CGFloat = 20

    var body: some View {
        Canvas { context, area in
            // The same shapes as in AppMark. They are 66 wide and 62 high.
            let scale = area.height / 62
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -14, y: -22 + 3.5)
            for bar in [CGRect(x: 14, y: 41, width: 8, height: 16), CGRect(x: 27, y: 31, width: 8, height: 36)] { context.fill(Path(roundedRect: bar, cornerRadius: 4), with: .color(sound)) }
            var path = Path()
            path.move(to: CGPoint(x: 44, y: 75))
            path.addLine(to: CGPoint(x: 44, y: 42))
            path.addArc(center: CGPoint(x: 63, y: 42), radius: 19, startAngle: .degrees(180), endAngle: .degrees(90), clockwise: false)
            path.addLine(to: CGPoint(x: 60, y: 61))
            context.stroke(path, with: .color(letter), style: StrokeStyle(lineWidth: 9, lineCap: .round))
        }
        .frame(width: size * 73 / 62, height: size).accessibilityHidden(true)
        // A letter is never mirrored.
        .environment(\.layoutDirection, .leftToRight)
    }
}
