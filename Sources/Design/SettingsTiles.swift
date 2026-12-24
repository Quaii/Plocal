import SwiftUI

// Cards of the settings that show at a glance what is set. The accent color is on the icons only.

/// An icon in the accent color, for a card or a row.
struct CardIcon: View {
    let name: String
    var width: CGFloat = 34
    @Environment(\.accent) private var accent
    init(_ name: String, width: CGFloat = 34) { self.name = name; self.width = width }
    var body: some View { Image(systemName: name).font(.title2).foregroundStyle(accent ?? .plain).frame(width: width, height: 34).accessibilityHidden(true) }
}

/// A white icon on a small square filled with the accent color, in the shape of the logos.
struct SolidIcon: View {
    let name: String
    var size: CGFloat = 34
    @Environment(\.accent) private var accent
    @Environment(\.accentText) private var accentText
    var body: some View {
        Image(systemName: name).font(.system(size: size * 0.44, weight: .medium)).foregroundStyle(accent == nil ? Color(.systemBackground) : accentText)
            .frame(width: size, height: size).background(accent ?? .plain, in: .rect(cornerRadius: size * 0.26)).accessibilityHidden(true)
    }
}

struct CardChevron: View {
    var body: some View { Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true) }
}

struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.6 : 1) }
}

/// The words on a card, each on one line. Long ones get a little smaller before they are cut.
struct CardWords: View {
    let title: Text, detail: Text
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            title.font(.headline).lineLimit(1).minimumScaleFactor(0.75)
            detail.font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
        }
    }
}

/// Half as wide as the page: an icon, a name and what is set now.
struct SettingsTile: View {
    let title: Text, icon: String, value: Text
    init(_ title: LocalizedStringKey, _ icon: String, _ value: Text) { self.title = Text(title); self.icon = icon; self.value = value }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardIcon(icon, width: 30)
            Spacer(minLength: 14)
            CardWords(title: title, detail: value)
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardSurface().contentShape(.rect(cornerRadius: 26))
    }
}

/// Two tiles of the same height beside each other, or below each other with very large text.
struct TilePair<One: View, Other: View>: View {
    @ViewBuilder let one: One
    @ViewBuilder let other: Other
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        if typeSize.isAccessibilitySize { VStack(spacing: 12) { one; other } } else { HStack(spacing: 12) { one; other }.fixedSize(horizontal: false, vertical: true) }
    }
}

/// How much of a model has arrived, in percent and megabytes, with buttons to pause and stop.
struct ModelProgress: View {
    let model: SpeechModel
    @Environment(SpeechModels.self) private var models

    var body: some View {
        switch models.states[model] ?? .absent {
        case .downloading(let part):
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(part, format: .percent.precision(.fractionLength(0)).locale(AppLanguage.current.locale)).font(.title2.weight(.semibold)).contentTransition(.numericText())
                        Text(verbatim: "\(models.isPaused ? tr("Paused") : tr("Downloading")) · \(tr("\(model.size(part)) of \(model.size(1))"))").font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .monospacedDigit().accessibilityElement(children: .combine)
                    Spacer(minLength: 0)
                    button(models.isPaused ? "play.fill" : "pause.fill", models.isPaused ? tr("Resume") : tr("Pause")) { models.setPaused(!models.isPaused) }
                    button("xmark", tr("Cancel")) { models.cancel(model) }
                }
                ProgressView(value: min(max(part, 0), 1)).accessibilityHidden(true)
            }
            .animation(.steady, value: part)
        case .preparing: StatusLine(text: tr("Preparing"))
        case .absent, .ready: EmptyView()
        }
    }

    private func button(_ icon: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).frame(width: 40, height: 40).background(Color.primary.opacity(0.08), in: .circle).contentShape(.circle) }
            .buttonStyle(CardButtonStyle()).accessibilityLabel(name)
    }
}

/// The one thing to do on a card.
struct CardAction: View {
    let title: String
    let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View {
        Button(action: action) { Text(title).font(.headline).lineLimit(1).minimumScaleFactor(0.7).onAccent().frame(maxWidth: .infinity).frame(height: 50).background(.tint, in: .capsule).contentShape(.capsule) }
            .buttonStyle(CardButtonStyle())
    }
}

/// One short line with a small icon, below cards.
struct PageNote: View {
    let text: String, icon: String
    init(_ text: String, icon: String) { self.text = text; self.icon = icon }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) { Image(systemName: icon).accessibilityHidden(true); Text(text).fixedSize(horizontal: false, vertical: true) }
            .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 6)
    }
}
