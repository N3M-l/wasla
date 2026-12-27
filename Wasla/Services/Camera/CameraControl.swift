import Foundation

/// تحكم الكاميرا — المرحلة 09.
///
/// صدق الحالة: لا تحكم يظهر إلا إذا أعلنته الكاميرا المتصلة نفسها
/// في DeviceInfo (عملية/خاصية مدعومة) أو في قوائم قيمها المتاحة
/// (Canon AvailList). القيم القابلة للاختيار هي ما أعلنته الكاميرا
/// فقط، وتُرسل خامًا كما جاءت. أكواد الماركات من جداول PTP
/// المنشورة (libgphoto2 ومراجع أكواد PTP)، وكلها «يحتاج اختبار
/// جهاز» حتى تنجح على جسم فعلي: R3 وR6 و1D X Mark II و5D Mark IV
/// أولًا. الفوتوبوث مؤجل بقرار المستخدم ولا يُستثمر فيه هنا.

// MARK: - أنواع التحكم

enum CameraControlKind: String, CaseIterable, Identifiable, Sendable {
    case iso
    case shutter
    case aperture
    case whiteBalance
    case exposureBias
    case focusMode

    var id: String { rawValue }

    var arabicName: String {
        switch self {
        case .iso: return "ISO"
        case .shutter: return "الغالق"
        case .aperture: return "الفتحة"
        case .whiteBalance: return "توازن الأبيض"
        case .exposureBias: return "تعويض التعريض"
        case .focusMode: return "وضع التركيز"
        }
    }

    var icon: String {
        switch self {
        case .iso: return "camera.aperture"
        case .shutter: return "timer"
        case .aperture: return "circle.dotted"
        case .whiteBalance: return "thermometer.sun"
        case .exposureBias: return "plusminus.circle"
        case .focusMode: return "scope"
        }
    }
}

/// خيار قيمة واحد كما أعلنته الكاميرا. raw يُرسل كما هو.
struct CameraControlOption: Identifiable, Equatable, Sendable {
    var raw: Int64
    var label: String
    var id: Int64 { raw }
}

/// حالة تحكم واحد على الكاميرا المتصلة.
struct CameraControlState: Identifiable, Equatable, Sendable {
    var kind: CameraControlKind
    /// كود خاصية PTP الذي جاءت منه الحالة (قياسي أو ماركة).
    var propertyCode: UInt16
    var currentRaw: Int64?
    var options: [CameraControlOption]
    var isWritable: Bool
    /// مصدر الحالة: خاصية قياسية أم قائمة Canon المتاحة.
    var source: Source

    enum Source: String, Sendable {
        case standardProperty
        case canonEventList
    }

    var id: String { kind.rawValue }

    var currentLabel: String? {
        guard let currentRaw else { return nil }
        return options.first { $0.raw == currentRaw }?.label
            ?? CameraControlFormatting.label(kind: kind, raw: currentRaw,
                                               source: source)
    }

    /// لا اختيار إلا من قائمة أعلنتها الكاميرا وبخاصية قابلة للكتابة.
    var canChoose: Bool { isWritable && options.count > 1 }
}

// MARK: - أكواد العمليات والخصائص

/// عمليات تحكم: قياسية وأكواد ماركات منشورة. لا تُرسل عملية إلا
/// إن أعلنتها الكاميرا في operationsSupported.
enum CameraControlOpcode {
    // قياسي
    static let initiateCapture: UInt16 = 0x100E
    static let getDevicePropDesc: UInt16 = 0x1014
    static let getDevicePropValue: UInt16 = 0x1015
    static let setDevicePropValue: UInt16 = 0x1016
    // Canon EOS
    static let canonSetPropValue: UInt16 = 0x9110
    static let canonSetRemoteMode: UInt16 = 0x9114
    static let canonSetEventMode: UInt16 = 0x9115
    static let canonGetEvent: UInt16 = 0x9116
    static let canonRemoteRelease: UInt16 = 0x910F
    static let canonRemoteReleaseOn: UInt16 = 0x9128
    static let canonRemoteReleaseOff: UInt16 = 0x9129
    static let canonInitiateViewfinder: UInt16 = 0x9151
    static let canonTerminateViewfinder: UInt16 = 0x9152
    static let canonGetViewfinderData: UInt16 = 0x9153
    // Nikon
    static let nikonAfDrive: UInt16 = 0x90C1
    static let nikonDeviceReady: UInt16 = 0x90C8
    static let nikonStartLiveView: UInt16 = 0x9201
    static let nikonEndLiveView: UInt16 = 0x9202
    static let nikonGetLiveViewImg: UInt16 = 0x9203
    static let nikonCaptureRecInMedia: UInt16 = 0x9207
    static let nikonGetLiveViewImageEx: UInt16 = 0x9428
}

