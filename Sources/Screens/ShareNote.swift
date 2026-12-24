import AVFoundation
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// The ways a note can leave the app: as text, as a file for other apps, or as sound.
struct ShareNote: View {
    let recording: Recording
    @AppStorage("sharesTranscript") private var withTranscript = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let note = SharedNote(recording, withTranscript: withTranscript)
        NavigationStack {
            SettingsForm {
                if recording.hasWords {
                    SettingsSection {
                        row("Text", "To paste into a message", "text.alignleft") { ShareLink(item: note.text, preview: note.preview, label: $0) }
                        row("PDF", "To send or print", "doc.richtext") { ShareLink(item: NotePDF(note: note), preview: note.preview, label: $0) }
                        row("Markdown", "For Obsidian and other note apps", "number") { ShareLink(item: NoteMarkdown(note: note), preview: note.preview, label: $0) }
                        if !recording.segments.isEmpty, recording.summary != nil { Toggle("With transcript", isOn: $withTranscript).switchTint() }
                    } header: { Text("Note") }
                }
                SettingsSection {
                    if !recording.segments.isEmpty { row("Transcript", "Who said what, with times", "quote.bubble") { ShareLink(item: NoteTranscript(note: note), preview: note.preview, label: $0) } }
                    if AudioFiles.isThere(recording.fileURL) { row("Audio", "Plays in every app", "waveform") { ShareLink(item: NoteSound(note: note), preview: note.preview, label: $0) } }
                    else { Text(SoundMissing().localizedDescription).foregroundStyle(.secondary) }
                } header: { Text("Recording") }
            }
            .navigationTitle("Share").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        // Files made for sharing earlier aren't needed anymore.
        .task { try? FileManager.default.removeItem(at: SharedNote.folder) }
    }

    private func row<Link: View>(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, _ symbol: String, @ViewBuilder link: (@escaping () -> ShareRow) -> Link) -> some View {
        link { ShareRow(title: title, detail: detail, symbol: symbol) }.buttonStyle(RowButtonStyle(kind: .choice))
    }
}

private struct ShareRow: View {
    let title: LocalizedStringKey, detail: LocalizedStringKey, symbol: String

    var body: some View {
        HStack(spacing: 12) {
            SymbolTile(name: symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1)
                Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
            Image(systemName: "square.and.arrow.up").font(.subheadline).foregroundStyle(.tint).accessibilityHidden(true)
        }
    }
}

/// Everything of a note that is shared, copied out of the library so files can be made away from the screen.
struct SharedNote: Sendable {
    struct Part: Sendable { let title: String, lines: [String], isList: Bool }
    let title: String, about: String, parts: [Part], markdown: String, transcript: String, sound: URL

    @MainActor init(_ note: Recording, withTranscript: Bool = true) {
        title = note.title
        about = "\(note.date.formatted(.inApp.day().month(.wide).year().hour().minute())) · \(note.duration.clock)"
        sound = note.fileURL
        markdown = note.markdown(withTranscript: withTranscript)
        let spoken = note.segments.isEmpty ? [] : note.starredSegments.map { "\($0.speaker) (\($0.start.clock)): \($0.text)" }
        transcript = ([title, about, ""] + spoken).joined(separator: "\n")
        var parts: [Part] = []
        if let summary = note.summary { parts.append(Part(title: tr("Summary"), lines: [summary], isList: false)) }
        for section in note.sections { parts.append(Part(title: section.title, lines: section.items, isList: true)) }
        if note.sections.isEmpty, !note.points.isEmpty { parts.append(Part(title: tr("Key points"), lines: note.points, isList: true)) }
        if !note.tasks.isEmpty { parts.append(Part(title: tr("Tasks"), lines: note.tasks.sorted { $0.order < $1.order }.map { ($0.done ? "✓ " : "") + $0.title }, isList: true)) }
        if withTranscript || note.summary == nil, !spoken.isEmpty { parts.append(Part(title: tr("Transcript"), lines: spoken, isList: false)) }
        self.parts = parts
    }

    var preview: SharePreview<Never, Never> { SharePreview(title) }

    /// Without any marks for formatting, for messages.
    var text: String {
        ([title, about] + parts.map { part in "\n\(part.title)\n" + part.lines.map { part.isList ? "• \($0)" : $0 }.joined(separator: "\n") }).joined(separator: "\n")
    }

