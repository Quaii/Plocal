import SwiftUI

extension LayoutDirection {
    /// The direction a language is read in. An empty code means the language the app was started in.
    static func reading(_ code: String) -> LayoutDirection {
        let language = Locale.Language(identifier: code.isEmpty ? Bundle.main.preferredLocalizations.first ?? "en" : code)
        return language.characterDirection == .rightToLeft ? .rightToLeft : .leftToRight
    }
}

extension String {
    /// The direction these words are read in: that of the first letter that has one. Nil without any letter.
    var readingDirection: LayoutDirection? {
        for letter in unicodeScalars where letter.properties.isAlphabetic {
            switch letter.value { case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF: return .rightToLeft; default: return .leftToRight }
        }
        return nil
    }
}

#if os(iOS)
/// The words of a field start where the app's language starts. By itself a field follows the language the app was started in.
private struct FieldStart: ViewModifier {
    @Environment(\.layoutDirection) private var direction
    func body(content: Content) -> some View {
        // "Leading" is left to iOS, which goes by the language of the start. "Trailing" isn't, so the far side of the other direction gives the right edge.
        content.multilineTextAlignment(isMirroredLate ? .trailing : .leading)
            .environment(\.layoutDirection, isMirroredLate ? (direction == .rightToLeft ? .leftToRight : .rightToLeft) : direction)
    }
    private var isMirroredLate: Bool { (direction == .rightToLeft) != (UIView.userInterfaceLayoutDirection(for: .unspecified) == .rightToLeft) }
}

extension View { func startsLikeText() -> some View { modifier(FieldStart()) } }
#else
extension View { func startsLikeText() -> some View { self } }
#endif

private struct OwnDirection: ViewModifier {
    let text: String
    @Environment(\.layoutDirection) private var direction
    func body(content: Content) -> some View {
        // The width is measured outside, so words of the other direction start at the other edge.
        content.frame(maxWidth: .infinity, alignment: .leading).environment(\.layoutDirection, text.readingDirection ?? direction)
    }
}

extension View {
    /// Lays out what somebody said or wrote as its own language is read, whatever language the app is in.
    func reads(like text: String) -> some View { modifier(OwnDirection(text: text)) }
}

/// Points forward while closed and down while open, in both reading directions.
struct FoldChevron: View {
    let isOpen: Bool
    @Environment(\.layoutDirection) private var direction

    var body: some View { Image(systemName: "chevron.forward").rotationEffect(.degrees(isOpen ? (direction == .rightToLeft ? -90 : 90) : 0)) }
}
