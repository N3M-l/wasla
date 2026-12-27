import Foundation

/// ترميز وفك PTP (ISO 15740) وPTP/IP (CIPA DC-005) — منطق نقي بلا شبكة،
/// قابل للاختبار بحزم مصنوعة يدويًا. كل الأعداد little-endian.
///
/// صدق: صحة الترميز هنا لا تعني أن كاميرا بعينها ستقبل الجلسة؛
/// بعض الأجسام تطلب اقترانًا خاصًا بالشركة فوق PTP/IP القياسي،
/// وذلك لا يُحسم إلا باختبار جهاز فعلي لكل موديل.

enum PTPIPPacketType: UInt32 {
    case initCommandRequest = 1
    case initCommandAck = 2
    case initEventRequest = 3
    case initEventAck = 4
    case initFail = 5
    case operationRequest = 6
    case operationResponse = 7
    case event = 8
    case startData = 9
    case data = 10
    case cancel = 11
    case endData = 12
    case probeRequest = 13
    case probeResponse = 14
}

/// عمليات PTP القياسية التي يستخدمها المحرك. لا عملية حذف أبدًا:
/// أصول الكاميرا لا تُمس من وَصلة.
enum PTPOperation: UInt16 {
    case getDeviceInfo = 0x1001
    case openSession = 0x1002
    case closeSession = 0x1003
    case getStorageIDs = 0x1004
    case getStorageInfo = 0x1005
    case getNumObjects = 0x1006
    case getObjectHandles = 0x1007
    case getObjectInfo = 0x1008
    case getObject = 0x1009
    case getThumb = 0x100A
    case initiateCapture = 0x100E
    case getDevicePropDesc = 0x1014
    case getDevicePropValue = 0x1015
    case setDevicePropValue = 0x1016
}

/// رموز رد PTP القياسية ذات الصلة.
enum PTPResponseCode: UInt16 {
    case ok = 0x2001
    case generalError = 0x2002
    case sessionNotOpen = 0x2003
    case invalidTransactionID = 0x2004
    case operationNotSupported = 0x2005
    case parameterNotSupported = 0x2006
    case incompleteTransfer = 0x2007
    case invalidStorageID = 0x2008
    case invalidObjectHandle = 0x2009
    case devicePropNotSupported = 0x200A
    case invalidObjectFormatCode = 0x200B
    case storeFull = 0x200C
    case objectWriteProtected = 0x200D
    case storeReadOnly = 0x200E
    case accessDenied = 0x200F
    case noThumbnailPresent = 0x2010
    case deviceBusy = 0x2019
    case invalidParameter = 0x201D
    case sessionAlreadyOpen = 0x201E
    case transactionCancelled = 0x201F

    var arabicDescription: String {
        switch self {
        case .ok: return "تم"
        case .sessionNotOpen: return "جلسة PTP غير مفتوحة"
        case .operationNotSupported: return "العملية غير مدعومة من الكاميرا"
        case .deviceBusy: return "الكاميرا مشغولة"
        case .accessDenied: return "رفضت الكاميرا الوصول"
        case .invalidObjectHandle: return "مقبض ملف غير صالح — حدّث قائمة البطاقة"
        case .invalidStorageID: return "وحدة تخزين غير صالحة"
        case .sessionAlreadyOpen: return "الجلسة مفتوحة أصلًا"
        case .transactionCancelled: return "أُلغيت العملية من الكاميرا"
        default: return "رمز رد PTP ‏0x\(String(rawValue, radix: 16, uppercase: true))"
        }
    }
}

/// خاصية جهاز PTP القياسية لمستوى البطارية (نسبة 0...100 غالبًا).
let ptpBatteryLevelProperty: UInt16 = 0x5001

/// حزمة PTP/IP مفكوكة: نوع + حمولة.
struct PTPIPPacket: Equatable, Sendable {
    var type: PTPIPPacketType
    var payload: Data

    /// الترميز: طول كلي UInt32 ثم نوع UInt32 ثم الحمولة.
    func encoded() -> Data {
        var out = Data()
        out.appendLE(UInt32(8 + payload.count))
        out.appendLE(type.rawValue)
        out.append(payload)
        return out
    }