    static let folder = URL.temporaryDirectory.appending(path: "Shared", directoryHint: .isDirectory)

    /// A new file with the name of the note.
    func file(_ type: String) throws -> URL {
        let plain = title.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|").union(.newlines).union(.controlCharacters)).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespaces))
        let place = Self.folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        return place.appending(path: "\(plain.isEmpty ? "Note" : String(plain.prefix(60))).\(type)")
    }

    func write(_ words: String, as type: String) throws -> URL {
        let file = try file(type)
        try Data(words.utf8).write(to: file)
        return file
    }

    func pdf() throws -> URL {
        let file = try file("pdf"), isLetter = Locale.current.measurementSystem == .us
        let page = CGRect(origin: .zero, size: isLetter ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842)), room = page.insetBy(dx: 56, dy: 60)
        let words = NSMutableAttributedString()
        func add(_ text: String, _ font: UIFont, _ color: UIColor = .black, before: CGFloat = 0, after: CGFloat = 5, indent: CGFloat = 0) {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacingBefore = before; style.paragraphSpacing = after; style.lineSpacing = 2.5; style.headIndent = indent
            style.tabStops = [NSTextTab(textAlignment: .natural, location: indent)]
            words.append(NSAttributedString(string: text + "\n", attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style]))
        }
        add(title, .systemFont(ofSize: 24, weight: .bold))
        add(about, .systemFont(ofSize: 10.5), .darkGray, after: 10)
        for part in parts {
            add(part.title, .systemFont(ofSize: 15, weight: .semibold), before: 12)
            for line in part.lines { add(part.isList ? "•\t\(line)" : line, .systemFont(ofSize: 11), indent: part.isList ? 14 : 0) }
        }
        let setter = CTFramesetterCreateWithAttributedString(words)
        try UIGraphicsPDFRenderer(bounds: page).writePDF(to: file) { paper in
            var start = 0, number = 1
            while start < words.length {
                paper.beginPage()
                let frame = CTFramesetterCreateFrame(setter, CFRange(location: start, length: 0), CGPath(rect: room, transform: nil), nil), seen = CTFrameGetVisibleStringRange(frame).length
                // Core Text counts from the bottom of the page.
                paper.cgContext.saveGState()
                paper.cgContext.textMatrix = .identity
                paper.cgContext.translateBy(x: 0, y: page.height); paper.cgContext.scaleBy(x: 1, y: -1)
                CTFrameDraw(frame, paper.cgContext)
                paper.cgContext.restoreGState()
                let mark = NSAttributedString(string: "\(number)", attributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.gray])
                mark.draw(at: CGPoint(x: page.midX - mark.size().width / 2, y: page.maxY - 38))
                guard seen > 0 else { break }
                start += seen; number += 1
            }
        }
        return file
    }

    /// The recorder's own format plays in few apps, so its recordings are turned into AAC.
    func audio() throws -> URL {
        try AudioFiles.check(sound)
        guard sound.pathExtension.lowercased() == "ogg" else {
            let copy = try file(sound.pathExtension)
            try FileManager.default.copyItem(at: sound, to: copy)
            return copy
        }
        let made = try file("m4a")
        try AudioFiles.encode(try AVAudioFile(forReading: sound), to: made)
        return made
    }
}

private struct NotePDF: Transferable {
    let note: SharedNote
    static var transferRepresentation: some TransferRepresentation { FileRepresentation(exportedContentType: .pdf) { SentTransferredFile(try $0.note.pdf()) } }
}
private struct NoteMarkdown: Transferable {
    let note: SharedNote
    static var transferRepresentation: some TransferRepresentation { FileRepresentation(exportedContentType: UTType("net.daringfireball.markdown") ?? .plainText) { SentTransferredFile(try $0.note.write($0.note.markdown, as: "md")) } }
}
private struct NoteTranscript: Transferable {
    let note: SharedNote
    static var transferRepresentation: some TransferRepresentation { FileRepresentation(exportedContentType: .plainText) { SentTransferredFile(try $0.note.write($0.note.transcript, as: "txt")) } }
}
private struct NoteSound: Transferable {
    let note: SharedNote
    static var transferRepresentation: some TransferRepresentation { FileRepresentation(exportedContentType: .audio) { SentTransferredFile(try $0.note.audio()) } }
}
