import SwiftUI

/// A screen header on the same line as its controls, which the large nav title did not line up.
struct ScreenHeader<Leading: View, Trailing: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            leading.font(.title3)
            Text(title).font(.largeTitle.bold()).lineLimit(1)
            Spacer()
            trailing.font(.title3)
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }
}

extension View {
    /// Keeps a header above scrolling content. Rows fade out below it instead of being cut off or showing through the title.
    func pinnedHeader<Header: View>(over color: Color = Color(.systemGroupedBackground), @ViewBuilder _ header: () -> Header) -> some View {
        let content = header()
        return withoutTopEdgeEffect()
            .safeAreaInset(edge: .top, spacing: 0) {
                content.padding(.bottom, 8).frame(maxWidth: .infinity)
                    .background {
                        VStack(spacing: 0) {
                            color
                            LinearGradient(colors: [color, color.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 16)
                        }
                        .padding(.bottom, -16).ignoresSafeArea(edges: .top).allowsHitTesting(false)
                    }
            }
    }
}

extension View {
    /// The same fade for pages that use the navigation bar as their header.
    func fadesUnderNavigationBar() -> some View {
        pinnedHeader(over: Color(.systemBackground)) { Color.clear.frame(height: 0) }
    }
}

/// The recorder's charge as a small upright bar that fills from the bottom.
struct BatteryBar: View {
    let level: Int
    var height: CGFloat = 20
    @Environment(\.accent) private var accent

    var body: some View {
        let part = CGFloat(min(max(level, 0), 100)) / 100
        Rectangle().fill(Color.primary.opacity(0.2)).frame(width: 3, height: height)
            .overlay(alignment: .bottom) { Rectangle().fill(level > 20 ? accent ?? .plain : .red).frame(height: height * part) }
            .clipShape(.rect(cornerRadius: 1))
            .accessibilityHidden(true)
    }
}

/// The charge in words, in the same color as its bar.
struct BatteryLevel: View {
    let level: Int
    @Environment(\.accent) private var accent
    var body: some View { Text("\(level)%").monospacedDigit().foregroundStyle(level > 20 ? accent ?? .plain : .red).contentTransition(.numericText()) }
}

struct Chip: View {
    let text: String
    var icon: ImageResource?

    var body: some View {
        HStack(spacing: 5) {
            if let icon { AppIcon(icon, size: 16) }
            Text(text)
        }
        .font(.footnote.weight(.medium))
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(Color(.secondarySystemBackground), in: .capsule)
    }
}

/// Round glass control used in every header.
struct GlassIcon: View {
    var icon: ImageResource?
    /// An Apple system icon, for the few places that use one.
    var system = ""
    var body: some View {
        Group { if let icon { AppIcon(icon, size: 24) } else { Image(systemName: system).font(.title3) } }.frame(width: 44, height: 44).contentShape(.circle)
            .glass(in: .circle, interactive: true)
    }
}