    /// فك حزمة واحدة من مقدمة بيانات؛ يعيد الحزمة وعدد البايتات المستهلكة،
    /// أو nil إن كانت البيانات ناقصة بعد (ننتظر المزيد من الشبكة).
    static func decode(from data: Data) throws -> (packet: PTPIPPacket, consumed: Int)? {
        guard data.count >= 8 else { return nil }
        var reader = PTPReader(data: data)
        let length = try reader.u32()
        let rawType = try reader.u32()
        guard length >= 8, length <= 64 * 1024 * 1024 else {
            throw CameraEngineError.protocolError("طول حزمة PTP/IP غير معقول: \(length)")
        }
        guard data.count >= Int(length) else { return nil }
        guard let type = PTPIPPacketType(rawValue: rawType) else {
            throw CameraEngineError.protocolError("نوع حزمة PTP/IP مجهول: \(rawType)")
        }
        let payload = data.subdata(in: 8..<Int(length))
        return (PTPIPPacket(type: type, payload: payload), Int(length))
    }
}

enum PTPIPHandshake {
    /// طلب بدء قناة الأوامر: GUID ‏16 بايت + اسم ودود UTF-16LE منتهٍ بصفر
    /// + نسخة بروتوكول UInt32 ‏(1.0 = 0x00010000).
    static func initCommandRequest(guid: [UInt8], friendlyName: String) -> PTPIPPacket {
        var payload = Data(guid.prefix(16))
        while payload.count < 16 { payload.append(0) }
        payload.appendUTF16LE(friendlyName, nullTerminated: true)
        payload.appendLE(UInt32(0x0001_0000))
        return PTPIPPacket(type: .initCommandRequest, payload: payload)
    }

    struct InitAck: Equatable, Sendable {
        var connectionNumber: UInt32
        var guid: [UInt8]
        var friendlyName: String
        var protocolVersion: UInt32
    }

    static func parseInitCommandAck(_ payload: Data) throws -> InitAck {
        var reader = PTPReader(data: payload)
        let connectionNumber = try reader.u32()
        let guid = try reader.bytes(16)
        let name = try reader.utf16NullTerminated()
        let version = reader.remaining >= 4 ? try reader.u32() : 0
        return InitAck(connectionNumber: connectionNumber, guid: guid,
                       friendlyName: name, protocolVersion: version)
    }

    static func initEventRequest(connectionNumber: UInt32) -> PTPIPPacket {
        var payload = Data()
        payload.appendLE(connectionNumber)
        return PTPIPPacket(type: .initEventRequest, payload: payload)
    }

    /// سبب رفض بدء الجلسة إن أرسلته الكاميرا (InitFail: رمز UInt32).
    static func parseInitFail(_ payload: Data) -> UInt32? {
        var reader = PTPReader(data: payload)
        return try? reader.u32()
    }
}

/// مرحلة بيانات PTP/IP كما في المواصفة: 1 = لا بيانات أو بيانات
/// داخلة من الكاميرا، 2 = بيانات خارجة إلى الكاميرا، 3 = مجهولة.
/// (المرحلة 09 صححت قيمة سابقة كانت ترسل 2 للبيانات الداخلة.)
enum PTPDataPhase: UInt32, Sendable {
    case noDataOrDataIn = 1
    case dataOut = 2
    case unknown = 3
}

/// طلب عملية PTP داخل حزمة OperationRequest:
/// مرحلة بيانات UInt32 + كود عملية UInt16 + معرّف معاملة UInt32
/// + معاملات UInt32. الكود خام حتى تشمل عمليات الماركات.
struct PTPOperationRequest: Equatable, Sendable {
    var operationCode: UInt16
    var transactionID: UInt32
    var parameters: [UInt32] = []
    var dataPhase: PTPDataPhase = .noDataOrDataIn

    init(operation: PTPOperation, transactionID: UInt32,
         parameters: [UInt32] = [], expectsData: Bool = false) {
        self.operationCode = operation.rawValue
        self.transactionID = transactionID
        self.parameters = parameters
        // البيانات الداخلة وعدمها قيمة واحدة في المواصفة
        self.dataPhase = .noDataOrDataIn
        _ = expectsData
    }

