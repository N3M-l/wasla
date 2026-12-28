import Foundation
import CoreGraphics

/// إحصاءات صورة محسوبة من معاينة مصغرة على الجهاز (المرحلة 07).
/// كل القيم 0...1 ما عدا الحدة فهي تباين لابلاسي معياري تقريبي.
/// لا نموذج خارجي هنا: حساب مباشر من البكسلات، وثقته في النتائج
/// تُبنى على مقدار ابتعاد القيمة عن عتبتها لا على ادعاء ذكاء.
struct SmartImageStats: Equatable, Codable, Sendable {
    var meanLuminance: Double = 0
    var medianLuminance: Double = 0
    var percentile5: Double = 0
    var percentile95: Double = 0
    /// نسبة البكسلات شبه السوداء/شبه البيضاء (قصّ فعلي).
    var shadowClipRatio: Double = 0
    var highlightClipRatio: Double = 0
    var meanRed: Double = 0
    var meanGreen: Double = 0
    var meanBlue: Double = 0
    var meanSaturation: Double = 0
    /// تباين استجابة لابلاسيان على نسخة رمادية مصغرة؛ الأعلى أحدّ.
    /// يتأثر بالنويز عند ISO عالٍ، لذلك لا يُستخدم وحده للحكم.
    var sharpness: Double = 0

    var dynamicRange: Double { max(0, percentile95 - percentile5) }
}

enum SmartFindingKind: String, Codable, Sendable, CaseIterable {
    case dark = "مظلمة"
    case bright = "إضاءة قوية"
    case clippedHighlights = "إضاءات مقصوصة"
    case clippedShadows = "ظلال مقصوصة"
    case blurry = "مهزوزة أو ضعيفة التركيز"
    case lowContrast = "تباين منخفض"
    case warmCast = "انحراف لوني دافئ"
    case coolCast = "انحراف لوني بارد"
    case greenCast = "انحراف لوني أخضر"
    case closedEyes = "عيون مغلقة محتملة"
    case duplicate = "مكررة"
    case similar = "متشابهة"
    case burstBest = "أفضل لقطة في دفعتها"
}

/// نتيجة واحدة بثقة ظاهرة 0...1. لا نتيجة تحذف أو ترفض صورة
/// أبدًا — الترشيح والتنبيه فقط، والقرار للمصور.
struct SmartFinding: Equatable, Codable, Sendable, Identifiable {
    var kind: SmartFindingKind
    var confidence: Double
    var detail: String
    var id: String { kind.rawValue }
}

/// مستطيل معياري 0...1 أصله أعلى اليسار كما تراه الواجهة.
struct SmartRect: Equatable, Codable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    var area: Double { max(0, width) * max(0, height) }
    var midX: Double { x + width / 2 }
    var midY: Double { y + height / 2 }
}

/// تحليل صورة واحدة كاملًا: إحصاءات، نتائج بثقة، درجة جودة
/// للترتيب فقط، بصمة إدراكية للتشابه، مواضع أشخاص من Vision،
/// ووصفة أوتو مقترحة لا تُطبق إلا بمراجعة المستخدم.
struct SmartAnalysis: Equatable, Codable, Sendable {
    var stats = SmartImageStats()
    var findings: [SmartFinding] = []
    /// 0...100 لترتيب الترشيحات فقط، ليست حكمًا نهائيًا.
    var qualityScore: Double = 0
    /// بصمة dHash ‏64 بت للتشابه البصري.
    var perceptualHash: UInt64 = 0
    var personBoxes: [SmartRect] = []
    var faceCount: Int = 0
    /// احتمال عيون مغلقة لأوضح وجه، nil إن لم يُكتشف وجه بمعالم.
    var closedEyeConfidence: Double?
    var horizonDegrees: Double = 0
    var suggestedEdit = EditSettings()
    var autoConfidence: Double = 0
    var analyzedAt = Date()

    func finding(_ kind: SmartFindingKind) -> SmartFinding? {
        findings.first { $0.kind == kind }
    }
    var isBlurry: Bool { finding(.blurry) != nil }
}

