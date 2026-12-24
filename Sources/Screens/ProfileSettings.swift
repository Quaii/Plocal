import PhotosUI
import SwiftUI

/// The user's photo, or their initials.
struct ProfilePicture: View {
    let name: String
    var size: CGFloat = 60

    private var initials: String { name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().localizedUppercase }

    var body: some View {
        Group {
            if let photo = ProfilePhoto.shared.image { Image(decorative: photo, scale: 1).resizable().scaledToFill() }
            else {
                ZStack {
                    LinearGradient(colors: [Color(white: 0.68), Color(white: 0.5)], startPoint: .top, endPoint: .bottom)
                    if initials.isEmpty { Image(systemName: "person.fill").font(.system(size: size * 0.45)) } else { Text(initials).font(.system(size: size * 0.4, weight: .semibold, design: .rounded)) }
                }
                .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size).clipShape(.circle).accessibilityHidden(true)
    }
}

#if os(iOS)
/// The user at the top of Settings, beside the recorder.
struct ProfileCard: View {
    @AppStorage("name") private var name = ""
    @AppStorage("role") private var role = ""
    @AppStorage("industry") private var industry = ""

    var body: some View {
        HStack(spacing: 12) {
            ProfilePicture(name: name, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(name.isEmpty ? tr("Your profile") : name).font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                let about = [role, industry].filter { !$0.isEmpty }.listed
                // Only what is really missing.
                Text(!about.isEmpty ? about : name.isEmpty ? tr("Add your name") : tr("Add your job")).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
            }
        }
        .padding(16).frame(maxWidth: .infinity, minHeight: 92, maxHeight: .infinity, alignment: .leading).cardSurface().contentShape(.rect(cornerRadius: 26))
    }
}
#endif

/// Who the user is. Also shown in the Mac app.
struct PersonalSettings: View {
    @AppStorage("name") private var name = ""
    @AppStorage("role") private var role = ""
    @AppStorage("industry") private var industry = ""
    @AppStorage("style") private var style = "Short"

    var body: some View {
        SettingsForm(Text("Profile")) {
            ProfilePhotoButton().frame(maxWidth: .infinity)
            SettingsSection {
                TextField("Name", text: $name).startsLikeText()
                TextField("Job", text: $role).startsLikeText()
                TextField("Industry", text: $industry).startsLikeText()
            } footer: { Text("Ask uses this to write better answers. With a provider, it is sent along with your question.") }
            #if os(iOS)
            SettingsSection { PageLink(value: SettingsPage.voices) { Text("Your voice") } } footer: { Text("When the app knows your voice, transcripts show your name by themselves.") }
            #endif
            SettingsSection { AnswerLength(style: $style) }
        }
    }
}

/// The user's photo, to choose, crop and remove.
struct ProfilePhotoButton: View {
    @AppStorage("name") private var name = ""
    @State private var picked: PhotosPickerItem?
    @State private var choosing = false
    @State private var cropping: PhotoToCrop?
    @State private var failed = false

    private struct PhotoToCrop: Identifiable { let id = UUID(), photo: CGImage }

    @ViewBuilder private var photo: some View {
        let label = ProfilePicture(name: name, size: 112).overlay(alignment: .bottomTrailing) {
            Image(systemName: "camera.fill").font(.footnote).foregroundStyle(.white).frame(width: 32, height: 32).background(Color(white: 0.25), in: .circle).overlay { Circle().stroke(.white, lineWidth: 2) }
        }
        .contentShape(.circle)
        if ProfilePhoto.shared.image == nil { Button { choosing = true } label: { label }.accessibilityLabel("Choose photo") }
        else {
            Menu {
                Button("Choose another photo", systemImage: "photo.on.rectangle") { choosing = true }
                if let whole = ProfilePhoto.shared.whole { Button("Crop", systemImage: "crop") { cropping = PhotoToCrop(photo: whole) } }
                Button("Remove photo", systemImage: "trash", role: .destructive) { ProfilePhoto.shared.remove() }
            } label: { label }
            .accessibilityLabel("Change photo")
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            photo.buttonStyle(.plain)
            if failed { Text("That photo couldn't be read.").font(.footnote).foregroundStyle(.red) }
        }
        .photosPicker(isPresented: $choosing, selection: $picked, matching: .images)
        .sheet(item: $cropping) { item in PhotoCropper(photo: item.photo) }
        .onChange(of: picked) {
            guard let picked else { return }
            Task {
                let found = (try? await picked.loadTransferable(type: Data.self)).flatMap { $0 }.flatMap(ProfilePhoto.read)
                failed = found == nil
                cropping = found.map { PhotoToCrop(photo: $0) }
                self.picked = nil
            }
        }
    }
}

/// Moves and enlarges a photo behind a round frame.
private struct PhotoCropper: View {
    let photo: CGImage
    @State private var crop: PhotoCrop
    /// Where the photo lay before the fingers came down.
    @State private var start: PhotoCrop?
    @Environment(\.dismiss) private var dismiss

    init(photo: CGImage) {
        self.photo = photo
        _crop = State(initialValue: PhotoCrop(photo: CGSize(width: photo.width, height: photo.height), frame: 300))
    }

    private var gesture: some Gesture {
        DragGesture(minimumDistance: 0).simultaneously(with: MagnifyGesture())
            .onChanged { both in
                let from = start ?? crop, grown = both.second?.magnification ?? 1, moved = both.first?.translation ?? .zero
                start = from
                var new = from
                new.zoom = min(max(from.zoom * grown, 0.8), 7)
                let part = new.zoom / from.zoom
                new.offset = CGSize(width: from.offset.width * part + moved.width, height: from.offset.height * part + moved.height)
                crop = new
            }
            .onEnded { _ in start = nil; withAnimation(.move) { crop = crop.settled } }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Done") { ProfilePhoto.shared.set(crop.settled.square, of: photo); dismiss() }.fontWeight(.semibold)
            }
            .padding(20)
            Spacer(minLength: 0)
            Color.clear.frame(maxWidth: .infinity).frame(height: 400)
                .overlay { Image(decorative: photo, scale: 1).resizable().frame(width: crop.photo.width * crop.scale, height: crop.photo.height * crop.scale).offset(crop.offset) }
                .overlay { Rectangle().fill(.black.opacity(0.6)).overlay { Circle().frame(width: crop.frame, height: crop.frame).blendMode(.destinationOut) }.compositingGroup() }
                .overlay { Circle().stroke(.white, lineWidth: 1.5).frame(width: crop.frame, height: crop.frame) }
                .clipped().contentShape(.rect).gesture(gesture)
                .accessibilityElement().accessibilityLabel("Photo")
                .accessibilityAdjustableAction { step in crop.zoom += step == .increment ? 0.25 : -0.25; crop = crop.settled }
            Text("Drag and pinch to adjust.").font(.footnote).foregroundStyle(.white.opacity(0.7)).padding(.top, 16)
            Spacer(minLength: 0)
        }
        .buttonStyle(.plain).foregroundStyle(.white).background(Color.black.ignoresSafeArea())
        .interactiveDismissDisabled()
        #if os(macOS)
        .frame(width: 440, height: 560)
        #endif
    }
}

struct AnswerLength: View {
    @Binding var style: String
    var body: some View { RowPicker("Answer length", selection: $style) { Text("Short").tag("Short"); Text("Detailed").tag("Detailed") } }
}
