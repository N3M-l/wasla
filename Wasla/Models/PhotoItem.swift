import Foundation
import CoreGraphics

/// وضع إزالة النويز: سريع للتسليم أثناء المباراة، وجودة لمرور
/// أكمل بطبقات لون وتفاصيل إضافية (المرحلة 05).
enum NoiseMode: String, Codable, Sendable, CaseIterable {
    case fast = "سريع"
    case quality = "جودة"
}

/// تعديل قناة لون واحدة في HSL (المرحلة 06) — كلها -100...+100.
struct HSLChannelAdjustment: Equatable, Codable, Sendable {
    var hue: Double = 0
    var saturation: Double = 0
    var luminance: Double = 0
    var isNeutral: Bool { self == HSLChannelAdjustment() }
}

/// مزج الألوان بثماني قنوات كما في مرجع المحرر.
struct HSLAdjustments: Equatable, Codable, Sendable {
    var red = HSLChannelAdjustment()
    var orange = HSLChannelAdjustment()
    var yellow = HSLChannelAdjustment()
    var green = HSLChannelAdjustment()
    var aqua = HSLChannelAdjustment()
    var blue = HSLChannelAdjustment()
    var purple = HSLChannelAdjustment()
    var magenta = HSLChannelAdjustment()
    var isNeutral: Bool { self == HSLAdjustments() }

    /// القنوات بترتيب عجلة الألوان مع مركز كل قناة بالدرجات.
    static let channelCenters: [(name: String, center: Double)] = [
        ("red", 0), ("orange", 30), ("yellow", 60), ("green", 120),
        ("aqua", 180), ("blue", 240), ("purple", 275), ("magenta", 320),
    ]

    func channel(named name: String) -> HSLChannelAdjustment {
        switch name {
        case "red": return red
        case "orange": return orange
        case "yellow": return yellow
        case "green": return green
        case "aqua": return aqua
        case "blue": return blue
        case "purple": return purple
        default: return magenta
        }
    }

    mutating func setChannel(_ value: HSLChannelAdjustment, named name: String) {
        switch name {
        case "red": red = value
        case "orange": orange = value
        case "yellow": yellow = value
        case "green": green = value
        case "aqua": aqua = value
        case "blue": blue = value
        case "purple": purple = value
        default: magenta = value
        }
    }
}

/// عجلة تدرج لوني واحدة: درجة لون وقوة.
struct GradeWheel: Equatable, Codable, Sendable {
    var hue: Double = 0        // 0...360
    var strength: Double = 0   // 0...100
    var isNeutral: Bool { strength == 0 }
}

/// تدرج ألوان ظلال/وسط/إضاءات مع توازن.
struct ColorGrading: Equatable, Codable, Sendable {
    var shadows = GradeWheel()
    var midtones = GradeWheel()
    var highlights = GradeWheel()
    var balance: Double = 0    // -100...+100
    var isNeutral: Bool {
        shadows.isNeutral && midtones.isNeutral
            && highlights.isNeutral && balance == 0
    }
}

/// قص غير مدمر بمستطيل معياري 0...1 فوق الصورة بعد الاستقامة،
/// مع تدوير ربعي وقلب. الأصل لا يُمس.
struct CropSettings: Equatable, Codable, Sendable {
    var x: Double = 0
    var y: Double = 0
    var width: Double = 1
    var height: Double = 1
    var quarterTurns: Int = 0  // 0...3 باتجاه عقارب الساعة
    var flipHorizontal = false
    var flipVertical = false
    var aspectName = "حر"
    var isFullFrame: Bool {
        x == 0 && y == 0 && width == 1 && height == 1
            && quarterTurns == 0 && !flipHorizontal && !flipVertical
    }
}

/// نقطة منحنى درجات (x وy بين 0 و1).
struct CurvePoint: Equatable, Codable, Sendable {
    var x: Double
    var y: Double
    static let identity: [CurvePoint] = [
        CurvePoint(x: 0, y: 0), CurvePoint(x: 0.25, y: 0.25),
        CurvePoint(x: 0.5, y: 0.5), CurvePoint(x: 0.75, y: 0.75),
        CurvePoint(x: 1, y: 1),
    ]
}

