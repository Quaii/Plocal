<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/icon-dark.png">
  <img src="docs/images/icon-light.png" width="128" alt="Plocal app icon: sound bars that turn into the letter P">
</picture>

# Plocal

**Your Plaud recorder, without the cloud.**

A native iPhone and Mac app that copies recordings straight from the recorder,<br>
turns them into text on your own devices, and writes the notes.

<img src="https://img.shields.io/badge/iOS-17%2B-FF4F38?style=flat-square&logo=apple&logoColor=white" alt="iOS 17 or later">
<img src="https://img.shields.io/badge/macOS-14%2B-FF4F38?style=flat-square&logo=apple&logoColor=white" alt="macOS 14 or later">
<img src="https://img.shields.io/badge/Swift-SwiftUI-FF4F38?style=flat-square&logo=swift&logoColor=white" alt="Written in Swift with SwiftUI">
<img src="https://img.shields.io/badge/languages-11-FF4F38?style=flat-square" alt="11 languages">

[Features](#features) · [Transcription](#you-choose-where-the-work-happens) · [Recorders](#recorders) · [Download](#download) · [Get started](#get-started) · [Privacy](#privacy)

<br>

<img src="docs/images/hero.png" width="860" alt="Plocal on three iPhones: a finished note in light mode, the home page half light and half dark, and an answer with its sources in dark mode">

<sub>The notes in these pictures are made up.</sub>

</div>

<br>

Plaud makes lovely recorders, but the official app sends your recordings to a server to be transcribed. Plocal replaces that app. It talks to the recorder over Bluetooth, runs real speech models on your iPhone or Mac, and keeps the audio, the text and the notes with you.

## Features

<table>
<tr>
<td width="50%" valign="top">

### Recorder
Start, pause and stop from your iPhone. New recordings copy over by themselves, and you see battery, storage and recording status at a glance.

</td>
<td width="50%" valign="top">

### Notes
Every recording becomes a title, a summary, key points and tasks. Pick one of 8 templates, such as Meeting, Interview or Lecture, or write your own.

</td>
</tr>
<tr>
<td valign="top">

### Speakers
Tells up to 8 people apart. Name a voice once, and Plocal recognizes it in later recordings.

</td>
<td valign="top">

### Ask
Ask a question about one note or all of them. Answers link to the exact moment in the recording.

</td>
</tr>
<tr>
<td valign="top">

### Home
A calendar, your open tasks and the notes of the day on one page. Folders, search and reminders are close by.

</td>
<td valign="top">

### Made for iOS
Live Activities and Dynamic Island, Liquid Glass on iOS 26, light and dark mode, and any accent color you like.

</td>
</tr>
</table>

Share a note as text, PDF, Markdown or audio.

### Record without the recorder

<table>
<tr>
<td valign="middle">

**Swipe the Ask field to the left**, and two buttons take its place.

**Record** uses the microphone of your iPhone when the Plaud isn't with you.

**Add recording** brings in an audio file you already have.

Both turn into notes like any other: transcript, summary, key points and tasks.

</td>
<td width="54%" align="center">
<img src="docs/images/record.png" width="380" alt="The home page in light and dark mode with the Record and Add recording buttons at the bottom">
</td>
</tr>
</table>

### Read along while you listen

<table>
<tr>
<td width="54%" align="center">
<img src="docs/images/player.png" width="380" alt="The player in light and dark mode: the sentence being spoken is highlighted, and the timeline shows each speaker in a color">
</td>
<td valign="middle">

**The transcript follows the voice.** The sentence being spoken stands out.

**Tap any sentence** to jump to it.

**The timeline shows who is talking.** Each speaker has a color.

**Listen at your own speed**, or skip five seconds back when you missed a word.

</td>
</tr>
</table>

### Dark mode

Black backgrounds, with your accent color only where it helps. Plocal follows the iPhone, or stays light or dark if you prefer.

<p align="center"><img src="docs/images/dark.png" width="860" alt="Four pages in dark mode: home, side panel, note and player"></p>

### An icon that matches

The app icon follows your accent color. Each of the 11 icons also has its own dark, clear and tinted look for the Home Screen.

<p align="center"><img src="docs/images/icons.png" width="760" alt="The Plocal icon in 11 colors"></p>

## You choose where the work happens

Speech and writing are set separately, so you can transcribe on the iPhone and let your Mac or a provider write.

| | Turns speech into text | Writes notes and answers | Leaves your devices |
|---|---|---|---|
| **iPhone** | A downloaded speech model | Apple's on-device model, iOS 26 with Apple Intelligence | Nothing |
| **Your Mac** | Same models, more power | Apple's on-device model, macOS 26 with Apple Intelligence | Nothing. The two talk over your own network, encrypted |
| **Your account**, by signing in | Grok (SuperGrok or X Premium) | ChatGPT (Plus or Pro), Grok, OpenRouter | Audio or text goes to the account you signed in to |
| **Your Claude plan**, through your Mac | – | Claude Code, installed and signed in on the Mac | Text goes to Anthropic |
| **A provider**, with your key | OpenAI, Grok, ElevenLabs, Deepgram, AssemblyAI, Soniox, Gladia, Mistral, Groq | Claude, OpenAI, Google Gemini, Grok, Mistral, Groq, OpenRouter | Audio or text goes to the provider you picked |
| **Your own server** | Anything that works like OpenAI's API | Anything that works like OpenAI's API | Goes to your server only |

**About Claude:** Anthropic allows Claude plans only in its own programs. Plocal therefore doesn't sign in to Claude itself. On the Mac it asks the official Claude Code, unchanged and with your own sign-in. The iPhone gets there by choosing the Mac.

**About Grok:** xAI lets open-source apps use one shared sign-in, so its page may speak of Grok Build. xAI decides which plans may use it.

### How the models run on your iPhone

Two kinds of model do the work, and they run in different ways.

**Speech to text runs inside Plocal.** You download an open speech model once, in the app. The engine is Core ML, Apple's own runtime, driven by the open source Swift packages [FluidAudio](https://github.com/FluidInference/FluidAudio) and, for Whisper, [WhisperKit](https://github.com/argmaxinc/argmax-oss-swift). The work happens mainly on the iPhone's Neural Engine. After the download it works offline, on iOS 17 or later.

| Model | Good for | Download |
|---|---|---|
| Parakeet Ultra | 25 European languages | 630 MB |
| Whisper Turbo | 100 languages, iPhone 13 or later | 630 MB |
| Whisper Large | 100 languages, more accurate, iPhone 13 or later | 951 MB |
| Whisper Small | 100 languages on an iPhone 12 | 220 MB |
| Cohere Transcribe Nano | 14 languages | 510 MB |
| Parakeet Redux | The small one | 220 MB |
| Nemotron 3 Diarization | Telling speakers apart | 102 MB |
| pyannote Community 1 | Recognizing known voices | 22 MB |

**Notes and answers are written by the language model built into iOS.** Plocal reaches it through Apple's Foundation Models framework, so there is no llama.cpp or MLX inside. It belongs to Apple Intelligence, so Plocal ships no language model of its own and there is nothing extra to download. It needs iOS 26 and an iPhone with Apple Intelligence, such as an iPhone 15 Pro or later. The model reads only about 4,000 tokens at once, so Plocal gives it a long recording in parts and then combines the results.

**On an older iPhone** you still get the full transcript. For summaries and Ask, choose your Mac, a provider or your own server.

## Recorders

| Recorder | Status |
|---|---|
| **Plaud Note Pro** | Works. Connecting, recording, pausing, stopping and copying were tried on a real one |
| Plaud Note, NotePin, NotePin&nbsp;S | Recognized by the app, but not tried yet |

Some parts still need a try on real hardware: copying over the recorder's Wi-Fi, deleting recordings on the recorder, marks set with its button, the handoff between iPhone and Mac, and the Whisper models.

> [!NOTE]
> You sign in to Plaud once, because only Plaud can hand out the keys for your recorder. After that, close the Plaud app: the recorder talks to one app at a time.

Plocal does not update the recorder's firmware. Use the official app for that.

## Download

Both files are on the [releases page](../../releases/latest).

- **iPhone:** `Plocal-1.0-unsigned.ipa` isn't signed. Sign and install it with a tool such as AltStore or Sideloadly and your own Apple Account.
- **Mac:** `Plocal-1.0-mac.zip` is for Macs with Apple silicon. Apple hasn't checked the app, so macOS stops it the first time. Allow it under System Settings, Privacy & Security.

## Get started

To build it yourself, you need a Mac with Xcode (built with 27.3) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
```

```bash
xcodegen generate && open LocalPlaud.xcodeproj
```

**No recorder at hand?** Run the `LocalPlaud` scheme in the iOS Simulator. It comes with a demo recorder and sample recordings.

**On your iPhone:** choose your team under Signing & Capabilities for `LocalPlaud` and `LocalPlaudWidgets`, change both bundle identifiers to your own, and run.

**On your Mac:** run the `LocalPlaudMac` scheme. To let it work for your iPhone, open Settings on the Mac and scan the code with the iPhone.

## Privacy

- **No Plocal server, no analytics, no account of its own.**
- Recordings, transcripts and notes stay on your devices, unless you choose a provider.
- Provider keys, sign-ins and the recorder's keys are kept in the Keychain.
- Plocal goes online for the Plaud sign-in and recorder keys, for downloading speech models, and for a provider or account if you set one up.

## How it is built

About 16,800 lines of Swift with SwiftUI and SwiftData, plus two packages that run the speech models: [FluidAudio](https://github.com/FluidInference/FluidAudio) and [WhisperKit](https://github.com/argmaxinc/argmax-oss-swift). The project still carries its first name, LocalPlaud.

| Folder | What is in it |
|---|---|
| `Sources/Recorder` | Bluetooth and Wi-Fi link to the recorder |
| `Sources/Intelligence` | Transcription, speakers, notes, templates and Ask |
| `Sources/Handoff` | Encrypted link between iPhone and Mac |
| `Sources/Library` | Notes, audio, Keychain |
| `Sources/Screens`, `Sources/Design` | The iPhone interface |
| `Mac`, `Widgets` | Mac app, Live Activities |
| `AppIcons`, `tools` | App icons and the scripts that draw them and keep them small |
| `Tests` | 109 tests |

<details>
<summary><b>Run the tests</b></summary>
<br>

Put the name of one of your simulators in place of `iPhone 17`.

```bash
xcodebuild test -project LocalPlaud.xcodeproj -scheme LocalPlaud -destination 'platform=iOS Simulator,name=iPhone 17'
```

</details>

**Languages:** English, German, French, Spanish, Portuguese (Brazil), Polish, Russian, Arabic, Chinese (Simplified), Japanese and Korean.

## Image credits

> [!IMPORTANT]
> **The pictures and videos of Plaud devices are not ours.** They belong to Plaud and their other rightful owners, who keep all rights, including copyright. They only show which recorder the app is talking to, and nobody is given permission to reuse them. Details are in [NOTICE.md](NOTICE.md).

If you own something shown here and want it removed, please [open an issue](https://github.com/Quaii/Plocal/issues).

## Thanks

- [plaude-archiver](https://github.com/roopen219/plaude-archiver) by roopen219 ([MIT](docs/licenses/LICENSE-plaude-archiver.txt)), which showed how the recorder talks
- [FluidAudio](https://github.com/FluidInference/FluidAudio) by FluidInference (Apache 2.0)
- [WhisperKit](https://github.com/argmaxinc/argmax-oss-swift) by Argmax (MIT)
- [Whisper](https://huggingface.co/openai/whisper-large-v3) by OpenAI (Apache 2.0)
- [Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra) and [Redux](https://huggingface.co/moondream/parakeet-redux) by Moondream (CC BY 4.0)
- [Cohere Transcribe 2.0 Nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano) by Cohere Labs (Apache 2.0)
- [Nemotron 3 Diarization](https://huggingface.co/nvidia/Nemotron-3-Diarization) by NVIDIA (OpenMDW 1.1)
- [Speaker Diarization Community 1](https://huggingface.co/pyannote/speaker-diarization-community-1) by pyannote (CC BY 4.0)
- [Lobe Icons](https://github.com/lobehub/lobe-icons) (MIT) and [Simple Icons](https://simpleicons.org) (CC0)

---

<div align="center">
<sub>Plocal is an independent project. It is not made, endorsed or supported by Plaud.<br>The pictures of Plaud devices, all names and all logos belong to their rightful owners. <a href="NOTICE.md">Image credits</a></sub>
</div>
