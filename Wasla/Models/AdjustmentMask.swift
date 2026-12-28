import Foundation
import CoreGraphics

/// أقنعة تعديل موضعية متعددة (فرشاة/خطي/شعاعي/شخص/خلفية).
///
/// الإحداثيات كلها معيارية 0...1 فوق الصورة قبل القص (نفس إطار
/// قناع اللاعب القديم في ImageEditor.apply: بعد الاستقامة وقبل
/// القص)، وy من الأعلى كما تراه الواجهة. لذلك يعمل القناع نفسه
/// بدقة المعاينة وبدقة التصدير الكاملة بلا أي تحويل إضافي،
/// ويبقى مكانه ثابتًا عند تغيير القص. ملحوظة صادقة: تغيير
/// الاستقامة بعد رسم قناع يزيح القناع قليلًا نسبة لمحتوى
/// الصورة لأن إطاره إطار ما بعد الاستقامة؛ القص والقلب
/// والتدوير الربعي محسوبة بدقة في MaskGeometry.

/// نقطة معيارية داخل الصورة: x من اليسار، y من الأعلى.
struct MaskPoint: Equatable, Codable, Sendable {
    var x: Double
    var y: Double

    static let center = MaskPoint(x: 0.5, y: 0.5)

    var clamped: MaskPoint {
        MaskPoint(x: MaskClamp.unit(x), y: MaskClamp.unit(y))
    }
}

/// قصّ آمن لقيم الأقنعة: غير المنتهي يرجع لافتراضي معلن،
/// فوصفة مستوردة أو تالفة لا تنتج قناعًا خارج الصورة بصمت.
enum MaskClamp {
    static func value(_ raw: Double, _ range: ClosedRange<Double>,
                      fallback: Double) -> Double {
        guard raw.isFinite else { return fallback }
        return min(max(raw, range.lowerBound), range.upperBound)
    }

    static func unit(_ raw: Double, fallback: Double = 0.5) -> Double {
        value(raw, 0...1, fallback: fallback)
    }
}

enum AdjustmentMaskKind: String, Codable, Sendable, CaseIterable {
    case brush
    case linear
    case radial
    case person
    case background

    var arabicLabel: String {
        switch self {
        case .brush: return "فرشاة"
        case .linear: return "خطي"
        case .radial: return "شعاعي"
        case .person: return "شخص"
        case .background: return "خلفية"
        }
    }

    var icon: String {
        switch self {
        case .brush: return "paintbrush.pointed"
        case .linear: return "line.diagonal"
        case .radial: return "circle.dashed"
        case .person: return "person.crop.rectangle"
        case .background: return "person.crop.rectangle.badge.xmark"
        }
    }
}

/// تعديلات قناع واحد — تُطبق داخل القناع فقط بمزج CIImage.
struct MaskAdjustments: Equatable, Codable, Sendable {
    var exposure: Double = 0        // EV ‏-2...+2
    var shadows: Double = 0         // -100...+100
    var clarity: Double = 0         // -100...+100
    var saturation: Double = 0      // -100...+100
    var noiseReduction: Double = 0  // 0...100

    var isNeutral: Bool { self == MaskAdjustments() }

    init() {}

    // فك متسامح: حقل غائب يأخذ صفرًا بدل فشل الوصفة كلها
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        exposure = try container.decodeIfPresent(
            Double.self, forKey: .exposure) ?? 0
        shadows = try container.decodeIfPresent(
            Double.self, forKey: .shadows) ?? 0
        clarity = try container.decodeIfPresent(
            Double.self, forKey: .clarity) ?? 0
        saturation = try container.decodeIfPresent(
            Double.self, forKey: .saturation) ?? 0
        noiseReduction = try container.decodeIfPresent(
            Double.self, forKey: .noiseReduction) ?? 0
    }

    enum CodingKeys: String, CodingKey {
        case exposure, shadows, clarity, saturation, noiseReduction
    }

    var sanitized: MaskAdjustments {
        var result = MaskAdjustments()
        result.exposure = MaskClamp.value(exposure, -2...2, fallback: 0)
        result.shadows = MaskClamp.value(shadows, -100...100, fallback: 0)
        result.clarity = MaskClamp.value(clarity, -100...100, fallback: 0)
        result.saturation = MaskClamp.value(saturation, -100...100,
                                            fallback: 0)
        result.noiseReduction = MaskClamp.value(noiseReduction, 0...100,
                                                fallback: 0)
        return result
    }
}