/// منطق الفرز النقي: قرار الأوتو، درجة الجودة، البصمة الإدراكية،
/// تجميع المتشابهات والدفعات، ترشيح الأفضل، القص الذكي، العيون.
/// كله قابل للاختبار دون Vision ودون صور.
enum SmartSortLogic {

    // MARK: - قرار الأوتو من الإحصاءات

    /// وصفة مقترحة من إحصاءات الصورة نفسها: تعريض نحو وسيط
    /// مستهدف، إضاءات/ظلال حسب القصّ الفعلي، توازن أبيض
    /// gray-world مقصوص بسقف آمن حتى لا يُفسد إضاءة ملعب
    /// ملونة قصدًا، وحدة/وضوح يتناسبان مع حدة الصورة المقاسة.
    static func autoDecision(stats: SmartImageStats, iso: Int?,
                             horizonDegrees: Double,
                             noiseEstimate: NoiseCurve.Suggestion? = nil)
        -> (edit: EditSettings, confidence: Double,
            findings: [SmartFinding]) {
        var edit = EditSettings()
        var findings: [SmartFinding] = []

        // التعريض: الوسيط أصدق من المتوسط مع جمهور/سماء ساطعة
        let median = max(stats.medianLuminance, 0.01)
        let ev = log2(0.42 / median)
        edit.exposure = clamp(ev * 0.75, -1.4, 1.4)
        if stats.medianLuminance < 0.22 {
            findings.append(SmartFinding(
                kind: .dark,
                confidence: clamp((0.22 - stats.medianLuminance) / 0.22,
                                  0.35, 0.95),
                detail: "وسيط السطوع منخفض — رفع تعريض مقترح"))
        } else if stats.medianLuminance > 0.62 {
            findings.append(SmartFinding(
                kind: .bright,
                confidence: clamp((stats.medianLuminance - 0.62) / 0.38,
                                  0.35, 0.95),
                detail: "وسيط السطوع عالٍ — خفض تعريض مقترح"))
        }

        // قصّ فعلي لا تخمين
        if stats.highlightClipRatio > 0.02 {
            edit.highlights = -clamp(stats.highlightClipRatio * 900,
                                     15, 70)
            findings.append(SmartFinding(
                kind: .clippedHighlights,
                confidence: clamp(0.5 + stats.highlightClipRatio * 4,
                                  0.5, 0.98),
                detail: "نسبة بكسلات بيضاء مقصوصة فوق الحد"))
        } else {
            edit.highlights = -12
        }
        if stats.shadowClipRatio > 0.08 {
            edit.shadows = clamp(stats.shadowClipRatio * 260, 15, 60)
            findings.append(SmartFinding(
                kind: .clippedShadows,
                confidence: clamp(0.5 + stats.shadowClipRatio * 2,
                                  0.5, 0.95),
                detail: "ظلال مسدودة — رفع ظلال مقترح"))
        } else {
            edit.shadows = stats.medianLuminance < 0.35 ? 28 : 10
        }

        // تباين حسب المدى الديناميكي المقاس
        if stats.dynamicRange < 0.45 {
            edit.contrast = clamp((0.45 - stats.dynamicRange) * 90,
                                  8, 35)
            edit.blacks = -clamp((0.45 - stats.dynamicRange) * 60,
                                 5, 25)
            findings.append(SmartFinding(
                kind: .lowContrast,
                confidence: clamp((0.45 - stats.dynamicRange) / 0.45,
                                  0.35, 0.9),
                detail: "مدى درجات ضيق — تباين مقترح"))
        } else {
            edit.contrast = 10
        }
        edit.whites = stats.percentile95 < 0.8 ? 12 : 0

        // توازن أبيض gray-world بسقوف آمنة
        let g = max(stats.meanGreen, 0.01)
        let warmBias = (stats.meanRed - stats.meanBlue) / g
        edit.temperature = clamp(-warmBias * 1100, -800, 800)
        if abs(warmBias) > 0.28 {
            findings.append(SmartFinding(
                kind: warmBias > 0 ? .warmCast : .coolCast,
                confidence: clamp(abs(warmBias), 0.35, 0.85),
                detail: "متوسط القنوات منحرف — تصحيح حرارة مقترح"))
        }
        let greenBias = (stats.meanGreen
                         - (stats.meanRed + stats.meanBlue) / 2) / g
        edit.tint = clamp(greenBias * 80, -35, 35)
        if greenBias > 0.14 {
            findings.append(SmartFinding(
                kind: .greenCast,
                confidence: clamp(greenBias * 2, 0.35, 0.85),
                detail: "انحراف أخضر — تصحيح صبغة مقترح"))
        }

        // حيوية حسب تشبع مقاس: الباهت يُرفع، المشبع يُترك
        edit.vibrance = stats.meanSaturation < 0.22 ? 24
            : (stats.meanSaturation < 0.35 ? 14 : 5)

        // حدة ووضوح يتناسبان مع الحدة المقاسة: المهزوزة لا
        // تُحدّ بقوة فتتضخم حواف الاهتزاز، بل تنبيه فقط
        let sharp = sharpnessScore(stats.sharpness)
        edit.clarity = clamp(6 + sharp * 16, 6, 22)
        edit.sharpness = clamp(18 + sharp * 42, 18, 60)
        if isBlurry(stats: stats, iso: iso) {
            findings.append(SmartFinding(
                kind: .blurry,
                confidence: blurConfidence(stats: stats, iso: iso),
                detail: "حدة مقاسة منخفضة — راجعها عند 100%"))
        }

        // استقامة أفق Vision بسقف الميل المقصود
        edit.straighten = abs(horizonDegrees) <= 8
            ? clamp(-horizonDegrees, -8, 8) : 0

        // نويز تلقائي دائمًا: ISO بمنحنى المرحلة 05 إن عُرف،
        // وإلا تقدير ضوضاء من تحليل الصورة نفسها — لا صورة
        // بلا نويز تلقائي لمجرد غياب ISO (PNG/مصدّرة).
        if let suggestion = NoiseCurve.suggested(iso: iso)
            ?? noiseEstimate {
            edit = NoiseCurve.applying(suggestion, to: edit)
        }

        // ثقة القرار: إحصاءات كاملة بلا قصّ شديد = ثقة أعلى
        var confidence = 0.85
        confidence -= min(0.25, stats.highlightClipRatio * 1.5)
        confidence -= min(0.2, stats.shadowClipRatio)
        if stats.medianLuminance < 0.08
            || stats.medianLuminance > 0.85 { confidence -= 0.15 }
        return (edit, clamp(confidence, 0.3, 0.95), findings)
    }

