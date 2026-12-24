import SwiftUI

/// An icon from the asset catalog that grows with the text size.
struct AppIcon: View {
    private let icon: ImageResource
    @ScaledMetric private var size: CGFloat

    init(_ icon: ImageResource, size: CGFloat = 22) {
        self.icon = icon
        _size = ScaledMetric(wrappedValue: size)
    }

    var body: some View { Image(icon).renderingMode(.template).resizable().scaledToFit().frame(width: size, height: size) }
}

extension ImageResource {
    private static func ic(_ name: String) -> ImageResource { ImageResource(name: "ic-\(name)", bundle: .main) }
    static let home = ic("home"), library = ic("library"), chat = ic("chat"), tasks = ic("tasks"), newChat = ic("newchat")
    static let mic = ic("mic"), importAudio = ic("import"), settings = ic("settings"), more = ic("more"), add = ic("add"), close = ic("close")
    static let file = ic("file"), txt = ic("txt"), pdf = ic("pdf"), photo = ic("photo"), waveform = ic("waveform")
    static let folder = ic("folder"), addFolder = ic("addfolder"), move = ic("move"), rename = ic("rename"), trash = ic("trash"), restore = ic("restore")
    static let select = ic("select"), sort = ic("sort"), search = ic("search"), clear = ic("clear"), back = ic("back")
    static let calendar = ic("calendar"), people = ic("people"), checked = ic("checked"), unchecked = ic("unchecked")
}

/// One point of a list, with a dot that is easy to see.
struct BulletRow: View {
    let text: String
    @Environment(\.accent) private var accent

    var body: some View {
        // The dot is beside the middle of the whole point, however many lines it has.
        HStack(spacing: 10) {
            Circle().fill(accent ?? .primary).frame(width: 5, height: 5).accessibilityHidden(true)
            Text(text.filled)
        }
    }
}
