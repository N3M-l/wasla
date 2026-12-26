import Foundation

/// أنواع محرك ربط الكاميرات — المرحلة 03.
///
/// صدق الحالة: هذا المحرك ينفّذ بروتوكولات حقيقية (PTP/IP على الشبكة،
/// FTP/FTPS، وUSB عبر ImageCaptureCore من Apple)، لكن لا كاميرا ولا
/// طريقة «مدعومة» حتى تُختبر على جسم فعلي. القدرات المعروضة عند
/// الاتصال تُشتق مما تعلنه الكاميرا نفسها (PTP DeviceInfo أو خصائص
/// جهاز USB)، لا من افتراضات عن الموديل.

/// قدرات كاميرا متصلة كما أعلنتها الكاميرا فعليًا عند الاتصال.
/// الواجهة لا تُظهر تحكمًا غير موجود هنا.
struct CameraCapabilities: OptionSet, Equatable, Sendable {
    let rawValue: Int

    static let browseCard = CameraCapabilities(rawValue: 1 << 0)
    static let fileTransfer = CameraCapabilities(rawValue: 1 << 1)
    static let batteryLevel = CameraCapabilities(rawValue: 1 << 2)
    static let storageInfo = CameraCapabilities(rawValue: 1 << 3)
    static let liveView = CameraCapabilities(rawValue: 1 << 4)
    static let remoteCapture = CameraCapabilities(rawValue: 1 << 5)
    static let exposureSettings = CameraCapabilities(rawValue: 1 << 6)
    static let focusControl = CameraCapabilities(rawValue: 1 << 7)
    static let thumbnails = CameraCapabilities(rawValue: 1 << 8)

    /// أسماء عربية للقدرات المعلنة — للعرض فقط.
    var arabicNames: [String] {
        var names: [String] = []
        if contains(.browseCard) { names.append("تصفح البطاقة") }
        if contains(.fileTransfer) { names.append("نقل الملفات") }
        if contains(.thumbnails) { names.append("مصغرات") }
        if contains(.batteryLevel) { names.append("مستوى البطارية") }
        if contains(.storageInfo) { names.append("معلومات التخزين") }
        if contains(.liveView) { names.append("بث مباشر") }
        if contains(.remoteCapture) { names.append("التقاط عن بعد") }
        if contains(.exposureSettings) { names.append("إعدادات تعريض") }
        if contains(.focusControl) { names.append("تحكم تركيز") }
        return names
    }
}

/// طريقة نقل واحدة داخل المحرك. كل عائلة بروتوكول لها تنفيذ منفصل
/// خلف هذه الواجهة، فتوسيع ماركة جديدة لا يمس بقية الطرق.
enum CameraTransportKind: String, CaseIterable, Identifiable, Sendable {
    case ptpIP = "ptp-ip"        // Wi-Fi / Ethernet — PTP/IP (CIPA DC-005)
    case ftp = "ftp"             // FTP عادي — غير مشفر، تحذير صريح
    case ftps = "ftps"           // FTPS ضمني (TLS من أول بايت، منفذ 990 غالبًا)
    case usb = "usb"             // USB عبر ImageCaptureCore

    var id: String { rawValue }

    var arabicName: String {
        switch self {
        case .ptpIP: return "واي فاي / شبكة (PTP/IP)"
        case .ftp: return "FTP (غير مشفر)"
        case .ftps: return "FTPS مشفر"
        case .usb: return "USB بكابل"
        }
    }

    var defaultPort: Int {
        switch self {
        case .ptpIP: return 15740
        case .ftp: return 21
        case .ftps: return 990
        case .usb: return 0
        }
    }

    var needsHost: Bool { self != .usb }
    var needsCredentials: Bool { self == .ftp || self == .ftps }
    var isEncrypted: Bool { self == .ftps || self == .usb }
}

/// كاميرا اكتُشفت (Bonjour أو USB) أو أُدخلت يدويًا، قبل الاتصال.
struct DiscoveredCamera: Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    var brandID: String?
    var transport: CameraTransportKind
    var host: String?
    var port: Int
    /// اسم خدمة Bonjour إن جاء الاكتشاف منها (للتشخيص فقط).
    var serviceType: String?

    init(id: String, name: String, brandID: String? = nil,
         transport: CameraTransportKind, host: String? = nil,
         port: Int? = nil, serviceType: String? = nil) {
        self.id = id
        self.name = name
        self.brandID = brandID
        self.transport = transport
        self.host = host
        self.port = port ?? transport.defaultPort
        self.serviceType = serviceType
    }
}

/// معلومات كاميرا متصلة كما أعلنتها هي، لا كما نتوقعها.
struct ConnectedCameraInfo: Equatable, Sendable {
    var displayName: String
    var manufacturer: String?
    var model: String?
    var serialNumber: String?
    var firmwareVersion: String?
    var transport: CameraTransportKind
    var host: String?
    var capabilities: CameraCapabilities = []
    /// نسبة بطارية 0...100 إن أعلنتها الكاميرا، وإلا nil — لا رقم مخترع.
    var batteryPercent: Int?
    var storageDescription: String?
}

