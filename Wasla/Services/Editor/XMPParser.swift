import Foundation

/// محلل بريستات XMP من Lightroom/Camera Raw (خصائص وعناصر crs:).
///
/// حدود صادقة:
/// - التحويل تقريبي بطبيعته: محرك وَصلة ليس محرك Adobe، فالقيم
///   نفسها لا تعطي النتيجة البصرية نفسها تمامًا.
/// - Temperature في XMP كلفن مطلق، وEditSettings إزاحة عن 6500،
///   فيُحوَّل بطرح 6500 ثم القصّ لمدى -2000...+2000. بلا مرجع
///   «كما التُقطت» (as-shot) هذا تقريب: بريست 5500K على صورة
///   التُقطت 6500K يبرّدها هنا أكثر مما يفعل في Lightroom.
///   القيم الصغيرة (|القيمة| ≤ 100، منزلق JPEG النسبي في ACR)
///   تُعامل كنسبية وتُضرب في 20 لتصل مدى الإزاحة نفسه.
/// - ما لا مقابل له في EditSettings (منحنيات القنوات المنفصلة،
///   إزالة الانحراف اللوني Defringe، ملفات العدسات، القصّ
///   CropTop/Left/...، مفاتيح PV2010 القديمة...) لا يُخترع له
///   مقابل: يظهر في ignoredKeys ليُعرض على المستخدم كما هو.
/// - قيمة مفتاح معروف لا تُقرأ رقمًا تُعامل كغير مدعومة وتظهر
///   في ignoredKeys بدل إسقاط البريست كله.
/// - ملف بلا أي مفتاح تعديل معروف قابل للتطبيق يرمي خطأ عربيًا.
enum XMPParser {

    struct Result: Equatable, Sendable {
        var edit: EditSettings
        var name: String?
        /// مفاتيح crs: طُبّقت فعلًا، بترتيب اكتشافها في الملف.
        var mappedKeys: [String]
        /// مفاتيح crs: وُجدت ولم تُطبّق (لا مقابل أو قيمة غير مقروءة).
        var ignoredKeys: [String]
        /// تنبيهات تقريب/قصّ تستحق أن يراها المستخدم.
        var warnings: [String] = []
    }

    /// سقف حجم ملف XMP — بريستات Lightroom بضعة كيلوبايتات عادة.
    private static let maxBytes = 5 * 1_048_576

    static func parse(data: Data) throws -> Result {
        guard !data.isEmpty, data.count <= maxBytes else {
            throw WaslaError.importFailed(
                reason: "ملف XMP فارغ أو أكبر من \(maxBytes / 1_048_576) ميجابايت.")
        }
        // منع XXE وتوسيع الكيانات: لا كيانات معرّفة في ملف بريست
        // مشروع، فوجودها سبب رفض لا سبب محاولة فك.
        let head = String(decoding: data.prefix(65_536), as: UTF8.self)
        if head.contains("<!ENTITY") {
            throw WaslaError.importFailed(
                reason: "ملف XMP يحتوي تعريفات كيانات XML، وهي غير مسموحة في بريست.")
        }

        let collector = Collector()
        let parser = XMLParser(data: data)
        parser.delegate = collector
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else {
            let line = parser.lineNumber
            throw WaslaError.importFailed(
                reason: "ملف XMP ليس XML صالحًا (توقف التحليل عند السطر \(line)).")
        }
        return try buildResult(from: collector)
    }

    // MARK: - بناء النتيجة