    // MARK: - الحدة والاهتزاز

    /// تحويل تباين لابلاسيان الخام لدرجة 0...1 بمنحنى لوغاريتمي.
    /// العتبات معايرة على معاينات مصغرة 256px تقريبًا؛ النويز
    /// عند ISO عالٍ يرفع القيمة كذبًا فيُخفَّض الحكم معه.
    static func sharpnessScore(_ raw: Double) -> Double {
        guard raw > 0 else { return 0 }
        return clamp(log10(raw * 1000 + 1) / 2.2, 0, 1)
    }

    static func isBlurry(stats: SmartImageStats, iso: Int?) -> Bool {
        blurConfidence(stats: stats, iso: iso) >= 0.55
    }

    static func blurConfidence(stats: SmartImageStats,
                               iso: Int?) -> Double {
        var score = sharpnessScore(stats.sharpness)
        // نويز ISO العالي يزوّر الحدة: خصم متدرج من الدرجة
        if let iso, iso > 1600 {
            score -= min(0.18, Double(iso - 1600) / 4800 * 0.18)
        }
        // صورة مظلمة جدًا حدتها غير قابلة للحكم بثقة
        if stats.medianLuminance < 0.06 { return 0.4 }
        return clamp((0.42 - score) / 0.42, 0, 0.95)
    }

    // MARK: - درجة الجودة للترتيب