/// قناع تعديل واحد قابل للحفظ داخل وصفة الصورة (JSON).
/// حقول كل نوع موجودة دائمًا بقيم افتراضية معقولة حتى يبقى
/// فك الترميز متسامحًا مع وصفات أقدم أو ناقصة الحقول.
struct AdjustmentMask: Identifiable, Equatable, Codable, Sendable {
    var id = UUID()
    var name: String
    var kind: AdjustmentMaskKind
    var isEnabled = true
    var isInverted = false
    var adjustments = MaskAdjustments()

    // فرشاة: ضربات من نقاط معيارية، الحجم قطر نسبة للضلع
    // الأقصر من الصورة، والنعومة 0...1 (0 حافة حادة).
    var brushStrokes: [[MaskPoint]] = []
    var brushSize: Double = 0.12
    var brushFeather: Double = 0.5

    // خطي: أبيض كامل عند البداية يتلاشى للأسود عند النهاية،
    // والنعومة تطيل مدى التلاشي حول منتصف الخط.
    var linearStart = MaskPoint(x: 0.5, y: 0.15)
    var linearEnd = MaskPoint(x: 0.5, y: 0.55)
    var linearFeather: Double = 0.5

    // شعاعي: مركز وأنصاف أقطار معيارية (x نسبة للعرض وy
    // نسبة للارتفاع)، والنعومة نسبة الجزء المتلاشي من نصف القطر.
    var radialCenter = MaskPoint.center
    var radialRadiusX: Double = 0.32
    var radialRadiusY: Double = 0.32
    var radialFeather: Double = 0.55

    /// سقوف صريحة حتى لا تنفجر الوصفة أو التاريخ الدائم
    /// بضربات فرشاة لا نهائية من لمس طويل أو ملف مستورد.
    static let maxMasksPerPhoto = 24
    static let maxBrushPointsPerMask = 4000
    static let maxNameLength = 60

    init(id: UUID = UUID(), name: String, kind: AdjustmentMaskKind) {
        self.id = id
        self.name = name
        self.kind = kind
    }

    /// قناع جديد باسم مرقّم لا يصطدم بأسماء موجودة.
    static func make(kind: AdjustmentMaskKind,
                     existing: [AdjustmentMask]) -> AdjustmentMask {
        let base = "قناع \(kind.arabicLabel)"
        let names = Set(existing.map(\.name))
        if !names.contains(base) {
            return AdjustmentMask(name: base, kind: kind)
        }
        var counter = 2
        while names.contains("\(base) \(counter)") { counter += 1 }
        return AdjustmentMask(name: "\(base) \(counter)", kind: kind)
    }

    /// هل لهذا القناع أثر فعلي الآن؟ فرشاة بلا ضربات أو
    /// تعديلات محايدة تعني لا مزج أصلًا في المحرك.
    var hasEffect: Bool {
        guard isEnabled, !adjustments.isNeutral else { return false }
        if kind == .brush {
            return brushStrokes.contains { !$0.isEmpty }
        }
        return true
    }

    var brushPointCount: Int {
        brushStrokes.reduce(0) { $0 + $1.count }
    }