    init(operationCode: UInt16, transactionID: UInt32,
         parameters: [UInt32] = [],
         dataPhase: PTPDataPhase = .noDataOrDataIn) {
        self.operationCode = operationCode
        self.transactionID = transactionID
        self.parameters = parameters
        self.dataPhase = dataPhase
    }

    func packet() -> PTPIPPacket {
        var payload = Data()
        payload.appendLE(dataPhase.rawValue)
        payload.appendLE(operationCode)
        payload.appendLE(transactionID)
        for parameter in parameters.prefix(5) { payload.appendLE(parameter) }
        return PTPIPPacket(type: .operationRequest, payload: payload)
    }

    /// حاوية أمر USB PTP القياسية لأوامر ImageCaptureCore:
    /// طول كلي، نوع حاوية 1 (أمر)، كود، معرّف معاملة، معاملات.
    func usbCommandContainer() -> Data {
        var out = Data()
        out.appendLE(UInt32(12 + min(parameters.count, 5) * 4))
        out.appendLE(UInt16(1))
        out.appendLE(operationCode)
        out.appendLE(transactionID)
        for parameter in parameters.prefix(5) { out.appendLE(parameter) }
        return out
    }
}

struct PTPOperationResponse: Equatable, Sendable {
    var code: PTPResponseCode
    var rawCode: UInt16
    var transactionID: UInt32
    var parameters: [UInt32]

    var isOK: Bool { code == .ok || code == .sessionAlreadyOpen }

    static func parse(_ payload: Data) throws -> PTPOperationResponse {
        var reader = PTPReader(data: payload)
        let rawCode = try reader.u16()
        let transactionID = try reader.u32()
        var parameters: [UInt32] = []
        while reader.remaining >= 4 { parameters.append(try reader.u32()) }
        return PTPOperationResponse(
            code: PTPResponseCode(rawValue: rawCode) ?? .generalError,
            rawCode: rawCode, transactionID: transactionID, parameters: parameters)
    }
}

/// معلومات الجهاز كما تعلنها الكاميرا (GetDeviceInfo).
struct PTPDeviceInfo: Equatable, Sendable {
    var standardVersion: UInt16 = 0
    var vendorExtensionID: UInt32 = 0
    var vendorExtensionDescription: String = ""
    var functionalMode: UInt16 = 0
    var operationsSupported: [UInt16] = []
    var eventsSupported: [UInt16] = []
    var devicePropertiesSupported: [UInt16] = []
    var captureFormats: [UInt16] = []
    var imageFormats: [UInt16] = []
    var manufacturer: String = ""
    var model: String = ""
    var deviceVersion: String = ""
    var serialNumber: String = ""

    static func parse(_ data: Data) throws -> PTPDeviceInfo {
        var reader = PTPReader(data: data)
        var info = PTPDeviceInfo()
        info.standardVersion = try reader.u16()
        info.vendorExtensionID = try reader.u32()
        info.vendorExtensionDescription = try reader.ptpString()
        info.functionalMode = try reader.u16()
        info.operationsSupported = try reader.u16Array()
        info.eventsSupported = try reader.u16Array()
        info.devicePropertiesSupported = try reader.u16Array()
        info.captureFormats = try reader.u16Array()
        info.imageFormats = try reader.u16Array()
        info.manufacturer = try reader.ptpString()
        info.model = try reader.ptpString()
        info.deviceVersion = try reader.ptpString()
        info.serialNumber = try reader.ptpString()
        return info
    }

    func supports(_ operation: PTPOperation) -> Bool {
        operationsSupported.contains(operation.rawValue)
    }

    /// قدرات مشتقة مما أعلنته الكاميرا فقط — لا افتراض عن الموديل.
    var capabilities: CameraCapabilities {
        var caps: CameraCapabilities = []
        if supports(.getObjectHandles), supports(.getObjectInfo) { caps.insert(.browseCard) }
        if supports(.getObject) { caps.insert(.fileTransfer) }
        if supports(.getThumb) { caps.insert(.thumbnails) }
        if supports(.getStorageInfo) { caps.insert(.storageInfo) }
        if devicePropertiesSupported.contains(ptpBatteryLevelProperty) { caps.insert(.batteryLevel) }
        if supports(.initiateCapture) { caps.insert(.remoteCapture) }
        return caps
    }

