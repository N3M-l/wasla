import Foundation

struct Preset: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let edit: EditSettings
}

enum PresetLibrary {
    static let all: [Preset] = [
        Preset(name: "ملعب ليلي", edit: .init(exposure: 0.15, contrast: 18, highlights: -25, shadows: 20,
                                              vibrance: 22, saturation: 8, clarity: 18, sharpness: 45, noiseReduction: 20)),
        Preset(name: "طبيعي نظيف", edit: .init(exposure: 0.05, contrast: 8, shadows: 10, vibrance: 10, sharpness: 35)),
        Preset(name: "سينمائي", edit: .init(contrast: 22, highlights: -35, shadows: 8, blacks: 12,
                                            temperature: 250, saturation: -14, clarity: 10, sharpness: 30)),
        Preset(name: "تباين قوي", edit: .init(contrast: 38, whites: 15, blacks: -18, vibrance: 14, clarity: 22, sharpness: 50)),
        Preset(name: "ألوان نابضة", edit: .init(exposure: 0.1, contrast: 14, vibrance: 45, saturation: 22, sharpness: 40)),
        Preset(name: "دافئ ذهبي", edit: .init(exposure: 0.12, contrast: 10, temperature: 650, vibrance: 20, sharpness: 35)),
        Preset(name: "بارد أزرق", edit: .init(exposure: 0.08, contrast: 14, temperature: -650, vibrance: 12, sharpness: 35)),
        Preset(name: "أبيض وأسود درامي", edit: .init(contrast: 42, whites: 18, blacks: -22, saturation: -100, clarity: 28, sharpness: 55)),
        Preset(name: "أبيض وأسود ناعم", edit: .init(exposure: 0.15, contrast: 6, shadows: 22, saturation: -100, sharpness: 25)),
        Preset(name: "فيلمي باهت", edit: .init(exposure: 0.15, contrast: -14, blacks: 24, saturation: -24, sharpness: 18)),
        Preset(name: "رياضي حاد", edit: .init(exposure: 0.12, contrast: 24, highlights: -20, shadows: 24,
                                              vibrance: 28, clarity: 34, dehaze: 14, sharpness: 70, noiseReduction: 15)),
        Preset(name: "ظلال مفتوحة", edit: .init(exposure: 0.3, contrast: -4, shadows: 55, blacks: 18, vibrance: 14, sharpness: 35)),
        Preset(name: "إضاءة مختلطة", edit: .init(exposure: 0.1, contrast: 12, highlights: -18, shadows: 16,
                                                 temperature: -220, tint: -6, vibrance: 8, sharpness: 40)),
        Preset(name: "نهاري مشرق", edit: .init(exposure: 0.22, contrast: 10, highlights: -14, vibrance: 26, saturation: 10, sharpness: 45)),
        Preset(name: "غروب دافئ", edit: .init(exposure: 0.08, contrast: 16, temperature: 950, tint: 10, vibrance: 30, sharpness: 35)),
        Preset(name: "مطفي", edit: .init(exposure: 0.12, contrast: -10, whites: -8, blacks: 30, saturation: -12, sharpness: 22)),
        Preset(name: "ألوان فريق", edit: .init(exposure: 0.1, contrast: 18, vibrance: 36, saturation: 14, clarity: 20, sharpness: 50)),
    ]
}
