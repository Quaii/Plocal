import SwiftUI

extension View {
    @ViewBuilder func glass(in shape: some InsettableShape, interactive: Bool = false) -> some View {
        if #available(iOS 26, *), !OlderSystem.isImitated { glassEffect(interactive ? .regular.interactive() : .regular, in: shape) }
        else { background(.regularMaterial, in: shape).overlay { shape.strokeBorder(Color.primary.opacity(0.08)) } }
    }

    /// Lets one glass shape turn into another.
    @ViewBuilder func glassID(_ id: String, in space: Namespace.ID) -> some View {
        if #available(iOS 26, *), !OlderSystem.isImitated { glassEffectID(id, in: space) } else { transition(.opacity) }
    }

    @ViewBuilder func glassButton(prominent: Bool = false) -> some View {
        if #available(iOS 26, *), !OlderSystem.isImitated {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else if prominent { buttonStyle(.borderedProminent).buttonBorderShape(.capsule) } else { buttonStyle(.bordered).tint(.primary).buttonBorderShape(.capsule) }
    }

    /// A bar the page scrolls under.
    @ViewBuilder func bottomBar(over color: Color = Color(.systemBackground), @ViewBuilder _ bar: () -> some View) -> some View {
        if #available(iOS 26, *), !OlderSystem.isImitated { safeAreaBar(edge: .bottom, content: bar).scrollEdgeEffectStyle(.soft, for: .bottom) }
        else { safeAreaInset(edge: .bottom) { bar().padding(.top, 8).background { LinearGradient(colors: [color.opacity(0), color], startPoint: .top, endPoint: .center).ignoresSafeArea() } } }
    }

    @ViewBuilder func withoutTopEdgeEffect() -> some View {
        if #available(iOS 26, *) { scrollEdgeEffectHidden(true, for: .top) } else { self }
    }
}

/// Glass shapes in one group blend into each other.
struct GlassGroup<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        if #available(iOS 26, *), !OlderSystem.isImitated { GlassEffectContainer(spacing: spacing) { content } } else { content }
    }
}
