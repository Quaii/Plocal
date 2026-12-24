import SwiftUI

/// Everything in the app that others have made.
struct CreditsView: View {
    var body: some View {
        SettingsForm(Text("Credits")) {
            SettingsSection {
                credit("Parakeet Ultra", "Moondream", "CC BY 4.0", logo: "logo-moondream", "https://huggingface.co/moondream/parakeet-ultra")
                credit("Parakeet Redux", "Moondream", "CC BY 4.0", logo: "logo-moondream", "https://huggingface.co/moondream/parakeet-redux")
                credit("Cohere Transcribe 2.0 Nano", "Cohere Labs", "Apache 2.0", logo: "logo-cohere", "https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano")
                credit("Whisper", "OpenAI", "Apache 2.0", logo: "logo-openai", "https://huggingface.co/openai/whisper-large-v3")
                credit("Nemotron 3 Diarization", "NVIDIA", "OpenMDW 1.1", logo: "logo-nvidia", "https://huggingface.co/nvidia/Nemotron-3-Diarization")
                credit("Speaker Diarization Community 1", "pyannote", "CC BY 4.0", logo: "logo-pyannote", "https://huggingface.co/pyannote/speaker-diarization-community-1")
            } header: { Text("Speech models") } footer: { Text("Converted for Apple devices by FluidInference and Argmax.") }
            SettingsSection("Software") {
                credit("FluidAudio", "FluidInference", "Apache 2.0", "https://github.com/FluidInference/FluidAudio")
                credit("WhisperKit", "Argmax", "MIT", "https://github.com/argmaxinc/argmax-oss-swift")
                credit("plaude-archiver", "roopen219", "MIT", "https://github.com/roopen219/plaude-archiver")
            }
            SettingsSection {
                credit("SF Symbols", "Apple", nil, "https://developer.apple.com/sf-symbols/")
                credit("Lobe Icons", "LobeHub", "MIT", "https://github.com/lobehub/lobe-icons")
                credit("Simple Icons", "Simple Icons", "CC0 1.0", "https://simpleicons.org")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pictures, videos and other icons")
                    Text("Belong to Plaud and other rightful owners, all rights reserved").font(.footnote).foregroundStyle(.secondary)
                }
            } header: { Text("Icons and pictures") } footer: { Text("The logos of Soniox, Gladia, Groq, Moondream and pyannote come from their websites.") }
            SettingsSection { PageLink { LicenseTexts() } label: { Text("License texts") } } footer: {
                Text("Names and logos belong to their owners. This app is not made or endorsed by Plaud or any other company named here.")
            }
        }
    }

    private func credit(_ name: String, _ maker: String, _ license: String?, logo: String? = nil, _ page: String) -> some View {
        Link(destination: URL(string: page)!) {
            HStack(spacing: 12) {
                if let logo { LogoTile(image: logo) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: name).foregroundStyle(.primary)
                    Text(verbatim: [maker, license].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.forward").font(.footnote).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .choiceRow()
    }
}

/// The MIT license asks for its text to come with the app.
private struct LicenseTexts: View {
    private static let terms = """
    Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
    """

    var body: some View {
        SettingsForm(Text("License texts")) {
            SettingsSection { Text(verbatim: "plaude-archiver: Copyright (c) 2026 roopen219\nWhisperKit: Copyright (c) 2024 argmax, inc.\nLobe Icons: Copyright (c) 2023 LobeHub"); Text(verbatim: Self.terms).font(.footnote) } header: { Text(verbatim: "MIT License") }
            SettingsSection {
                Link(destination: URL(string: "https://www.apache.org/licenses/LICENSE-2.0")!) { Text(verbatim: "Apache License 2.0") }
                Link(destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!) { Text(verbatim: "Creative Commons BY 4.0") }
                Link(destination: URL(string: "https://openmdw.ai/license/1-1/")!) { Text(verbatim: "OpenMDW 1.1") }
            }
        }
        .textSelection(.enabled).environment(\.layoutDirection, .leftToRight)
    }
}
