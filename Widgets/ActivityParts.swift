import AppIntents
import SwiftUI

/// The recorder on a card, as in the app.
struct RecorderTile: View {
    let picture: String, size: CGFloat
    var body: some View {
        Image(picture).resizable().scaledToFit().padding(size * 0.12).frame(width: size, height: size)
            .background(ActivityLook.surface, in: .rect(cornerRadius: size * 0.28))
            .overlay { RoundedRectangle(cornerRadius: size * 0.28).strokeBorder(.white.opacity(0.12)) }.accessibilityHidden(true)
    }
}

/// The app's solid icons: the accent color with the symbol cut out of it.
struct SolidTile: View {
    let symbol: String, look: ActivityLook, size: CGFloat
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(look.ink).frame(width: size, height: size)
            .background(look.color, in: .rect(cornerRadius: size * 0.28)).accessibilityHidden(true)
    }
}

/// A wide button with its name for the open island, or a round one for the Lock Screen.
struct ActivityButton<Action: LiveActivityIntent>: View {
    let title: LocalizedStringKey, symbol: String
    /// Filled with the accent color. Nil makes a quiet one.
    var look: ActivityLook?
    var isRound = false
    /// iOS cuts off what doesn't fit into 160 points of open island.
    var height: CGFloat = 40
    let action: Action

    var body: some View {
        let color = look?.color ?? ActivityLook.surface
        Button(intent: action) {
            if isRound { Image(systemName: symbol).font(.body.weight(.semibold)).frame(width: 48, height: 48).background(color, in: .circle) }
            else {
                HStack(spacing: 7) { Image(systemName: symbol).font(.footnote.weight(.bold)); Text(title).lineLimit(1).minimumScaleFactor(0.7) }
                    .font(.subheadline.weight(.semibold)).padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: height).background(color, in: .capsule)
            }
        }
        .buttonStyle(.plain).foregroundStyle(look?.ink ?? .white).accessibilityLabel(title)
    }
}

extension View {
    /// Texts and order as in the app, whatever language the iPhone is set to.
    func spoken(_ locale: Locale, _ direction: LayoutDirection) -> some View { environment(\.locale, locale).environment(\.layoutDirection, direction) }
    /// The black card on the Lock Screen.
    func activityCard() -> some View { padding(16).foregroundStyle(.white) }
}
