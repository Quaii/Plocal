import NaturalLanguage
import SwiftUI

/// The language of the app itself. It is independent of the language people speak in a recording.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system = "", english = "en", german = "de", french = "fr", spanish = "es", portuguese = "pt-BR", polish = "pl", russian = "ru", arabic = "ar", chinese = "zh-Hans", japanese = "ja", korean = "ko"

    static let key = "appLanguage"
    var id: String { rawValue }
    /// Languages are named in their own language, so everybody finds theirs.
    var name: String {
        switch self {
        case .system: tr("Same as this device")
        case .english: "English"
        case .german: "Deutsch"
        case .french: "Français"
        case .spanish: "Español"
        case .portuguese: "Português (Brasil)"
        case .polish: "Polski"
        case .russian: "Русский"
        case .arabic: "العربية"
        case .chinese: "简体中文"
        case .japanese: "日本語"
        case .korean: "한국어"
        }
    }

    static var current: AppLanguage { AppLanguage(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }

    /// Screens change at once. What iOS itself shows for the app, such as permission questions, follows at the next start.
    @MainActor static func choose(_ language: AppLanguage) {
        UserDefaults.standard.set(language.rawValue, forKey: key)
        if language == .system { UserDefaults.standard.removeObject(forKey: "AppleLanguages") } else { UserDefaults.standard.set([language.rawValue], forKey: "AppleLanguages") }
        #if os(iOS)
        // Navigation bars and lists belong to the system, which would keep the old reading direction until the next start.
        UIView.appearance().semanticContentAttribute = language.layoutDirection == .rightToLeft ? .forceRightToLeft : .forceLeftToRight
        #endif
    }

    /// Dates and numbers keep the format of the user's region.
    var locale: Locale {
        guard self != .system else { return .autoupdatingCurrent }
        var parts = Locale.Components(locale: .current)
        parts.languageComponents = Locale.Language.Components(identifier: rawValue)
        if parts.languageComponents.region == nil { parts.languageComponents.region = Locale.current.region }
        return Locale(components: parts)
    }

    /// Arabic is read from right to left, so its screens are mirrored.
    var layoutDirection: LayoutDirection { .reading(rawValue) }

    var bundle: Bundle {
        guard self != .system, let path = Bundle.main.path(forResource: rawValue, ofType: "lproj"), let found = Bundle(path: path) else { return .main }
        return found
    }
}

extension [String] {
    /// One after the other, with the comma of the app's language.
    var listed: String {
        let code = AppLanguage.current.locale.language.languageCode?.identifier
        return joined(separator: code == "ar" ? "، " : code == "ja" || code == "zh" ? "、" : ", ")
    }
}

/// A text of the app in the language chosen for it, for everything that isn't written directly into a view.
func tr(_ text: String.LocalizationValue) -> String {
    let language = AppLanguage.current
    return String(localized: text, bundle: language.bundle, locale: language.locale)
}

/// The languages people speak in their recordings, most used first. None means they are recognised by themselves.
enum SpokenLanguages {
    static let key = "spokenLanguages"
    static let all = ["de", "en", "fr", "es", "it", "pt", "nl", "pl", "cs", "sk", "da", "sv", "fi", "hu", "ro", "bg", "hr", "sl", "el", "et", "lv", "lt", "mt", "uk", "ru", "tr", "ar", "hi", "ja", "ko", "zh", "vi",
                      "yue", "id", "ms", "th", "tl", "he", "fa", "ur", "bn", "ta", "te", "mr", "gu", "pa", "kn", "ml", "si", "ne", "as", "sa", "sd", "ps", "tg", "uz", "kk", "tk", "tt", "ba", "mn", "az", "ka", "hy",
                      "no", "nn", "is", "fo", "ca", "gl", "eu", "oc", "br", "cy", "lb", "af", "sq", "mk", "sr", "bs", "be", "yi", "la", "sw", "am", "ha", "yo", "so", "sn", "ln", "mg",
                      "mi", "haw", "jv", "su", "km", "lo", "my", "bo", "ht"]
    /// Whisper has an old code for Javanese.
    static func whisper(_ code: String) -> String { code == "jv" ? "jw" : code }

    static var chosen: [String] {
        get { (UserDefaults.standard.string(forKey: key) ?? "").split(separator: ",").map(String.init) }
        set { UserDefaults.standard.set(newValue.joined(separator: ","), forKey: key) }
    }

    static func name(_ code: String) -> String { AppLanguage.current.locale.localizedString(forLanguageCode: code)?.localizedCapitalized ?? code }
    static func summary(_ codes: [String]) -> String { codes.isEmpty ? tr("Automatic") : codes.map(name).listed }
}

/// The language of summaries, tasks and answers. The stored words are part of what the language model is told.
enum NoteLanguage {
    static let key = "language", same = "Same as recording"
    static let all = [same, "English", "German", "French", "Spanish", "Italian", "Portuguese", "Dutch", "Polish", "Russian", "Arabic", "Simplified Chinese", "Japanese", "Korean"]
    private static let codes = ["English": "en", "German": "de", "French": "fr", "Spanish": "es", "Italian": "it", "Portuguese": "pt", "Dutch": "nl", "Polish": "pl",
                                "Russian": "ru", "Arabic": "ar", "Simplified Chinese": "zh", "Japanese": "ja", "Korean": "ko"]
    /// The language to write in, by its English name and code. Without a choice, it is the one most of the transcript is in.
    static func target(_ stored: String, for segments: [Segment]) -> (name: String, code: String)? {
        if let code = codes[stored] { return (stored, code) }
        var text = ""
        for segment in segments where text.count < 6_000 { text += segment.text + "\n" }
        return detect(text).flatMap { code in Locale(identifier: "en").localizedString(forLanguageCode: code).map { ($0, code) } }
    }

    /// Nil when the text is too short or mixed to tell.
    static func detect(_ text: String) -> String? {
        guard text.count > 20 else { return nil }
        let reader = NLLanguageRecognizer()
        reader.processString(text)
        guard let best = reader.languageHypotheses(withMaximum: 1).first, best.value > 0.6 else { return nil }
        return best.key.rawValue.split(separator: "-").first.map(String.init)
    }

    static func name(_ stored: String) -> String { codes[stored].map(SpokenLanguages.name) ?? tr("Same as recording") }
}

extension FormatStyle where Self == Date.FormatStyle {
    /// Dates written in the app's own language.
    static var inApp: Date.FormatStyle { Date.FormatStyle().locale(AppLanguage.current.locale) }
}
