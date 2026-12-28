import Foundation

enum AppLanguage: String {
    case english = "en"
    case simplifiedChinese = "zh-Hans"
    case system

    static let key = "auralivaLanguage"

    static var current: Self {
        UserDefaults.standard.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .english
    }

    var resolved: Self {
        guard self == .system else { return self }
        return Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true ? .simplifiedChinese : .english
    }

    var locale: Locale { Locale(identifier: resolved.rawValue) }

    private static let resources: [AppLanguage: Bundle] = {
        var bundles: [AppLanguage: Bundle] = [:]
        for language in [AppLanguage.english, .simplifiedChinese] {
            if let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj") {
                bundles[language] = Bundle(path: path)
            }
        }
        return bundles
    }()

    func text(_ key: String) -> String {
        (Self.resources[resolved] ?? .main).localizedString(forKey: key, value: nil, table: nil)
    }
}

// For UIKit, menu models, alerts and formatted values that don't receive SwiftUI's locale.
func appText(_ key: String, _ arguments: CVarArg...) -> String {
    let format = AppLanguage.current.text(key)
    return arguments.isEmpty ? format : String(format: format, arguments: arguments)
}

func songCount(_ count: Int) -> String {
    count == 1 ? appText("1 首歌曲") : appText("%@ 首歌曲", String(count))
}

func albumCount(_ count: Int) -> String {
    count == 1 ? appText("1 张专辑") : appText("%@ 张专辑", String(count))
}

// Translate only the scanner's display placeholders. Keep raw metadata and grouping keys intact.
func displayedArtist(_ name: String) -> String {
    name == "未知艺术家" ? appText(name) : name
}

func displayedAlbumArtist(_ name: String) -> String {
    name == "合辑" ? appText(name) : displayedArtist(name)
}
