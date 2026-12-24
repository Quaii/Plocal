import SwiftUI
import UniformTypeIdentifiers

extension View {
    /// Lets the user pick files and hands over copies of them, which are deleted afterwards.
    ///
    /// SwiftUI's own `fileImporter` asks iOS for access to the original files. iOS can refuse that to an app that was signed again with another account,
    /// which is probably why Open did nothing on a real iPhone (never proven). Copies need no such access.
    func picksFiles(_ isPresented: Binding<Bool>, types: [UTType], several: Bool = false, picked: @escaping ([URL]) async -> Void) -> some View {
        onChange(of: isPresented.wrappedValue) {
            guard isPresented.wrappedValue else { return }
            isPresented.wrappedValue = false
            FilePicker.open(types, several: several, picked: picked)
        }
    }
}

@MainActor
private final class FilePicker: NSObject, UIDocumentPickerDelegate {
    /// Kept while the picker is open, because the picker itself doesn't.
    private static var current: FilePicker?
    private let picked: ([URL]) async -> Void
    private init(_ picked: @escaping ([URL]) async -> Void) { self.picked = picked }

    static func open(_ types: [UTType], several: Bool, picked: @escaping ([URL]) async -> Void) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard var top = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow?.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true), delegate = FilePicker(picked)
        picker.allowsMultipleSelection = several
        picker.delegate = delegate
        current = delegate
        top.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Self.current = nil
        Task {
            await picked(urls)
            for url in urls { try? FileManager.default.removeItem(at: url) }
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { Self.current = nil }
}