    private static func buildResult(from collector: Collector) throws -> Result {
        var edit = EditSettings()
        var mapped: [String] = []
        var warnings: [String] = []
        let values = collector.values

        func number(_ key: String) -> Double? {
            guard let raw = values[key] else { return nil }
            let parsed = Double(raw.trimmingCharacters(in: .whitespaces))
            return (parsed?.isFinite == true) ? parsed : nil
        }
        func apply(_ key: String, _ assign: (Double) -> Void) {
            guard let value = number(key) else { return }
            assign(value)
            mapped.append(key)
        }

        // الأساسيات PV2012
        apply("crs:Exposure2012") { edit.exposure = $0 }
        apply("crs:Contrast2012") { edit.contrast = $0 }
        apply("crs:Highlights2012") { edit.highlights = $0 }
        apply("crs:Shadows2012") { edit.shadows = $0 }
        apply("crs:Whites2012") { edit.whites = $0 }
        apply("crs:Blacks2012") { edit.blacks = $0 }
        apply("crs:Vibrance") { edit.vibrance = $0 }
        apply("crs:Saturation") { edit.saturation = $0 }
        apply("crs:Clarity2012") { edit.clarity = $0 }
        apply("crs:Texture") { edit.texture = $0 }
        apply("crs:Dehaze") { edit.dehaze = $0 }
        apply("crs:Tint") { edit.tint = $0 }
        // حدة Lightroom مداها 0...150 ومدانا 0...100 — القصّ لاحقًا.
        apply("crs:Sharpness") { edit.sharpness = $0 }
        apply("crs:LuminanceSmoothing") { edit.noiseReduction = $0 }
        apply("crs:ColorNoiseReduction") { edit.colorNoiseReduction = $0 }
        // تفاصيل نويز واحدة عندنا مقابل اثنتين عندهم: الإضاءة أولى،
        // وتفاصيل اللون تُستخدم فقط إن غابت، وإلا ظهرت في ignoredKeys.
        if number("crs:LuminanceDetail") != nil {
            apply("crs:LuminanceDetail") { edit.noiseDetail = $0 }
        } else {
            apply("crs:ColorNoiseReductionDetail") { edit.noiseDetail = $0 }
        }
        apply("crs:PostCropVignetteAmount") { edit.vignette = $0 }

        // حرارة اللون: كلفن مطلق إلى إزاحة عن 6500 (انظر حدود الملف).
        if let kelvin = number("crs:Temperature") {
            if abs(kelvin) <= 100 {
                edit.temperature = kelvin * 20
                warnings.append("حرارة اللون في الملف نسبية، فحُوّلت تقريبيًا إلى إزاحة كلفن.")
            } else {
                edit.temperature = kelvin - 6500
                warnings.append("حرارة اللون مطلقة (\(String(format: "%.0f", kelvin))K) وحُوّلت إلى إزاحة عن 6500K تقريبيًا.")
            }
            mapped.append("crs:Temperature")
        }

        // الاستقامة: StraightenAngle أولى من CropAngle إن اجتمعا،
        // والآخر يظهر في ignoredKeys. الإشارة كما هي في الملف؛
        // اتجاه الدوران قد يختلف باختلاف مصدر البريست، والمدى
        // عندنا -15...+15 مقابل مدى أوسع عندهم فيُقصّ الفائض.
        if number("crs:StraightenAngle") != nil {
            apply("crs:StraightenAngle") { edit.straighten = $0 }
        } else {
            apply("crs:CropAngle") { edit.straighten = $0 }
        }

        // HSL بثماني قنوات
        let channels: [(xmp: String, name: String)] = [
            ("Red", "red"), ("Orange", "orange"), ("Yellow", "yellow"),
            ("Green", "green"), ("Aqua", "aqua"), ("Blue", "blue"),
            ("Purple", "purple"), ("Magenta", "magenta"),
        ]
        for channel in channels {
            var adjustment = edit.hsl.channel(named: channel.name)
            apply("crs:HueAdjustment\(channel.xmp)") { adjustment.hue = $0 }
            apply("crs:SaturationAdjustment\(channel.xmp)") { adjustment.saturation = $0 }
            apply("crs:LuminanceAdjustment\(channel.xmp)") { adjustment.luminance = $0 }
            edit.hsl.setChannel(adjustment, named: channel.name)
        }

        // التدرج اللوني الحديث، وLegacy Split Toning إن غاب الحديث.
        // Global/Blending لا مقابل لهما فيبقيان في ignoredKeys.
        apply("crs:ColorGradeShadowHue") { edit.grading.shadows.hue = $0 }
        apply("crs:ColorGradeShadowSat") { edit.grading.shadows.strength = $0 }
        apply("crs:ColorGradeMidtoneHue") { edit.grading.midtones.hue = $0 }
        apply("crs:ColorGradeMidtoneSat") { edit.grading.midtones.strength = $0 }
        apply("crs:ColorGradeHighlightHue") { edit.grading.highlights.hue = $0 }
        apply("crs:ColorGradeHighlightSat") { edit.grading.highlights.strength = $0 }
        apply("crs:ColorGradeBalance") { edit.grading.balance = $0 }
        if !mapped.contains(where: { $0.hasPrefix("crs:ColorGrade") }) {
            apply("crs:SplitToningShadowHue") { edit.grading.shadows.hue = $0 }
            apply("crs:SplitToningShadowSaturation") { edit.grading.shadows.strength = $0 }
            apply("crs:SplitToningHighlightHue") { edit.grading.highlights.hue = $0 }
            apply("crs:SplitToningHighlightSaturation") { edit.grading.highlights.strength = $0 }
            apply("crs:SplitToningBalance") { edit.grading.balance = $0 }
        }

        // تصحيح العدسة عند فك RAW إن عرضه النظام
        if let raw = values["crs:LensProfileEnable"]?.lowercased(),
           ["true", "1", "false", "0"].contains(raw) {
            edit.lensCorrection = (raw == "true" || raw == "1")
            mapped.append("crs:LensProfileEnable")
        }

        // منحنى الدرجات PV2012: نقاط «x, y» بمدى 0...255 عندهم
        // و0...1 عندنا. منحنيات القنوات المنفصلة (…Red/Green/Blue)
        // لا مقابل لها فتبقى في ignoredKeys.
        if !collector.curvePointTexts.isEmpty,
           let points = parseCurvePoints(collector.curvePointTexts) {
            edit.curvePoints = points
            mapped.append("crs:ToneCurvePV2012")
        }

        let name = collector.presetName ?? collector.titleName
        if collector.presetName != nil {
            mapped.append("crs:Name")
        } else if collector.titleName != nil {
            mapped.append("dc:title")
        }

        // ترتيب الاكتشاف في الملف، لا ترتيب التطبيق الداخلي.
        let discoveryOrder = Dictionary(
            uniqueKeysWithValues: collector.seenKeys.enumerated().map { ($1, $0) })
        mapped.sort { (discoveryOrder[$0] ?? .max) < (discoveryOrder[$1] ?? .max) }
        let mappedSet = Set(mapped)
        let ignored = collector.seenKeys.filter { !mappedSet.contains($0) }

        // الاسم وحده لا يصنع بريستًا: لا بد من إعداد تعديل واحد على الأقل.
        let editKeys = mapped.filter { $0 != "crs:Name" && $0 != "dc:title" }
        guard !editKeys.isEmpty else {
            throw WaslaError.importFailed(
                reason: "لا يحتوي ملف XMP على أي إعداد تعديل معروف من Lightroom يمكن تطبيقه في وَصلة.")
        }

        let clamped = PresetStore.clamp(edit)
        if clamped != edit {
            warnings.append("قُصّت بعض القيم إلى مديات وَصلة الأضيق من مديات Lightroom.")
        }
        return Result(edit: clamped, name: name,
                      mappedKeys: mapped, ignoredKeys: ignored,
                      warnings: warnings)
    }

