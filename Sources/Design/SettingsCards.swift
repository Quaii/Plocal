import SwiftUI

// The look of the settings: white cards on the page colour of Home. The Mac app keeps the look of a Mac settings window.

/// A settings page. Its title is large at the top and moves into the bar once it has been scrolled away.
struct SettingsForm<Content: View>: View {
    var title: Text?
    let content: Content

    init(_ title: Text? = nil, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }

    var body: some View {
        #if os(iOS)
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        // Rows fade into the page below the bar, as they do on Home.
        .pinnedHeader(over: .homePage) { Color.clear.frame(height: 0) }.toolbarBackground(.hidden, for: .navigationBar)
        .background(Color.homePage.ignoresSafeArea())
        .cardRows()
        .modifier(PageTitle(title: title))
        #else
        Form { content }.formStyle(.grouped).navigationTitle(title ?? Text(verbatim: ""))
        #endif
    }
}

#if os(iOS)
/// The title in the bar, on the same line as the back button.
struct PageTitle: ViewModifier {
    let title: Text?
    func body(content: Content) -> some View {
        if let title {
            content.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .principal) { title.font(.headline).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader) } }
        } else { content }
    }
}
#endif

/// Rows on one card, with a name above and an explanation below.
struct SettingsSection<Header: View, Content: View, Footer: View>: View {
    let content: Content, header: Header, footer: Footer

    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) { self.content = content(); self.header = header(); self.footer = footer() }

    var body: some View {
        #if os(iOS)
        VStack(alignment: .leading, spacing: 9) {
            SectionTitle { header }.padding(.bottom, 2)
            _VariadicView.Tree(CardRows()) { content }
            footer.font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 6).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        #else
        Section { content } header: { header } footer: { footer }
        #endif
    }
}

extension SettingsSection where Header == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) { self.init(content: content, header: { EmptyView() }, footer: footer) }
}
extension SettingsSection where Footer == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) { self.init(content: content, header: header, footer: { EmptyView() }) }
}
extension SettingsSection where Header == EmptyView, Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) { self.init(content: content, header: { EmptyView() }, footer: { EmptyView() }) }
}
extension SettingsSection where Header == Text, Footer == EmptyView {
    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) { self.init(content: content, header: { Text(title) }, footer: { EmptyView() }) }
}

#if os(iOS)
/// The name of a group. It is clearly larger than the rows below it, and its explanation clearly smaller.
struct SectionTitle<Words: View>: View {
    @ViewBuilder let words: Words
    var body: some View { words.font(.title3.weight(.bold)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.75).padding(.horizontal, 6).accessibilityAddTraits(.isHeader) }
}

private enum RowSize { static let side: CGFloat = 18, top: CGFloat = 12 }

/// Puts each view on a row of its own, with a line between them. Without any there is no card.
private struct CardRows: _VariadicView_UnaryViewRoot {
    @ViewBuilder func body(children: _VariadicView.Children) -> some View {
        if !children.isEmpty {
            VStack(spacing: 0) {
                ForEach(children) { child in
                    child.frame(maxWidth: .infinity, minHeight: 30, alignment: .leading).padding(.horizontal, RowSize.side).padding(.vertical, RowSize.top)
                    if child.id != children.last?.id { Divider().opacity(0.6).padding(.horizontal, RowSize.side) }
                }
            }
            .cardSurface()
        }
    }
}

/// Makes the whole row react, also its margins.
struct RowButtonStyle: ButtonStyle {
    enum Kind { case action, choice, page }
    let kind: Kind
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            if kind == .action { configuration.label.fontWeight(.medium).foregroundStyle(configuration.role == .destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.tint)).frame(maxWidth: .infinity, alignment: .leading) }
            else { configuration.label.frame(maxWidth: .infinity, alignment: .leading) }
            if kind == .page { Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true) }
        }
        .frame(minHeight: 30)
        .padding(.horizontal, RowSize.side).padding(.vertical, RowSize.top)
        .background(Color.primary.opacity(configuration.isPressed ? 0.06 : 0)).contentShape(.rect)
        .padding(.horizontal, -RowSize.side).padding(.vertical, -RowSize.top)
        .opacity(isEnabled ? 1 : 0.4)
    }
}

private struct RowContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label
            Spacer(minLength: 0)
            configuration.content.foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }
}

extension View {
    /// Buttons and values on cards look as they do in the settings.
    func cardRows() -> some View { buttonStyle(RowButtonStyle(kind: .action)).labeledContentStyle(RowContentStyle()) }

    /// The same surface as the cards on Home.
    func cardSurface() -> some View {
        background(Color.homeCard).clipShape(.rect(cornerRadius: 26))
            .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(Color.primary.opacity(0.07)).allowsHitTesting(false) }
    }
}
#endif

extension View {
    /// For a row that picks something, which keeps the colour of its text.
    func choiceRow() -> some View {
        #if os(iOS)
        buttonStyle(RowButtonStyle(kind: .choice))
        #else
        buttonStyle(.plain)
        #endif
    }
}

/// A row that opens a page.
struct PageLink<Label: View, Destination: View>: View {
    private let link: NavigationLink<Label, Destination>

    init(@ViewBuilder destination: () -> Destination, @ViewBuilder label: () -> Label) { link = NavigationLink(destination: destination, label: label) }

    var body: some View {
        #if os(iOS)
        link.buttonStyle(RowButtonStyle(kind: .page))
        #else
        link
        #endif
    }
}

extension PageLink where Destination == Never {
    init(value: some Hashable, @ViewBuilder label: () -> Label) { link = NavigationLink(value: value, label: label) }
}

/// A row with a choice behind it. Pickers show their name only in Apple's own forms.
struct RowPicker<Value: Hashable, Options: View>: View {
    let title: LocalizedStringKey
    @Binding var selection: Value
    let options: Options

    init(_ title: LocalizedStringKey, selection: Binding<Value>, @ViewBuilder options: () -> Options) { self.title = title; _selection = selection; self.options = options() }

    var body: some View {
        #if os(iOS)
        // iOS breaks the chosen value into two lines as soon as it gets tight, so it keeps its full width if there is any way.
        ViewThatFits(in: .horizontal) {
            row(Text(title).fixedSize(), isWhole: true)
            row(Text(title).font(.subheadline).fixedSize(), isWhole: true)
            row(Text(title), isWhole: false)
        }
        #else
        Picker(title, selection: $selection) { options }
        #endif
    }

    #if os(iOS)
    private func row(_ name: some View, isWhole: Bool) -> some View {
        HStack(spacing: 4) {
            name.accessibilityHidden(true)
            Spacer(minLength: 0)
            Picker(title, selection: $selection) { options }.pickerStyle(.menu).labelsHidden().tint(.secondary).buttonStyle(.borderless).fixedSize(horizontal: isWhole, vertical: false).padding(.vertical, -4).padding(.trailing, -12)
        }
    }
    #endif
}

/// One of several rows of which one is ticked.
struct ChoiceRow<Label: View>: View {
    let isPicked: Bool
    let pick: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 12) {
                label
                Spacer(minLength: 0)
                if isPicked { Image(systemName: "checkmark").fontWeight(.semibold).accessibilityHidden(true) }
            }
            .contentShape(.rect)
        }
        .choiceRow().accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}