/// خصائص قياسية (ISO 15740) وخصائص Canon EOS.
enum CameraControlProperty {
    static let standard: [CameraControlKind: UInt16] = [
        .whiteBalance: 0x5005,
        .aperture: 0x5007,
        .focusMode: 0x500A,
        .shutter: 0x500D,
        .iso: 0x500F,
        .exposureBias: 0x5010,
    ]
    static let canon: [CameraControlKind: UInt16] = [
        .aperture: 0xD101,
        .shutter: 0xD102,
        .iso: 0xD103,
        .exposureBias: 0xD104,
        .whiteBalance: 0xD10A,
    ]
    /// Nikon: غالق دقيق ببسط/مقام في كلمة واحدة.
    static let nikonShutter: UInt16 = 0xD100
}

// MARK: - اشتقاق القدرات من إعلان الكاميرا

enum CameraControlCapabilities {
    /// قدرات تحكم مشتقة مما أعلنته الكاميرا فقط.
    static func derive(deviceInfo: PTPDeviceInfo) -> CameraCapabilities {
        var caps = deviceInfo.capabilities
        let ops = Set(deviceInfo.operationsSupported)
        let props = Set(deviceInfo.devicePropertiesSupported)
        let brand = deviceInfo.brandID

        // التقاط عن بعد
        if ops.contains(CameraControlOpcode.initiateCapture)
            || (brand == "canon"
                && (ops.contains(CameraControlOpcode.canonRemoteReleaseOn)
                    || ops.contains(CameraControlOpcode.canonRemoteRelease)))
            || (brand == "nikon"
                && ops.contains(CameraControlOpcode.nikonCaptureRecInMedia)) {
            caps.insert(.remoteCapture)
        }
        // بث مباشر: Canon EOS أو Nikon فقط بهذا التنفيذ؛
        // Sony SDIO وFujifilm لهما بروتوكولات بث خاصة غير منفذة هنا
        // فلا تُعلن القدرة لهما ولو أعلنتا أكوادًا مشابهة.
        if brand == "canon",
           ops.contains(CameraControlOpcode.canonGetViewfinderData) {
            caps.insert(.liveView)
        }
        if brand == "nikon",
           ops.contains(CameraControlOpcode.nikonStartLiveView),
           ops.contains(CameraControlOpcode.nikonGetLiveViewImageEx)
               || ops.contains(CameraControlOpcode.nikonGetLiveViewImg) {
            caps.insert(.liveView)
        }
        // إعدادات تعريض: خاصية قياسية معلنة مع عملية قراءة/كتابة،
        // أو خصائص Canon مع عملية كتابتها الخاصة.
        let standardExposure: [UInt16] = [
            CameraControlProperty.standard[.iso]!,
            CameraControlProperty.standard[.shutter]!,
            CameraControlProperty.standard[.aperture]!,
            CameraControlProperty.standard[.whiteBalance]!,
            CameraControlProperty.standard[.exposureBias]!,
        ]
        if ops.contains(CameraControlOpcode.getDevicePropDesc),
           standardExposure.contains(where: { props.contains($0) }) {
            caps.insert(.exposureSettings)
        }
        if brand == "canon",
           ops.contains(CameraControlOpcode.canonSetPropValue),
           ops.contains(CameraControlOpcode.canonGetEvent) {
            caps.insert(.exposureSettings)
        }
        // تركيز: وضع تركيز قياسي، أو نصف ضغطة Canon، أو AfDrive Nikon
        if props.contains(CameraControlProperty.standard[.focusMode]!)
            || (brand == "canon"
                && ops.contains(CameraControlOpcode.canonRemoteReleaseOn))
            || (brand == "nikon"
                && ops.contains(CameraControlOpcode.nikonAfDrive)) {
            caps.insert(.focusControl)
        }
        return caps
    }
}

// MARK: - وصف خاصية قياسية (DevicePropDesc)

