import Foundation

/// مجموعات إعدادات قابلة للنسخ/اللصق الانتقائي (المرحلة 06):
/// يختار المصور ما يُلصق (ضوء فقط مثلًا) فلا تُدهس بقية
/// تعديلات الصورة الهدف.
enum EditGroup: String, CaseIterable, Identifiable, Sendable {
    case light = "الضوء"
    case color = "الألوان"
    case curve = "المنحنى"
    case effects = "التأثيرات"
    case masks = "الأقنعة"
    case detail = "التفاصيل"
    case noise = "إزالة النويز"
    case crop = "القص والاستقامة"
    case optics = "التصحيح البصري"
    static let defaults = Set(allCases).subtracting([.crop, .masks])
    var id: String { rawValue }
}

enum EditClipboard {

    /// لصق المجموعات المختارة من المصدر فوق الهدف، وإبقاء
    /// كل ما عداها كما هو في الهدف. منطق نقي قابل للاختبار.
    static func applying(groups: Set<EditGroup>,
                         from source: EditSettings,
                         to target: EditSettings) -> EditSettings {
        var result = target
        if groups.contains(.light) {
            result.exposure = source.exposure
            result.contrast = source.contrast
            result.highlights = source.highlights
            result.shadows = source.shadows
            result.whites = source.whites
            result.blacks = source.blacks
        }
        if groups.contains(.color) {
            result.temperature = source.temperature
            result.tint = source.tint
            result.vibrance = source.vibrance
            result.saturation = source.saturation
            result.hsl = source.hsl
            result.grading = source.grading
        }
        if groups.contains(.curve) {
            result.curvePoints = source.curvePoints
        }
        if groups.contains(.effects) {
            result.clarity = source.clarity
            result.dehaze = source.dehaze
            result.texture = source.texture
            result.vignette = source.vignette
        }
        if groups.contains(.masks) {
            result.maskEnabled = source.maskEnabled
            result.maskInverted = source.maskInverted
            result.maskExposure = source.maskExposure
            result.maskShadows = source.maskShadows
            result.maskClarity = source.maskClarity
            result.maskBackgroundNoise = source.maskBackgroundNoise
            result.masks = source.masks
        }
        if groups.contains(.detail) {
            result.sharpness = source.sharpness
        }
        if groups.contains(.noise) {
            result.noiseReduction = source.noiseReduction
            result.colorNoiseReduction = source.colorNoiseReduction
            result.noiseDetail = source.noiseDetail
            result.noiseMode = source.noiseMode
            result.aiNoiseEnabled = source.aiNoiseEnabled
            result.aiNoiseStrength = source.aiNoiseStrength
        }
        if groups.contains(.crop) {
            result.crop = source.crop
            result.straighten = source.straighten
        }
        if groups.contains(.optics) {
            result.lensCorrection = source.lensCorrection
            result.chromaticAberration = source.chromaticAberration
        }
        return result
    }

    // MARK: - حافظة مشتركة بين المحرر والمكتبة

    /// وصفة منسوخة محفوظة على القرص لتلصق جماعيًا من المكتبة
    /// بعد إغلاق المحرر — JSON صغير في Application Support.
    private static var clipboardURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory,
                                 in: .userDomainMask).first?
            .appendingPathComponent("Wasla", isDirectory: true)
            .appendingPathComponent("edit-clipboard.json")
    }

    static func store(_ edit: EditSettings) {
        guard let url = clipboardURL,
              let data = try? JSONEncoder().encode(edit) else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic])
    }

    static func load() -> EditSettings? {
        guard let url = clipboardURL,
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(EditSettings.self, from: data)
    }
}
