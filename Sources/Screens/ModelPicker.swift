import SwiftUI

/// The model that answers, as a button in the input bar of Ask.
struct ModelPill: View {
    let isOpen: Bool
    let action: () -> Void
    private var catalog: ModelCatalog { .shared }

    var body: some View {
        let title = catalog.current.canAnswer ? catalog.title(of: catalog.current) : tr("Choose a model")
        Button(action: action) {
            HStack(spacing: 7) {
                ZStack { ModelIcon(model: catalog.current).id(catalog.current.service).transition(.swap) }
                Text(title).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle).contentTransition(.numericText())
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).opacity(isOpen ? 0 : 1)
            }
            .padding(.leading, 8).padding(.trailing, 10).frame(height: 36)
            .background(Color.primary.opacity(isOpen ? 0.1 : 0.05), in: .capsule).contentShape(.capsule)
            .animation(.move, value: catalog.current)
        }
        .buttonStyle(.plain).accessibilityLabel("Choose a model").accessibilityValue(title)
    }
}

private struct ModelIcon: View {
    let model: AskModel
    var body: some View {
        switch model.place {
        case .device: Image(systemName: "sparkles").font(.footnote).frame(width: 22, height: 22).accessibilityHidden(true)
        case .mac: Image(systemName: "laptopcomputer").font(.footnote).frame(width: 22, height: 22).accessibilityHidden(true)
        case .api: if let service = model.service { ProviderLogo(service: service, size: 22) }
        }
    }
}

/// All models to choose from, by provider. It unfolds from the button below it.
struct ModelPanel: View {
    /// The keyboard needs half of the screen, so there is room for fewer models then.
    let isTyping: Bool
    let done: () -> Void
    @Environment(\.accent) private var accent
    private var catalog: ModelCatalog { .shared }

    private static let rowHeight: CGFloat = 44, headerHeight: CGFloat = 34, edge: CGFloat = 6

    /// As high as its rows, but never higher than three of them, or five without the keyboard.
    static func height(models: Int, groups: Int, isTyping: Bool) -> CGFloat {
        let all = CGFloat(models) * rowHeight + CGFloat(groups) * headerHeight, most = CGFloat(isTyping ? 3 : 5) * rowHeight + headerHeight
        return min(all, most) + 2 * edge
    }

    var body: some View {
        let groups = catalog.groups, count = groups.map(\.choices.count).reduce(0, +)
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groups) { group in
                            Text(group.title).font(.footnote.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.bottom, 2).frame(height: Self.headerHeight, alignment: .bottomLeading).accessibilityAddTraits(.isHeader)
                            ForEach(group.choices) { row($0) }
                        }
                    }
                    .padding(Self.edge)
                }
                .onAppear { proxy.scrollTo(catalog.current, anchor: .center) }
            }
            .frame(height: Self.height(models: count, groups: groups.count, isTyping: isTyping))
            if catalog.isLoading { note { ProgressView().controlSize(.small); Text("Loading the models") } }
            else if !catalog.unreachable.isEmpty { note { Text("The list from \(catalog.unreachable.formatted(.list(type: .and).locale(AppLanguage.current.locale))) couldn't be loaded.") } }
        }
        .frame(width: 310).clipShape(.rect(cornerRadius: 26)).glass(in: .rect(cornerRadius: 26))
        .animation(.move, value: count).animation(.move, value: isTyping)
        .padding(.horizontal, 16)
        .task { await catalog.load() }
    }

    private func note(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) { content() }.font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.vertical, 11).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ choice: ModelCatalog.Choice) -> some View {
        let isChosen = choice.model == catalog.current
        return Button { catalog.pick(choice.model); done() } label: {
            HStack(spacing: 10) {
                ModelIcon(model: choice.model)
                Text(choice.title).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if isChosen { Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(accent ?? .secondary).accessibilityHidden(true) }
            }
            .padding(.horizontal, 10).frame(height: Self.rowHeight)
            .background(Color.primary.opacity(isChosen ? 0.07 : 0), in: .rect(cornerRadius: 14)).contentShape(.rect)
        }
        .buttonStyle(.plain).id(choice.id).accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