/// قيمة PTP عددية مفكوكة بحسب كود نوع البيانات.
enum PTPValue {
    /// أحجام أنواع البيانات العددية القياسية؛ nil لغير العددية.
    static func byteSize(ofDataType dataType: UInt16) -> Int? {
        switch dataType {
        case 1, 2: return 1          // INT8 / UINT8
        case 3, 4: return 2          // INT16 / UINT16
        case 5, 6: return 4          // INT32 / UINT32
        case 7, 8: return 8          // INT64 / UINT64
        default: return nil
        }
    }

    static func isSigned(_ dataType: UInt16) -> Bool {
        [1, 3, 5, 7].contains(dataType)
    }

    /// قراءة قيمة عددية واحدة من مقدمة البيانات.
    static func decode(_ data: Data, dataType: UInt16) -> Int64? {
        guard let size = byteSize(ofDataType: dataType),
              data.count >= size else { return nil }
        var value: UInt64 = 0
        for index in 0..<size {
            value |= UInt64(data[index]) << (8 * index)
        }
        if isSigned(dataType) {
            // تمديد إشارة بحسب الحجم
            let shift = 64 - size * 8
            return Int64(bitPattern: value << shift) >> shift
        }
        return Int64(bitPattern: value)
    }

    /// ترميز قيمة للإرسال بحسب نوع البيانات المعلن.
    static func encode(_ value: Int64, dataType: UInt16) -> Data? {
        guard let size = byteSize(ofDataType: dataType) else { return nil }
        var out = Data()
        let bits = UInt64(bitPattern: value)
        for index in 0..<size {
            out.append(UInt8((bits >> (8 * index)) & 0xFF))
        }
        return out
    }
}

/// مجموعة وصف خاصية الجهاز القياسية كما ترسلها الكاميرا.
struct PTPDevicePropDesc: Equatable, Sendable {
    var propertyCode: UInt16
    var dataType: UInt16
    var isWritable: Bool
    var defaultRaw: Int64?
    var currentRaw: Int64?
    /// قيم تعدادية أعلنتها الكاميرا (formFlag = 2).
    var enumeration: [Int64] = []
    /// نطاق معلن (formFlag = 1): أدنى/أعلى/خطوة.
    var range: (min: Int64, max: Int64, step: Int64)?

    static func == (lhs: PTPDevicePropDesc, rhs: PTPDevicePropDesc) -> Bool {
        lhs.propertyCode == rhs.propertyCode && lhs.dataType == rhs.dataType
            && lhs.isWritable == rhs.isWritable
            && lhs.defaultRaw == rhs.defaultRaw
            && lhs.currentRaw == rhs.currentRaw
            && lhs.enumeration == rhs.enumeration
            && lhs.range?.min == rhs.range?.min
            && lhs.range?.max == rhs.range?.max
            && lhs.range?.step == rhs.range?.step
    }

    static func parse(_ data: Data) throws -> PTPDevicePropDesc {
        var reader = PTPReader(data: data)
        let code = try reader.u16()
        let dataType = try reader.u16()
        let getSet = try reader.u8()
        guard let size = PTPValue.byteSize(ofDataType: dataType) else {
            throw CameraEngineError.protocolError(
                "نوع بيانات خاصية غير عددي: \(dataType)")
        }
        func readValue() throws -> Int64 {
            let bytes = try reader.bytes(size)
            guard let value = PTPValue.decode(Data(bytes), dataType: dataType)
            else {
                throw CameraEngineError.protocolError("قيمة خاصية ناقصة")
            }
            return value
        }
        let defaultRaw = try readValue()
        let currentRaw = try readValue()
        let formFlag = try reader.u8()
        var desc = PTPDevicePropDesc(
            propertyCode: code, dataType: dataType,
            isWritable: getSet == 1,
            defaultRaw: defaultRaw, currentRaw: currentRaw)
        switch formFlag {
        case 1: // نطاق
            let min = try readValue()
            let max = try readValue()
            let step = try readValue()
            desc.range = (min, max, step)
        case 2: // تعداد
            let count = try reader.u16()
            guard count <= 4096 else {
                throw CameraEngineError.protocolError(
                    "قائمة قيم خاصية ضخمة غير معقولة: \(count)")
            }
            for _ in 0..<count {
                desc.enumeration.append(try readValue())
            }
        default:
            break // بلا شكل: قيمة حالية فقط، لا خيارات مخترعة
        }
        return desc
    }

