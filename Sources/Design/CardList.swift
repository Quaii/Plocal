import SwiftUI

/// A page of cards in the look of Home, with its title beside the back button. It is a list underneath, so rows can be swiped and long pages stay fast.
struct CardList<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        List {
            Group {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)).listRowSeparator(.hidden).listRowBackground(Color.clear)
        }
        .listStyle(.plain).listRowSpacing(0).environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden).contentMargins(.bottom, 28, for: .scrollContent).contentMargins(.top, 12, for: .scrollContent)
        .pinnedHeader(over: .homePage) { Color.clear.frame(height: 0) }.toolbarBackground(.hidden, for: .navigationBar)
        .background(Color.homePage.ignoresSafeArea())
        .modifier(PageTitle(title: Text(verbatim: title)))
    }
}

/// A name above cards.
struct CardHeading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.top, 20).padding(.bottom, 8).accessibilityAddTraits(.isHeader) }
}

/// One card in words, when there is nothing to show.
struct EmptyCard: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.subheadline).foregroundStyle(.secondary).padding(18).frame(maxWidth: .infinity, alignment: .leading).cardSurface() }
}

/// Which part of a card a row is. Rows that follow each other look like one card and can still be swiped one by one.
struct CardPiece: ViewModifier {
    let isFirst: Bool, isLast: Bool

    func body(content: Content) -> some View {
        let top: CGFloat = isFirst ? 26 : 0, bottom: CGFloat = isLast ? 26 : 0
        content.frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { if !isLast { Divider().opacity(0.6).padding(.horizontal, 18) } }
            .background(Color.homeCard, in: UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top))
    }
}

extension View {
    func cardPiece(first: Bool, last: Bool) -> some View { modifier(CardPiece(isFirst: first, isLast: last)) }
}

/// Choices side by side. The chosen one is filled with the accent color, which slides to the next.
struct PillPicker<Value: Hashable>: View {
    let options: [(value: Value, name: String)]
    @Binding var selection: Value
    @Environment(\.accent) private var accent
    @Environment(\.accentText) private var accentText
    @Namespace private var space

    var body: some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.value) { option in
                let isOn = option.value == selection
                Button { withAnimation(.move) { selection = option.value } } label: {
                    Text(option.name).font(.subheadline.weight(.semibold)).lineLimit(1).monospacedDigit()
                        .foregroundStyle(isOn ? (accent == nil ? Color(.systemBackground) : accentText) : .primary)
                        .padding(.horizontal, 15).frame(height: 36)
                        .background { if isOn { Capsule().fill(accent ?? .primary).matchedGeometryEffect(id: "chosen", in: space) } else { Capsule().fill(Color.homeCard).overlay { Capsule().strokeBorder(Color.primary.opacity(0.07)) } } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .haptic(.selection, trigger: selection)
    }
}