/// إعدادات تعديل غير مدمّرة: تُحفظ كوصفة فوق الملف الأصلي دون تغييره.
struct EditSettings: Equatable, Codable, Sendable {
    var exposure: Double = 0        // EV ‏-3...+3
    var contrast: Double = 0        // -100...+100
    var highlights: Double = 0      // -100...+100
    var shadows: Double = 0         // -100...+100
    var whites: Double = 0
    var blacks: Double = 0
    var temperature: Double = 0     // إزاحة كلفن تقريبية -2000...+2000
    var tint: Double = 0            // -100...+100
    var vibrance: Double = 0        // -100...+100
    var saturation: Double = 0      // -100...+100
    var clarity: Double = 0         // -100...+100
    var dehaze: Double = 0          // -100...+100
    var sharpness: Double = 0       // 0...100
    var noiseReduction: Double = 0  // 0...100 — ضوضاء الإضاءة
    var straighten: Double = 0      // درجات -15...+15
    // المرحلة 05 — إزالة نويز مفصلة
    var colorNoiseReduction: Double = 0  // 0...100 — ضوضاء اللون
    var noiseDetail: Double = 50         // 0...100 — حفظ التفاصيل
    var noiseMode: NoiseMode = .quality
    // نويز AI محلي (NAFNet Core ML داخل التطبيق، بلا شبكة):
    // عند التفعيل يحل محل التقليدي في الرسم، وقيم التقليدي
    // تبقى محفوظة للتراجع الفوري عند فشل النموذج.
    var aiNoiseEnabled = false
    var aiNoiseStrength: Double = 70     // 0...100 مزج مع الأصل
    // المرحلة 06 — المحرر الكامل
    var texture: Double = 0          // -100...+100
    var vignette: Double = 0         // -100...+100 (سالب تظليل حواف)
    var hsl = HSLAdjustments()
    var grading = ColorGrading()
    var curvePoints: [CurvePoint] = CurvePoint.identity
    var crop = CropSettings()
    var lensCorrection = false       // عند فك RAW إن عرضه النظام
    var chromaticAberration: Double = 0  // 0...100 عند فك RAW
    // المرحلة 07 — قناع لاعب بتقسيم أشخاص Vision على الجهاز
    var maskEnabled = false
    var maskInverted = false         // طرح: التعديل على الخلفية
    var maskExposure: Double = 0     // EV ‏-2...+2 على اللاعب
    var maskShadows: Double = 0      // -100...+100
    var maskClarity: Double = 0      // -100...+100
    var maskBackgroundNoise: Double = 0  // 0...100 نويز الخلفية
    // أقنعة متعددة (فرشاة/خطي/شعاعي/شخص/خلفية) — تتعايش مع
    // قناع اللاعب القديم أعلاه الذي يبقى يعمل كما هو في
    // الوصفات القديمة؛ الجديد يُطبق بعده في ImageEditor.
    var masks: [AdjustmentMask] = []

    var curveIsIdentity: Bool { curvePoints == CurvePoint.identity }

    /// هندسة فقط (قص/استقامة/قلب/تدوير) دون أي تعديل لون أو
    /// إضاءة: وصفة «قبل» في المقارنة حتى يطابق إطارها إطار
    /// «بعد» تمامًا فلا تقفز الصورة عند التبديل.
    var geometryOnly: EditSettings {
        var neutral = EditSettings()
        neutral.crop = crop
        neutral.straighten = straighten
        return neutral
    }

    var isNeutral: Bool { self == EditSettings() }
}