    /// خيارات قابلة للعرض: التعداد كما هو، أو خطوات النطاق بحد معقول.
    var optionRaws: [Int64] {
        if !enumeration.isEmpty { return enumeration }
        guard let range, range.step > 0, range.max >= range.min else {
            return []
        }
        var values: [Int64] = []
        var value = range.min
        while value <= range.max, values.count < 256 {
            values.append(value)
            value += range.step
        }
        return values
    }
}

// MARK: - أحداث Canon EOS (قيم وقوائم متاحة)

/// سجل حدث Canon واحد من GetEvent (0x9116).
struct CanonEventRecord: Equatable, Sendable {
    var eventCode: UInt32
    var propertyCode: UInt32?
    var valueRaw: Int64?
    var allowedRaws: [Int64] = []
    var objectHandle: UInt32?
}

enum CanonEventParser {
    static let propValueChanged: UInt32 = 0xC189
    static let availListChanged: UInt32 = 0xC18A
    static let objectAddedEx: UInt32 = 0xC181
    static let infoCheckComplete: UInt32 = 0xC1A4

    /// فك سجلات GetEvent: كل سجل طول UInt32 ثم كود حدث UInt32 ثم حمولة،
    /// وينتهي بصفر أو بنهاية البيانات. سجل تالف يوقف الفك دون انهيار.
    static func parse(_ data: Data) -> [CanonEventRecord] {
        var records: [CanonEventRecord] = []
        var offset = 0
        while offset + 8 <= data.count, records.count < 4096 {
            func u32(at position: Int) -> UInt32 {
                UInt32(data[position]) | (UInt32(data[position + 1]) << 8)
                    | (UInt32(data[position + 2]) << 16)
                    | (UInt32(data[position + 3]) << 24)
            }
            let length = Int(u32(at: offset))
            if length == 0 { break }
            guard length >= 8, offset + length <= data.count else { break }
            let code = u32(at: offset + 4)
            let body = data.subdata(in: (offset + 8)..<(offset + length))
            var record = CanonEventRecord(eventCode: code)
            switch code {
            case propValueChanged:
                if body.count >= 4 {
                    record.propertyCode = u32(at: offset + 8)
                    let valueData = body.subdata(in: 4..<body.count)
                    // قيمة Canon بحجم متغير؛ تُقرأ كعدد little-endian
                    record.valueRaw = decodeVariable(valueData)
                }
            case availListChanged:
                // خاصية، نوع قائمة، عدد، ثم قيم UInt32 غالبًا
                if body.count >= 12 {
                    record.propertyCode = u32(at: offset + 8)
                    let count = Int(u32(at: offset + 16))
                    var cursor = 12
                    for _ in 0..<min(count, 512) {
                        guard cursor + 4 <= body.count else { break }
                        let raw = UInt32(body[cursor])
                            | (UInt32(body[cursor + 1]) << 8)
                            | (UInt32(body[cursor + 2]) << 16)
                            | (UInt32(body[cursor + 3]) << 24)
                        record.allowedRaws.append(Int64(Int32(bitPattern: raw)))
                        cursor += 4
                    }
                }
            case objectAddedEx:
                if body.count >= 4 {
                    record.objectHandle = u32(at: offset + 8)
                }
            default:
                break
            }
            records.append(record)
            offset += length
        }
        return records
    }

    static func decodeVariable(_ data: Data) -> Int64? {
        guard !data.isEmpty, data.count <= 8 else { return nil }
        var value: UInt64 = 0
        for index in 0..<data.count {
            value |= UInt64(data[index]) << (8 * index)
        }
        return Int64(bitPattern: value)
    }

    /// مجموعة بيانات كتابة خاصية Canon لـ SetDevicePropValueEx:
    /// طول كلي ثم كود خاصية ثم قيمة UInt32.
    static func setPropDataset(propertyCode: UInt16, raw: Int64) -> Data {
        var out = Data()
        out.appendLE(UInt32(12))
        out.appendLE(UInt32(propertyCode))
        out.appendLE(UInt32(bitPattern: Int32(truncatingIfNeeded: raw)))
        return out
    }
}

// MARK: - إطار بث مباشر