    var brandID: String? {
        let maker = manufacturer.lowercased()
        if maker.contains("canon") { return "canon" }
        if maker.contains("nikon") { return "nikon" }
        if maker.contains("sony") { return "sony" }
        if maker.contains("fuji") { return "fujifilm" }
        if maker.contains("panasonic") { return "panasonic" }
        if maker.contains("olympus") || maker.contains("om system") || maker.contains("om digital") {
            return "om-system"
        }
        if maker.contains("leica") { return "leica" }
        if maker.contains("pentax") || maker.contains("ricoh") { return "pentax" }
        return nil
    }
}

/// معلومات وحدة تخزين (بطاقة) كما تعلنها الكاميرا.
struct PTPStorageInfo: Equatable, Sendable {
    var storageType: UInt16 = 0
    var filesystemType: UInt16 = 0
    var accessCapability: UInt16 = 0
    var maxCapacity: UInt64 = 0
    var freeSpaceBytes: UInt64 = 0
    var freeSpaceImages: UInt32 = 0
    var description: String = ""
    var volumeLabel: String = ""

    static func parse(_ data: Data) throws -> PTPStorageInfo {
        var reader = PTPReader(data: data)
        var info = PTPStorageInfo()
        info.storageType = try reader.u16()
        info.filesystemType = try reader.u16()
        info.accessCapability = try reader.u16()
        info.maxCapacity = try reader.u64()
        info.freeSpaceBytes = try reader.u64()
        info.freeSpaceImages = try reader.u32()
        info.description = try reader.ptpString()
        info.volumeLabel = try reader.ptpString()
        return info
    }
}

/// معلومات ملف على البطاقة (GetObjectInfo).
struct PTPObjectInfo: Equatable, Sendable {
    var storageID: UInt32 = 0
    var formatCode: UInt16 = 0
    var protectionStatus: UInt16 = 0
    var compressedSize: UInt32 = 0
    var thumbFormat: UInt16 = 0
    var thumbCompressedSize: UInt32 = 0
    var thumbWidth: UInt32 = 0
    var thumbHeight: UInt32 = 0
    var imageWidth: UInt32 = 0
    var imageHeight: UInt32 = 0
    var imageBitDepth: UInt32 = 0
    var parentObject: UInt32 = 0
    var associationType: UInt16 = 0
    var associationDescription: UInt32 = 0
    var sequenceNumber: UInt32 = 0
    var fileName: String = ""
    var captureDateRaw: String = ""
    var modificationDateRaw: String = ""

    var isAssociation: Bool { associationType != 0 || formatCode == 0x3001 }

    static func parse(_ data: Data) throws -> PTPObjectInfo {
        var reader = PTPReader(data: data)
        var info = PTPObjectInfo()
        info.storageID = try reader.u32()
        info.formatCode = try reader.u16()
        info.protectionStatus = try reader.u16()
        info.compressedSize = try reader.u32()
        info.thumbFormat = try reader.u16()
        info.thumbCompressedSize = try reader.u32()
        info.thumbWidth = try reader.u32()
        info.thumbHeight = try reader.u32()
        info.imageWidth = try reader.u32()
        info.imageHeight = try reader.u32()
        info.imageBitDepth = try reader.u32()
        info.parentObject = try reader.u32()
        info.associationType = try reader.u16()
        info.associationDescription = try reader.u32()
        info.sequenceNumber = try reader.u32()
        info.fileName = try reader.ptpString()
        info.captureDateRaw = try reader.ptpString()
        info.modificationDateRaw = try reader.ptpString()
        return info
    }

    /// تاريخ التقاط PTP بصيغة YYYYMMDDThhmmss[.s][Z أو ±hhmm].
    var captureDate: Date? { PTPDate.parse(captureDateRaw) }
}

enum PTPDate {
    static func parse(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 15 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for pattern in ["yyyyMMdd'T'HHmmss.S'Z'", "yyyyMMdd'T'HHmmss'Z'",
                        "yyyyMMdd'T'HHmmss", "yyyyMMdd'T'HHmmss.S"] {
            formatter.dateFormat = pattern
            if let date = formatter.date(from: trimmed) { return date }
        }
        // إزاحة منطقة زمنية مثل +0300 في الذيل
        if trimmed.count > 15 {
            let head = String(trimmed.prefix(15))
            formatter.dateFormat = "yyyyMMdd'T'HHmmss"
            return formatter.date(from: head)
        }
        return nil
    }
}