    /// نسخة مقصوصة القيم آمنة للتطبيق والحفظ: إحداثيات داخل
    /// الصورة، مديات منزلقات محترمة، سقف نقاط واسم.
    var sanitized: AdjustmentMask {
        var result = self
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        result.name = trimmed.isEmpty
            ? "قناع \(kind.arabicLabel)"
            : String(trimmed.prefix(Self.maxNameLength))
        result.adjustments = adjustments.sanitized
        result.brushSize = MaskClamp.value(brushSize, 0.01...0.6,
                                           fallback: 0.12)
        result.brushFeather = MaskClamp.unit(brushFeather, fallback: 0.5)
        result.linearStart = linearStart.clamped
        result.linearEnd = linearEnd.clamped
        result.linearFeather = MaskClamp.unit(linearFeather, fallback: 0.5)
        result.radialCenter = radialCenter.clamped
        result.radialRadiusX = MaskClamp.value(radialRadiusX, 0.02...1.5,
                                               fallback: 0.32)
        result.radialRadiusY = MaskClamp.value(radialRadiusY, 0.02...1.5,
                                               fallback: 0.32)
        result.radialFeather = MaskClamp.unit(radialFeather, fallback: 0.55)
        // ضربات فارغة تُحذف، والنقاط تُقصّ للسقف مع إبقاء
        // أحدث الضربات كاملة قدر الإمكان بدل قطع ضربة وسطها
        // بصمت: نحذف من أقدم ضربة حتى نصل للسقف.
        var strokes = brushStrokes
            .map { $0.map(\.clamped) }
            .filter { !$0.isEmpty }
        var total = strokes.reduce(0) { $0 + $1.count }
        while total > Self.maxBrushPointsPerMask, !strokes.isEmpty {
            total -= strokes.removeFirst().count
        }
        result.brushStrokes = strokes
        return result
    }

    /// قائمة مقصوصة بسقف عدد الأقنعة — تُستخدم عند فك
    /// الوصفة وعند استيراد بريست حتى لا تتضخم بلا حد.
    static func sanitizedList(
        _ masks: [AdjustmentMask]) -> [AdjustmentMask] {
        Array(masks.prefix(maxMasksPerPhoto)).map(\.sanitized)
    }

    // فك متسامح: أي حقل غائب يأخذ افتراضيه بدل فشل الوصفة كلها.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id)
            ?? UUID()
        kind = try container.decodeIfPresent(
            AdjustmentMaskKind.self, forKey: .kind) ?? .brush
        name = try container.decodeIfPresent(String.self, forKey: .name)
            ?? "قناع \(kind.arabicLabel)"
        isEnabled = try container.decodeIfPresent(
            Bool.self, forKey: .isEnabled) ?? true
        isInverted = try container.decodeIfPresent(
            Bool.self, forKey: .isInverted) ?? false
        adjustments = try container.decodeIfPresent(
            MaskAdjustments.self, forKey: .adjustments)
            ?? MaskAdjustments()
        brushStrokes = try container.decodeIfPresent(
            [[MaskPoint]].self, forKey: .brushStrokes) ?? []
        brushSize = try container.decodeIfPresent(
            Double.self, forKey: .brushSize) ?? 0.12
        brushFeather = try container.decodeIfPresent(
            Double.self, forKey: .brushFeather) ?? 0.5
        linearStart = try container.decodeIfPresent(
            MaskPoint.self, forKey: .linearStart)
            ?? MaskPoint(x: 0.5, y: 0.15)
        linearEnd = try container.decodeIfPresent(
            MaskPoint.self, forKey: .linearEnd)
            ?? MaskPoint(x: 0.5, y: 0.55)
        linearFeather = try container.decodeIfPresent(
            Double.self, forKey: .linearFeather) ?? 0.5
        radialCenter = try container.decodeIfPresent(
            MaskPoint.self, forKey: .radialCenter) ?? .center
        radialRadiusX = try container.decodeIfPresent(
            Double.self, forKey: .radialRadiusX) ?? 0.32
        radialRadiusY = try container.decodeIfPresent(
            Double.self, forKey: .radialRadiusY) ?? 0.32
        radialFeather = try container.decodeIfPresent(
            Double.self, forKey: .radialFeather) ?? 0.55
    }

    enum CodingKeys: String, CodingKey {
        case id, name, kind, isEnabled, isInverted, adjustments
        case brushStrokes, brushSize, brushFeather
        case linearStart, linearEnd, linearFeather
        case radialCenter, radialRadiusX, radialRadiusY, radialFeather
    }
}