enum LiveViewFrameExtractor {
    /// استخراج JPEG من حمولة بث: Canon يرسل مقاطع بطول ونوع، وNikon
    /// ترويسة معلومات ثم JPEG. المسح عن بداية/نهاية JPEG يعمل
    /// للحالتين دون افتراض تخطيط ترويسة بعينه، ويتحقق من العلامتين.
    static func extractJPEG(from data: Data) -> Data? {
        guard data.count >= 4 else { return nil }
        var start: Int?
        var index = 0
        while index + 1 < data.count {
            if data[index] == 0xFF, data[index + 1] == 0xD8 {
                start = index
                break
            }
            index += 1
        }
        guard let start else { return nil }
        var end = data.count - 2
        while end > start {
            if data[end] == 0xFF, data[end + 1] == 0xD9 {
                return data.subdata(in: start..<(end + 2))
            }
            end -= 1
        }
        return nil
    }
}

// MARK: - تنسيق قيم للعرض

enum CameraControlFormatting {
    static func label(kind: CameraControlKind, raw: Int64,
                      source: CameraControlState.Source) -> String {
        if source == .canonEventList {
            // قيم Canon رموز خاصة بالشركة؛ لا جدول تحويل موثقًا هنا
            // فتُعرض كرمز كاميرا صريح بدل اسم مخترع.
            return "رمز \(String(raw, radix: 16, uppercase: true))"
        }
        switch kind {
        case .iso:
            return raw > 0 ? "ISO \(raw)" : "ISO تلقائي"
        case .aperture:
            // خاصية قياسية: رقم الفتحة × 100
            let f = Double(raw) / 100
            return f > 0 ? String(format: "f/%.1f", f) : "فتحة تلقائية"
        case .shutter:
            return shutterLabel(raw: raw)
        case .exposureBias:
            // قياسي: أجزاء من ألف EV
            let ev = Double(raw) / 1000
            return String(format: "%+.1f EV", ev)
        case .whiteBalance:
            return whiteBalanceLabel(raw: raw)
        case .focusMode:
            return focusModeLabel(raw: raw)
        }
    }

    /// غالق قياسي: زمن التعريض بوحدات 1/100000 ثانية في تعدادات
    /// الأجسام المعلنة (2500 = 0.025 ثانية). القيمة تُرسل خامًا
    /// كما أعلنتها الكاميرا، والتسمية تقريبية للعرض.
    static func shutterLabel(raw: Int64) -> String {
        guard raw > 0 else { return "غالق تلقائي" }
        let seconds = Double(raw) / 100_000
        if seconds >= 1 {
            return String(format: "%.1f\"", seconds)
        }
        let denominator = Int((1 / seconds).rounded())
        return "1/\(max(denominator, 1))"
    }

    static func whiteBalanceLabel(raw: Int64) -> String {
        switch raw {
        case 1: return "مخصص"
        case 2: return "تلقائي"
        case 3: return "متوهج"
        case 4: return "نهاري"
        case 5: return "فلورسنت"
        case 6: return "تنجستن"
        case 7: return "فلاش"
        case 8: return "غائم"
        case 9: return "ظل"
        default: return "أبيض \(raw)"
        }
    }

    static func focusModeLabel(raw: Int64) -> String {
        switch raw {
        case 1: return "يدوي"
        case 2: return "تلقائي"
        case 3: return "تلقائي ماكرو"
        default: return "تركيز \(raw)"
        }
    }
}

// MARK: - مؤقت ذاتي (منطق نقي)

/// عد تنازلي قبل الالتقاط: حالة قابلة للاختبار دون مؤقتات حقيقية.
struct SelfTimerState: Equatable, Sendable {
    var totalSeconds: Int = 0
    private(set) var remainingSeconds: Int = 0
    private(set) var isRunning = false

    static let choices = [0, 2, 5, 10]

    mutating func start(seconds: Int) {
        totalSeconds = max(seconds, 0)
        remainingSeconds = totalSeconds
        isRunning = totalSeconds > 0
    }

    /// نبضة ثانية واحدة؛ تعيد true عند لحظة الالتقاط.
    mutating func tick() -> Bool {
        guard isRunning else { return false }
        remainingSeconds -= 1
        if remainingSeconds <= 0 {
            remainingSeconds = 0
            isRunning = false
            return true
        }
        return false
    }

    mutating func cancel() {
        isRunning = false
        remainingSeconds = 0
    }
}

// MARK: - ملفات جديدة بعد الالتقاط

enum CaptureDiff {
    /// مقابض/معرّفات ظهرت بعد الالتقاط ولم تكن قبله، بترتيب ظهورها.
    static func newFileIDs(before: [String], after: [String]) -> [String] {
        let known = Set(before)
        var seen = Set<String>()
        return after.filter { !known.contains($0) && seen.insert($0).inserted }
    }
}