/// قارئ ثنائي آمن الحدود — أي نقص يرمي خطأ بروتوكول واضحًا لا انهيارًا.
struct PTPReader {
    let data: Data
    private(set) var offset = 0

    var remaining: Int { data.count - offset }

    mutating func bytes(_ count: Int) throws -> [UInt8] {
        guard count >= 0, remaining >= count else {
            throw CameraEngineError.protocolError("بيانات PTP ناقصة")
        }
        let slice = data.subdata(in: offset..<(offset + count))
        offset += count
        return [UInt8](slice)
    }

    mutating func u8() throws -> UInt8 { try bytes(1)[0] }

    mutating func u16() throws -> UInt16 {
        let b = try bytes(2)
        return UInt16(b[0]) | (UInt16(b[1]) << 8)
    }

    mutating func u32() throws -> UInt32 {
        let b = try bytes(4)
        return UInt32(b[0]) | (UInt32(b[1]) << 8) | (UInt32(b[2]) << 16) | (UInt32(b[3]) << 24)
    }

    mutating func u64() throws -> UInt64 {
        let low = try u32()
        let high = try u32()
        return UInt64(low) | (UInt64(high) << 32)
    }

    /// مصفوفة PTP: عدد UInt32 ثم عناصر.
    mutating func u16Array() throws -> [UInt16] {
        let count = try u32()
        guard count <= 100_000 else {
            throw CameraEngineError.protocolError("مصفوفة PTP ضخمة غير معقولة: \(count)")
        }
        var values: [UInt16] = []
        values.reserveCapacity(Int(count))
        for _ in 0..<count { values.append(try u16()) }
        return values
    }

    mutating func u32Array() throws -> [UInt32] {
        let count = try u32()
        guard count <= 1_000_000 else {
            throw CameraEngineError.protocolError("مصفوفة PTP ضخمة غير معقولة: \(count)")
        }
        var values: [UInt32] = []
        values.reserveCapacity(Int(count))
        for _ in 0..<count { values.append(try u32()) }
        return values
    }

    /// سلسلة PTP: بايت عدد يشمل الصفر المنتهي، ثم UTF-16LE.
    mutating func ptpString() throws -> String {
        let count = Int(try u8())
        if count == 0 { return "" }
        let raw = try bytes(count * 2)
        var units: [UInt16] = []
        for index in stride(from: 0, to: raw.count, by: 2) {
            units.append(UInt16(raw[index]) | (UInt16(raw[index + 1]) << 8))
        }
        if units.last == 0 { units.removeLast() }
        return String(decoding: units, as: UTF16.self)
    }

    /// سلسلة UTF-16LE منتهية بصفر دون بايت عدد (مصافحة PTP/IP).
    mutating func utf16NullTerminated() throws -> String {
        var units: [UInt16] = []
        while remaining >= 2 {
            let unit = try u16()
            if unit == 0 { break }
            units.append(unit)
            guard units.count <= 512 else {
                throw CameraEngineError.protocolError("اسم جهاز طويل غير معقول")
            }
        }
        return String(decoding: units, as: UTF16.self)
    }
}

extension Data {
    mutating func appendLE(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }

    mutating func appendLE(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }

    mutating func appendUTF16LE(_ text: String, nullTerminated: Bool) {
        for unit in text.utf16 { appendLE(unit) }
        if nullTerminated { appendLE(UInt16(0)) }
    }
}

/// معرّف عميل ثابت لكل تثبيت — بعض الأجسام تربط الاقتران به،
/// فتغييره كل تشغيل يفرض إعادة اقتران. يُحفظ في UserDefaults (ليس سرًا).
enum PTPClientIdentity {
    private static let key = "wasla.ptpClientGUID"

    static func guid(defaults: UserDefaults = .standard) -> [UInt8] {
        if let stored = defaults.data(forKey: key), stored.count == 16 {
            return [UInt8](stored)
        }
        var bytes = [UInt8](repeating: 0, count: 16)
        for index in bytes.indices { bytes[index] = UInt8.random(in: 0...255) }
        defaults.set(Data(bytes), forKey: key)
        return bytes
    }
}