    /// نقاط منحنى «x, y» (0...255) إلى CurvePoint (0...1) مرتبة
    /// بـx بلا تكرار. أي نقطة غير مقروءة أو أقل من نقطتين يعني
    /// رفض المنحنى كله (يظهر في ignoredKeys) لا تطبيق نصفه.
    private static func parseCurvePoints(_ texts: [String]) -> [CurvePoint]? {
        var points: [CurvePoint] = []
        for text in texts {
            let parts = text.split(separator: ",")
            guard parts.count == 2,
                  let x = Double(parts[0].trimmingCharacters(in: .whitespaces)),
                  let y = Double(parts[1].trimmingCharacters(in: .whitespaces)),
                  x.isFinite, y.isFinite,
                  (0...255).contains(x), (0...255).contains(y) else {
                return nil
            }
            points.append(CurvePoint(x: x / 255, y: y / 255))
        }
        points.sort { $0.x < $1.x }
        var deduped: [CurvePoint] = []
        for point in points where deduped.last?.x != point.x {
            deduped.append(point)
        }
        return deduped.count >= 2 ? deduped : nil
    }

    // MARK: - جمع XML

    /// جامع XML آمن: بلا حل كيانات خارجية (يُضبط على XMLParser)،
    /// يجمع خصائص وعناصر crs: ونقاط المنحنى والاسم من قوائم rdf.
    /// عند تكرار مفتاح، آخر قيمة في الملف هي المعتمدة.
    private final class Collector: NSObject, XMLParserDelegate {
        /// قيم مفاتيح crs: (خاصية أو نص عنصر)، بمفتاح كامل بالبادئة.
        var values: [String: String] = [:]
        /// مفاتيح crs: وdc:title بترتيب أول ظهور، بلا تكرار.
        var seenKeys: [String] = []
        var curvePointTexts: [String] = []
        var presetName: String?
        var titleName: String?

        private var stack: [(name: String, text: String)] = []