/// تحويلات إحداثيات نقية بين ما يراه المستخدم (الصورة بعد
/// القص والقلب والتدوير الربعي) وإطار القناع (قبل القص).
/// الاستقامة الصغيرة لا تدخل هنا — انظر ملحوظة أعلى الملف.
enum MaskGeometry {

    /// نقطة معروضة معيارية (0...1 داخل إطار العرض) إلى نقطة
    /// قناع معيارية قبل القص.
    static func maskPoint(fromDisplayed point: MaskPoint,
                          crop: CropSettings) -> MaskPoint {
        // فك التدوير الربعي أولًا: العرض مدوّر باتجاه عقارب
        // الساعة بمقدار quarterTurns فوق إطار ما بعد القص.
        var p = point.clamped
        let turns = ((crop.quarterTurns % 4) + 4) % 4
        for _ in 0..<turns {
            // عكس تدوير عقارب الساعة ربعًا: (x,y) -> (y, 1-x)
            p = MaskPoint(x: p.y, y: 1 - p.x)
        }
        // فك القلب
        if crop.flipHorizontal { p.x = 1 - p.x }
        if crop.flipVertical { p.y = 1 - p.y }
        // من إطار القص إلى الصورة الكاملة قبل القص
        let clamped = CropGeometry.clamp(crop)
        return MaskPoint(
            x: MaskClamp.unit(clamped.x + p.x * clamped.width),
            y: MaskClamp.unit(clamped.y + p.y * clamped.height))
    }

    /// نقطة قناع إلى نقطة معروضة — لرسوم التراكب في المحرر.
    /// قد تقع خارج 0...1 إن كانت خارج منطقة القص، وهذا مقصود
    /// حتى تُرسم خارج الإطار وتُقص بصريًا لا أن تنزاح.
    static func displayedPoint(fromMask point: MaskPoint,
                               crop: CropSettings) -> MaskPoint {
        let clamped = CropGeometry.clamp(crop)
        var p = MaskPoint(
            x: (point.x - clamped.x) / max(clamped.width, 0.0001),
            y: (point.y - clamped.y) / max(clamped.height, 0.0001))
        if crop.flipHorizontal { p.x = 1 - p.x }
        if crop.flipVertical { p.y = 1 - p.y }
        let turns = ((crop.quarterTurns % 4) + 4) % 4
        for _ in 0..<turns {
            // تدوير باتجاه عقارب الساعة ربعًا: (x,y) -> (1-y, x)
            p = MaskPoint(x: 1 - p.y, y: p.x)
        }
        return p
    }

    /// طرفا التدرج الخطي الفعليان بعد توسيع مدى التلاشي
    /// بالنعومة حول المنتصف (نعومة 0.5 = الطرفان كما هما).
    static func linearEndpoints(
        _ mask: AdjustmentMask) -> (start: MaskPoint, end: MaskPoint) {
        let feather = MaskClamp.unit(mask.linearFeather, fallback: 0.5)
        let scale = 0.5 + feather
        let mid = MaskPoint(
            x: (mask.linearStart.x + mask.linearEnd.x) / 2,
            y: (mask.linearStart.y + mask.linearEnd.y) / 2)
        func expanded(_ point: MaskPoint) -> MaskPoint {
            MaskPoint(x: mid.x + (point.x - mid.x) * scale,
                      y: mid.y + (point.y - mid.y) * scale)
        }
        return (expanded(mask.linearStart), expanded(mask.linearEnd))
    }
}