    /// درجة ترتيب 0...100: حدة وتعريض وقصّ وعيون وحضور موضوع.
    /// للترشيح فقط — لا حذف ولا رفض تلقائي أبدًا.
    static func qualityScore(stats: SmartImageStats, iso: Int?,
                             closedEyeConfidence: Double?,
                             largestPersonArea: Double) -> Double {
        var score = 0.0
        score += sharpnessScore(stats.sharpness) * 42
        let exposureFit = 1 - min(1, abs(stats.medianLuminance - 0.42)
                                  / 0.42)
        score += exposureFit * 24
        score += (1 - min(1, stats.highlightClipRatio * 6)) * 10
        score += (1 - min(1, stats.shadowClipRatio * 3)) * 8
        score += clamp(stats.dynamicRange / 0.8, 0, 1) * 8
        // موضوع واضح الحجم يرفع، وغيابه لا يعاقب بقسوة
        score += clamp(largestPersonArea / 0.25, 0, 1) * 8
        if let closed = closedEyeConfidence, closed > 0.6 {
            score -= (closed - 0.6) * 22
        }
        return clamp(score, 0, 100)
    }

    // MARK: - بصمة إدراكية وتشابه

    /// dHash من شبكة رمادية 9×8: كل بت مقارنة جار أفقي.
    static func dHash(gray9x8 rows: [[Double]]) -> UInt64 {
        guard rows.count == 8, rows.allSatisfy({ $0.count == 9 })
        else { return 0 }
        var hash: UInt64 = 0
        var bit = 0
        for row in rows {
            for x in 0..<8 {
                if row[x] > row[x + 1] { hash |= (1 << UInt64(bit)) }
                bit += 1
            }
        }
        return hash
    }

    static func hammingDistance(_ a: UInt64, _ b: UInt64) -> Int {
        (a ^ b).nonzeroBitCount
    }

    /// تجميع متشابهات بمسافة هامينغ ≤ عتبة (افتراضي 7 من 64،
    /// معايرة على عيّنة RAW الحقيقية: زوج فلاش متشابه بمسافة 7،
    /// ومشهد مختلف بمسافة 8 كان سيُجمع خطأ عند عتبة 10).
    /// مجموعات من عنصرين+، والمراجعة للمصور دائمًا.
    static func similarityGroups<T>(
        _ items: [T], hash: (T) -> UInt64,
        threshold: Int = 7) -> [[T]] {
        var remaining = items.filter { hash($0) != 0 }
        var groups: [[T]] = []
        while let first = remaining.first {
            remaining.removeFirst()
            var group = [first]
            var index = 0
            while index < remaining.count {
                let candidate = remaining[index]
                let close = group.contains {
                    hammingDistance(hash($0), hash(candidate)) <= threshold
                }
                if close {
                    group.append(candidate)
                    remaining.remove(at: index)
                } else {
                    index += 1
                }
            }
            if group.count > 1 { groups.append(group) }
        }
        return groups
    }

    // MARK: - دفعات متتالية وأفضل لقطة

    /// تجميع دفعات: فجوة زمنية قصيرة بين لقطات متتالية زمنيًا.
    /// بلا وقت التقاط لا تجميع — لا نخترع دفعات من ترتيب الاستيراد.
    static func burstGroups<T>(
        _ items: [T], captureDate: (T) -> Date?,
        maxGapSeconds: Double = 1.6) -> [[T]] {
        let dated = items.compactMap { item -> (T, Date)? in
            captureDate(item).map { (item, $0) }
        }.sorted { $0.1 < $1.1 }
        var groups: [[T]] = []
        var current: [(T, Date)] = []
        for entry in dated {
            if let last = current.last,
               entry.1.timeIntervalSince(last.1) > maxGapSeconds {
                if current.count > 1 { groups.append(current.map(\.0)) }
                current = []
            }
            current.append(entry)
        }
        if current.count > 1 { groups.append(current.map(\.0)) }
        return groups
    }