        /// نقاط منحنى كنص واحد «0, 0 128, 140...»: تُستخرج الأرقام
        /// وتُزاوج؛ عدد فردي يبقى نصًا خامًا فيفشل تحليل المنحنى
        /// كله ويظهر المفتاح في ignoredKeys بدل تطبيق نصف منحنى.
        private func appendCurveText(_ text: String) {
            let numbers = text.split(whereSeparator: {
                !($0.isNumber || $0 == "." || $0 == "-")
            }).map(String.init)
            if numbers.count >= 4, numbers.count % 2 == 0 {
                for index in stride(from: 0, to: numbers.count, by: 2) {
                    curvePointTexts.append("\(numbers[index]), \(numbers[index + 1])")
                }
            } else {
                curvePointTexts.append(text)
            }
        }

        private func noteSeen(_ key: String) {
            if !seenKeys.contains(key) { seenKeys.append(key) }
        }

        /// توحيد المفتاح: بلا بادئة يُعامل كـcrs: إن كان من المعروفة
        /// (بعض الأدوات تكتب الخصائص عارية)، وغير crs:/dc:title يُهمل
        /// حتى لا تغرق ignoredKeys بمفاتيح بنيوية (rdf/xmp/...).
        private func normalizedKey(_ raw: String) -> String? {
            if raw.hasPrefix("crs:") || raw == "dc:title" { return raw }
            if !raw.contains(":"), XMPParser.knownBareKeys.contains(raw) {
                return "crs:\(raw)"
            }
            return nil
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?,
                    attributes attributeDict: [String: String]) {
            stack.append((name: elementName, text: ""))
            if let key = normalizedKey(elementName) {
                noteSeen(key)
            }
            for (attribute, value) in attributeDict {
                guard let key = normalizedKey(attribute) else { continue }
                noteSeen(key)
                if key == "crs:ToneCurvePV2012" {
                    appendCurveText(value)
                } else {
                    values[key] = value
                }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard !stack.isEmpty else { return }
            stack[stack.count - 1].text += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?) {
            guard let finished = stack.popLast() else { return }
            let text = finished.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let ancestors = stack.map(\.name)

            if elementName == "rdf:li", !text.isEmpty {
                // عناصر قائمة: منحنى أو اسم، بحسب العنصر الحاوي.
                if ancestors.contains("crs:ToneCurvePV2012") {
                    noteSeen("crs:ToneCurvePV2012")
                    curvePointTexts.append(text)
                } else if ancestors.contains("crs:Name") {
                    noteSeen("crs:Name")
                    if presetName == nil { presetName = text }
                } else if ancestors.contains("dc:title") {
                    noteSeen("dc:title")
                    if titleName == nil { titleName = text }
                }
                return
            }

            guard !text.isEmpty, let key = normalizedKey(elementName) else {
                return
            }
            switch key {
            case "crs:Name":
                if presetName == nil { presetName = text }
            case "dc:title":
                if titleName == nil { titleName = text }
            case "crs:ToneCurvePV2012":
                // صيغة نادرة: نقاط كنص عنصر واحد، لا قائمة rdf:li.
                noteSeen(key)
                appendCurveText(text)
            default:
                values[key] = text
            }
        }
    }

    /// مفاتيح معروفة بلا بادئة، لتوحيد الخصائص العارية إلى crs:.
    private static let knownBareKeys: Set<String> = {
        var keys: Set<String> = [
            "Exposure2012", "Contrast2012", "Highlights2012", "Shadows2012",
            "Whites2012", "Blacks2012", "Temperature", "Tint", "Vibrance",
            "Saturation", "Clarity2012", "Texture", "Dehaze", "Sharpness",
            "LuminanceSmoothing", "LuminanceDetail", "ColorNoiseReduction",
            "ColorNoiseReductionDetail", "StraightenAngle", "CropAngle",
            "PostCropVignetteAmount", "LensProfileEnable", "Name",
            "ToneCurvePV2012",
            "ColorGradeShadowHue", "ColorGradeShadowSat",
            "ColorGradeMidtoneHue", "ColorGradeMidtoneSat",
            "ColorGradeHighlightHue", "ColorGradeHighlightSat",
            "ColorGradeBalance",
            "SplitToningShadowHue", "SplitToningShadowSaturation",
            "SplitToningHighlightHue", "SplitToningHighlightSaturation",
            "SplitToningBalance",
        ]
        for channel in ["Red", "Orange", "Yellow", "Green",
                        "Aqua", "Blue", "Purple", "Magenta"] {
            keys.insert("HueAdjustment\(channel)")
            keys.insert("SaturationAdjustment\(channel)")
            keys.insert("LuminanceAdjustment\(channel)")
        }
        return keys
    }()
}