extension EditSettings {
    /// فك ترميز متسامح: وصفات محفوظة قبل المرحلة 05 لا تحمل
    /// حقول النويز الجديدة، فتأخذ قيمها الافتراضية بدل أن يفشل
    /// الفك كله وتصفر تعديلات الصورة بصمت.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value(_ key: CodingKeys, default fallback: Double) throws -> Double {
            try container.decodeIfPresent(Double.self, forKey: key) ?? fallback
        }
        exposure = try value(.exposure, default: 0)
        contrast = try value(.contrast, default: 0)
        highlights = try value(.highlights, default: 0)
        shadows = try value(.shadows, default: 0)
        whites = try value(.whites, default: 0)
        blacks = try value(.blacks, default: 0)
        temperature = try value(.temperature, default: 0)
        tint = try value(.tint, default: 0)
        vibrance = try value(.vibrance, default: 0)
        saturation = try value(.saturation, default: 0)
        clarity = try value(.clarity, default: 0)
        dehaze = try value(.dehaze, default: 0)
        sharpness = try value(.sharpness, default: 0)
        noiseReduction = try value(.noiseReduction, default: 0)
        straighten = try value(.straighten, default: 0)
        colorNoiseReduction = try value(.colorNoiseReduction, default: 0)
        noiseDetail = try value(.noiseDetail, default: 50)
        noiseMode = try container.decodeIfPresent(NoiseMode.self,
                                                  forKey: .noiseMode)
            ?? .quality
        aiNoiseEnabled = try container.decodeIfPresent(
            Bool.self, forKey: .aiNoiseEnabled) ?? false
        aiNoiseStrength = try value(.aiNoiseStrength, default: 70)
        // حقول المرحلة 06: وصفات أقدم تأخذ الافتراضيات
        texture = try value(.texture, default: 0)
        vignette = try value(.vignette, default: 0)
        hsl = try container.decodeIfPresent(HSLAdjustments.self,
                                            forKey: .hsl)
            ?? HSLAdjustments()
        grading = try container.decodeIfPresent(ColorGrading.self,
                                                forKey: .grading)
            ?? ColorGrading()
        curvePoints = try container.decodeIfPresent(
            [CurvePoint].self, forKey: .curvePoints) ?? CurvePoint.identity
        crop = try container.decodeIfPresent(CropSettings.self,
                                             forKey: .crop) ?? CropSettings()
        lensCorrection = try container.decodeIfPresent(
            Bool.self, forKey: .lensCorrection) ?? false
        chromaticAberration = try value(.chromaticAberration, default: 0)
        // حقول قناع المرحلة 07: وصفات أقدم تأخذ الافتراضيات
        maskEnabled = try container.decodeIfPresent(
            Bool.self, forKey: .maskEnabled) ?? false
        maskInverted = try container.decodeIfPresent(
            Bool.self, forKey: .maskInverted) ?? false
        maskExposure = try value(.maskExposure, default: 0)
        maskShadows = try value(.maskShadows, default: 0)
        maskClarity = try value(.maskClarity, default: 0)
        maskBackgroundNoise = try value(.maskBackgroundNoise, default: 0)
        // أقنعة متعددة: وصفات أقدم بلا الحقل تأخذ قائمة فارغة،
        // وقيمها تُقصّ للمديات الآمنة عند الفك نفسه
        masks = AdjustmentMask.sanitizedList(
            try container.decodeIfPresent(
                [AdjustmentMask].self, forKey: .masks) ?? [])
    }

    enum CodingKeys: String, CodingKey {
        case exposure, contrast, highlights, shadows, whites, blacks
        case temperature, tint, vibrance, saturation, clarity, dehaze
        case sharpness, noiseReduction, straighten
        case colorNoiseReduction, noiseDetail, noiseMode
        case aiNoiseEnabled, aiNoiseStrength
        case texture, vignette, hsl, grading, curvePoints, crop
        case lensCorrection, chromaticAberration
        case maskEnabled, maskInverted, maskExposure, maskShadows
        case maskClarity, maskBackgroundNoise, masks
    }
}

struct PhotoItem: Identifiable, Equatable, Sendable {
    var id = UUID()
    var fileName: String
    var format: String              // CR2 / NEF / ARW / RAF / RW2 / ORF / DNG / JPEG ...
    var fileSize: Int64
    var iso: Int?
    /// رابط الملف الأصلي كما هو (RAW لا يُمسّ أبدًا).
    var originalURL: URL?
    /// معاينة JPEG المدمجة المستخرجة من RAW، كاملة الدقة.
    var previewData: Data?
    var previewSize: CGSize = .zero
    /// مصغرة تعكس التعديل الحالي، مولدة في الخلفية (JPEG صغير).
    var thumbnailData: Data?
    var isStarred = false
    var isRejected = false
    var rating = 0
    /// بصمة محتوى لكشف المكررات، ومسار الأصل المنسوخ داخل تخزين التطبيق.
    var fingerprint = ""
    var relativePath = ""
    var hasPreview = false
    var edit = EditSettings()
    var appliedPresetName: String?
    /// نتيجة التحقق بعد تطبيق بريست جماعي.
    var verification: Verification = .pending

    enum Verification: String, Sendable {
        case pending = "بانتظار التحقق"
        case ok = "تم التحقق"
        case needsReview = "يحتاج مراجعة"
    }

    /// مساواة تشمل كل ما يظهر للمصور ويتغير أثناء العمل:
    /// التعديل والتقييم والمصغرة والبريست والتحقق. مقارنة
    /// id وحده كانت تجعل تغيير edit غير مرئي لأي مقارنة
    /// SwiftUI تعتمد Equatable فلا تُعاد رسم الخلية/اللوحة.
    /// previewData الكبيرة مستثناة عمدًا: لا تتغير بعد
    /// الاستيراد، ومقارنتها في شبكة مئات الصور مكلفة.
    static func == (lhs: PhotoItem, rhs: PhotoItem) -> Bool {
        lhs.id == rhs.id
            && lhs.edit == rhs.edit
            && lhs.isStarred == rhs.isStarred
            && lhs.isRejected == rhs.isRejected
            && lhs.rating == rhs.rating
            && lhs.thumbnailData == rhs.thumbnailData
            && lhs.appliedPresetName == rhs.appliedPresetName
            && lhs.verification == rhs.verification
            && lhs.hasPreview == rhs.hasPreview
    }
}