    /// أفضل لقطة في مجموعة بدرجة الجودة، مع فارقها عن التالية
    /// كثقة ترشيح. تعادل تام = ثقة منخفضة صريحة.
    static func bestInGroup<T>(
        _ group: [T], quality: (T) -> Double)
        -> (best: T, confidence: Double)? {
        guard group.count > 1 else { return nil }
        let sorted = group.sorted { quality($0) > quality($1) }
        let gap = quality(sorted[0]) - quality(sorted[1])
        return (sorted[0], clamp(0.45 + gap / 40, 0.45, 0.95))
    }

    // MARK: - قص ذكي يحفظ الموضوع

    /// قص بنسبة هدف يحفظ اتحاد مستطيلات الموضوع (لاعبون) مع
    /// هامش، ويتمدد داخل الإطار لا خارجه. بلا موضوع = nil
    /// صريح، لا قص عشوائي. الكرة لا تُكتشف بنموذج نظامي موثوق
    /// بعد، فيعتمد على الأشخاص والبروز فقط — موثق في README.
    static func smartCrop(subjects: [SmartRect], aspect: Double,
                          imageAspect: Double,
                          padding: Double = 0.12) -> CropSettings? {
        guard !subjects.isEmpty, aspect > 0, imageAspect > 0
        else { return nil }
        var minX = subjects.map(\.x).min() ?? 0
        var minY = subjects.map(\.y).min() ?? 0
        var maxX = subjects.map { $0.x + $0.width }.max() ?? 1
        var maxY = subjects.map { $0.y + $0.height }.max() ?? 1
        let padX = (maxX - minX) * padding
        let padY = (maxY - minY) * padding
        minX -= padX; maxX += padX; minY -= padY; maxY += padY

        // تحويل لفضاء بكسل معياري بعرض الصورة=1 وارتفاعها=1/aspect
        var width = maxX - minX
        var height = maxY - minY
        let neededHeight = width * imageAspect / aspect
        if neededHeight > height {
            let extra = (neededHeight - height) / 2
            minY -= extra; height = neededHeight
        } else {
            let neededWidth = height * aspect / imageAspect
            let extra = (neededWidth - width) / 2
            minX -= extra; width = neededWidth
        }
        // إزاحة داخل الإطار ثم قصّ ما تجاوز
        if minX < 0 { minX = 0 }
        if minY < 0 { minY = 0 }
        width = min(width, 1 - minX)
        height = min(height, 1 - minY)
        guard width > 0.05, height > 0.05 else { return nil }
        var crop = CropSettings()
        crop.x = clamp(minX, 0, 1)
        crop.y = clamp(minY, 0, 1)
        crop.width = clamp(width, 0.05, 1)
        crop.height = clamp(height, 0.05, 1)
        crop.aspectName = "ذكي"
        return crop
    }

    // MARK: - عيون مغلقة من معالم وجه

    /// نسبة فتح عين من نقاط معالمها: ارتفاع/عرض. المفتوحة
    /// عادة فوق 0.22 والمغلقة تحت 0.14؛ بينهما منطقة رمادية.
    static func eyeOpenness(points: [(x: Double, y: Double)]) -> Double? {
        guard points.count >= 4 else { return nil }
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max(),
              maxX > minX else { return nil }
        return (maxY - minY) / (maxX - minX)
    }

    /// ثقة إغلاق من عينين: كلتاهما منخفضتان = ثقة عالية،
    /// واحدة فقط (غمزة/زاوية) = ثقة منخفضة لا تُنبّه.
    static func closedEyeConfidence(leftOpenness: Double?,
                                    rightOpenness: Double?) -> Double? {
        let values = [leftOpenness, rightOpenness].compactMap { $0 }
        guard !values.isEmpty else { return nil }
        let worst = values.max() ?? 1  // الأكثر فتحًا تحكم
        if worst >= 0.22 { return 0.05 }
        if worst <= 0.12 { return values.count == 2 ? 0.9 : 0.55 }
        return clamp((0.22 - worst) / 0.1 * 0.6, 0.1, 0.6)
    }

    static func clamp(_ value: Double, _ low: Double,
                      _ high: Double) -> Double {
        min(high, max(low, value))
    }
}
