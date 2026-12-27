import SwiftUI

/// إعدادات المظهر واللغة (المرحلة 10): ليلي/نهاري/نظام،
/// عربي RTL وإنجليزي LTR. تُحفظ في UserDefaults، وتدعم
/// وسائط إقلاع للاختبار البصري: -wasla.appearance و-wasla.language.
@MainActor
final class AppSettings: ObservableObject {
    enum Appearance: String, CaseIterable, Identifiable {
        case system, dark, light
        var id: String { rawValue }
        var colorScheme: ColorScheme? {
            switch self {
            case .system: return nil
            case .dark: return .dark
            case .light: return .light
            }
        }
        func label(_ lang: Language) -> String {
            switch (self, lang) {
            case (.system, .ar): return "النظام"
            case (.dark, .ar): return "ليلي"
            case (.light, .ar): return "نهاري"
            case (.system, .en): return "System"
            case (.dark, .en): return "Dark"
            case (.light, .en): return "Light"
            }
        }
    }

    enum Language: String, CaseIterable, Identifiable {
        case ar, en
        var id: String { rawValue }
        var layoutDirection: LayoutDirection { self == .ar ? .rightToLeft : .leftToRight }
        var locale: Locale { Locale(identifier: self == .ar ? "ar" : "en") }
        var label: String { self == .ar ? "العربية" : "English" }
    }

    @Published var appearance: Appearance {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }
    @Published var language: Language {
        didSet { defaults.set(language.rawValue, forKey: Keys.language) }
    }

    private let defaults: UserDefaults
    private enum Keys {
        static let appearance = "wasla.appearance"
        static let language = "wasla.language"
    }

    init(defaults: UserDefaults = .standard,
         arguments: [String] = ProcessInfo.processInfo.arguments) {
        self.defaults = defaults
        if arguments.contains("-wasla.resetUI") {
            defaults.removeObject(forKey: "wasla.ui.section")
        }
        func argValue(_ flag: String) -> String? {
            guard let i = arguments.firstIndex(of: flag),
                  arguments.indices.contains(i + 1) else { return nil }
            return arguments[i + 1]
        }
        appearance = Appearance(rawValue: argValue("-wasla.appearance")
            ?? defaults.string(forKey: Keys.appearance) ?? "") ?? .dark
        language = Language(rawValue: argValue("-wasla.language")
            ?? defaults.string(forKey: Keys.language) ?? "") ?? .ar
    }

    /// نص واجهة بلغتين لأقسام التنقل والإعدادات.
    /// بقية شاشات التحرير عربية حاليًا (حدّ موثق في README).
    func t(_ ar: String, _ en: String) -> String { language == .ar ? ar : en }
}