/// ملف على بطاقة الكاميرا جاهز للتصفح والنقل.
struct CameraFileInfo: Identifiable, Equatable, Sendable {
    /// معرّف ثابت داخل جلسة الاتصال: مقبض PTP أو مسار FTP أو معرّف USB.
    let id: String
    var fileName: String
    var fileSize: Int64
    var format: String
    var captureDate: Date?
    var isRaw: Bool { RawFormat.isRaw(extension: format) }
    var isImage: Bool {
        isRaw || ["JPG", "JPEG", "HEIC", "HEIF", "PNG", "TIFF", "TIF"]
            .contains(format.uppercased())
    }
}

/// أخطاء المحرك بعربية واضحة — لا ابتلاع ولا نجاح مُدّعى.
enum CameraEngineError: LocalizedError, Equatable, Sendable {
    case invalidHost(String)
    case invalidPort(Int)
    case connectionFailed(String)
    case timedOut(String)
    case handshakeRejected(String)
    case protocolError(String)
    case authenticationFailed
    case unsupportedByCamera(String)
    case transferFailed(name: String, reason: String)
    case sizeMismatch(name: String, expected: Int64, received: Int64)
    case cancelled
    case notConnected
    case localNetworkDenied

    var errorDescription: String? {
        switch self {
        case .invalidHost(let host):
            return "عنوان الكاميرا «\(host)» غير صالح. أدخل عنوان IP كما يظهر في قائمة الكاميرا."
        case .invalidPort(let port):
            return "المنفذ \(port) خارج النطاق المسموح (1 إلى 65535)."
        case .connectionFailed(let reason):
            return "تعذّر الاتصال بالكاميرا: \(reason)"
        case .timedOut(let stage):
            return "انتهت مهلة «\(stage)». تأكد أن الكاميرا على نفس الشبكة وأن وضع الربط مفعّل فيها."
        case .handshakeRejected(let reason):
            return "رفضت الكاميرا بدء جلسة الربط: \(reason)"
        case .protocolError(let reason):
            return "رد غير متوقع من الكاميرا: \(reason)"
        case .authenticationFailed:
            return "رفض الخادم اسم المستخدم أو كلمة المرور. راجعهما في إعدادات الكاميرا المحفوظة."
        case .unsupportedByCamera(let what):
            return "الكاميرا المتصلة لا تعلن دعم «\(what)» في هذه الجلسة."
        case .transferFailed(let name, let reason):
            return "فشل نقل «\(name)»: \(reason)"
        case .sizeMismatch(let name, let expected, let received):
            return "نقل «\(name)» ناقص: وصل \(received) من \(expected) بايت، فلم يُحفظ في الجلسة."
        case .cancelled:
            return "أُلغيت العملية."
        case .notConnected:
            return "لا كاميرا متصلة الآن."
        case .localNetworkDenied:
            return "إذن الشبكة المحلية غير ممنوح. فعّله من إعدادات iOS ← وَصلة ← الشبكة المحلية."
        }
    }
}

/// تحقق من مدخلات كاميرا محفوظة — منطق نقي قابل للاختبار.
enum CameraInputValidation {
    /// عنوان مضيف صالح: IPv4 أو اسم مضيف بسيط بلا مسافات ولا مخطط URL.
    static func isValidHost(_ host: String) -> Bool {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 253 else { return false }
        guard !trimmed.contains("://"), !trimmed.contains("/"),
              !trimmed.contains(" "), !trimmed.contains("@") else { return false }
        if isIPv4(trimmed) { return true }
        // اسم مضيف: حروف وأرقام وشرطات ونقاط، لا يبدأ/ينتهي بنقطة أو شرطة
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-."))
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }
        guard !trimmed.hasPrefix("."), !trimmed.hasSuffix("."),
              !trimmed.hasPrefix("-"), !trimmed.hasSuffix("-"),
              !trimmed.contains("..") else { return false }
        return trimmed.contains(where: { $0.isLetter })
    }

    static func isIPv4(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard !part.isEmpty, part.count <= 3,
                  part.allSatisfy({ $0.isNumber }),
                  let value = Int(part), (0...255).contains(value) else { return false }
            // لا أصفار بادئة ملتبسة مثل 010
            return part.count == 1 || !part.hasPrefix("0")
        }
    }

    /// هل العنوان داخل شبكة خاصة؟ تحذير لا منع: الربط بالكاميرا محلي أصلًا.
    static func isPrivateIPv4(_ text: String) -> Bool {
        let parts = text.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        switch parts[0] {
        case 10, 127: return true
        case 172: return (16...31).contains(parts[1])
        case 192: return parts[1] == 168
        case 169: return parts[1] == 254
        default: return false
        }
    }

    static func isValidPort(_ port: Int) -> Bool { (1...65535).contains(port) }

    /// اسم ملف آمن من الكاميرا: لا مسارات ولا اجتياز مجلدات.
    static func safeFileName(_ name: String) -> String {
        BackupService.sanitizedFileName(name)
    }
}
