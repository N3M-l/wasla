import Foundation

/// نموذج الماركات والبروتوكولات — «وَصلة» مفتوحة على أغلب الكاميرات،
/// لا على ماركة واحدة.
///
/// صدق الحالة: لا ماركة هنا «مدعومة» فعليًا بعد. كل ماركة حالتها
/// «مخطط — يحتاج محرك ربط واختبار جهاز حقيقي»، ولا تتحول إلى مدعومة
/// إلا بعد اختبار بث وتحكم ونقل على جسم فعلي من تلك الماركة.
/// كاميرات المستخدم الأربع هي أولوية الاختبار الأولى: R3 وR6
/// المعروفتان، و1D X Mark II و5D Mark IV المؤكدتان من EXIF
/// ملفات RAW حقيقية (2026-12-27)؛ بقية الأجيال احتمالات عامة
/// بلا أولوية ولا تُفترض.

/// حالة دعم ماركة أو جسم — لا توجد حالة «مدعوم» دون اختبار جهاز.
enum CameraSupportStatus: String {
    case planned = "مخطط — يحتاج محرك ربط واختبار جهاز"
    case implementedNeedsDeviceTest = "منفذ بروتوكوليًا — يحتاج اختبار جهاز"
    case needsIdentification = "يحتاج تأكيد الموديل واختبار جهاز"
    // تُضاف حالة «مدعوم ومختبر على جهاز» هنا فقط بعد اختبار فعلي موثق.
}

/// طرق الربط المحتملة بين التطبيق والكاميرا، بحسب الماركة والموديل.
enum CameraConnectionMethod: String, CaseIterable, Identifiable {
    case wifiPTPIP = "واي فاي (PTP/IP)"
    case usb = "USB"
    case ethernet = "شبكة سلكية"
    case ftp = "FTP/FTPS"
    case bluetooth = "Bluetooth (اقتران فقط)"
    case vendorAPI = "واجهة الشركة الرسمية"
    case unifiedEngine = "محرك موحد متعدد الماركات"

    var id: String { rawValue }
}

/// ماركة كاميرا وطرق ربطها المحتملة وصيغ RAW الخاصة بها.
struct CameraBrand: Identifiable, Equatable {
    let id: String            // معرّف ثابت: canon / nikon / ...
    let displayName: String   // الاسم كما يظهر للمستخدم
    let connectionMethods: [CameraConnectionMethod]
    /// واجهة الشركة الرسمية إن وجدت، أو ملاحظة عن غيابها.
    let vendorInterfaceNote: String
    /// امتدادات RAW الشائعة لهذه الماركة (أحرف كبيرة، بلا نقطة).
    let rawExtensions: [String]
    let status: CameraSupportStatus

    static func == (lhs: CameraBrand, rhs: CameraBrand) -> Bool { lhs.id == rhs.id }
}

enum CameraBrandCatalog {
    /// الماركات المستهدفة. الترتيب = أولوية التنفيذ والاختبار:
    /// كانون أولًا لأنها كاميرات المستخدم، ثم بقية الماركات الكبرى.
    static let all: [CameraBrand] = [
        CameraBrand(
            id: "canon",
            displayName: "Canon — كانون",
            connectionMethods: [.wifiPTPIP, .usb, .ethernet, .ftp, .bluetooth, .vendorAPI, .unifiedEngine],
            vendorInterfaceNote: "Canon CCAPI للموديلات الحديثة، ويحتاج اعتماد مطوّر من كانون؛ الأجسام الأقدم عبر PTP/IP أو USB",
            rawExtensions: ["CR2", "CR3"],
            status: .planned
        ),
        CameraBrand(
            id: "nikon",
            displayName: "Nikon — نيكون",
            connectionMethods: [.wifiPTPIP, .usb, .ethernet, .ftp, .bluetooth, .unifiedEngine],
            vendorInterfaceNote: "لا واجهة مطوّر عامة مكافئة؛ المسار العملي PTP/IP وUSB وFTP أو محرك موحد",
            rawExtensions: ["NEF", "NRW"],
            status: .planned
        ),
        CameraBrand(
            id: "sony",
            displayName: "Sony — سوني",
            connectionMethods: [.wifiPTPIP, .usb, .ethernet, .ftp, .bluetooth, .vendorAPI, .unifiedEngine],
            vendorInterfaceNote: "Sony Camera Remote SDK للموديلات المدعومة منه، بشروط ترخيص سوني؛ وإلا PTP/IP أو محرك موحد",
            rawExtensions: ["ARW"],
            status: .planned
        ),
        CameraBrand(
            id: "fujifilm",
            displayName: "Fujifilm — فوجي فيلم",
            connectionMethods: [.wifiPTPIP, .usb, .unifiedEngine],
            vendorInterfaceNote: "لا واجهة مطوّر عامة مكافئة؛ المسار العملي PTP/IP وUSB أو محرك موحد",
            rawExtensions: ["RAF"],
            status: .planned
        ),
        CameraBrand(
            id: "panasonic",
            displayName: "Panasonic — باناسونيك",
            connectionMethods: [.wifiPTPIP, .usb, .ethernet, .unifiedEngine],
            vendorInterfaceNote: "لا واجهة مطوّر عامة مكافئة؛ المسار العملي PTP/IP وUSB أو محرك موحد",
            rawExtensions: ["RW2"],
            status: .planned
        ),
        CameraBrand(
            id: "om-system",
            displayName: "OM System — أولمبس سابقًا",
            connectionMethods: [.wifiPTPIP, .usb, .unifiedEngine],
            vendorInterfaceNote: "لا واجهة مطوّر عامة مكافئة؛ المسار العملي PTP/IP وUSB أو محرك موحد",
            rawExtensions: ["ORF"],
            status: .planned
        ),
        CameraBrand(
            id: "leica",
            displayName: "Leica — لايكا",
            connectionMethods: [.wifiPTPIP, .usb, .bluetooth, .unifiedEngine],
            vendorInterfaceNote: "لا واجهة مطوّر عامة مكافئة؛ المسار العملي PTP/IP وUSB أو محرك موحد",
            rawExtensions: ["DNG"],
            status: .planned
        ),
        CameraBrand(
            id: "pentax",
            displayName: "Pentax — بنتاكس",
            connectionMethods: [.wifiPTPIP, .usb, .unifiedEngine],
            vendorInterfaceNote: "لا واجهة مطوّر عامة مكافئة؛ المسار العملي PTP/IP وUSB أو محرك موحد",
            rawExtensions: ["PEF", "DNG"],
            status: .planned
        ),
        CameraBrand(
            id: "other",
            displayName: "ماركات أخرى",
            connectionMethods: [.wifiPTPIP, .usb, .unifiedEngine],
            vendorInterfaceNote: "أي كاميرا تتكلم PTP/IP أو USB القياسي قد تدخل عبر المحرك الموحد، وتُثبت حالة كل موديل باختباره",
            rawExtensions: ["DNG"],
            status: .planned
        ),
    ]

    static func brand(id: String) -> CameraBrand? {
        all.first { $0.id == id }
    }
}

/// جسم كاميرا بعينه ضمن أولويات الاختبار.
struct PriorityCameraBody: Identifiable {
    let id = UUID()
    let name: String
    let brandID: String
    let note: String
    let status: CameraSupportStatus
}

enum PriorityCameras {
    /// كاميرات المستخدم — تُختبر أولًا قبل أي ماركة أو موديل آخر.
    static let usersBodies: [PriorityCameraBody] = [
        PriorityCameraBody(
            name: "Canon EOS R3",
            brandID: "canon",
            note: "المحرك جاهز بروتوكوليًا (PTP/IP وFTP وUSB) — يثبت الدعم باتصال وتصفح ونقل على الجسم الفعلي",
            status: .implementedNeedsDeviceTest
        ),
        PriorityCameraBody(
            name: "Canon EOS R6",
            brandID: "canon",
            note: "المحرك جاهز بروتوكوليًا (PTP/IP وUSB) — يثبت الدعم باتصال وتصفح ونقل على الجسم الفعلي",
            status: .implementedNeedsDeviceTest
        ),
        PriorityCameraBody(
            name: "Canon EOS-1D X Mark II",
            brandID: "canon",
            note: "مؤكد من EXIF ملفات RAW حقيقية (CR2)؛ لا واي فاي مدمج — Ethernet/FTP أو USB، ويثبت الدعم باتصال وتصفح ونقل على الجسم الفعلي",
            status: .implementedNeedsDeviceTest
        ),
        PriorityCameraBody(
            name: "Canon EOS 5D Mark IV",
            brandID: "canon",
            note: "مؤكد من EXIF ملفات RAW حقيقية (CR2)؛ واي فاي مدمج وUSB وGPS مدمج، ويثبت الدعم باتصال وتصفح ونقل على الجسم الفعلي",
            status: .implementedNeedsDeviceTest
        ),
    ]
}

/// صيغ RAW المعروفة عبر الماركات، لاستيراد لا يقتصر على كانون.
///
/// تنبيه: استخراج معاينة JPEG المدمجة يختلف باختلاف الصيغة والموديل؛
/// بعض الصيغ تحمل معاينة كاملة الدقة وبعضها مصغّرة أو بلا معاينة.
/// كل صيغة تحتاج عينات حقيقية من كاميرات فعلية للتحقق قبل ادعاء جودة المعاينة.
enum RawFormat {
    /// الامتداد (أحرف كبيرة) ← الماركة صاحبة الصيغة غالبًا.
    static let knownExtensions: [String: String] = [
        "CR2": "canon", "CR3": "canon",
        "NEF": "nikon", "NRW": "nikon",
        "ARW": "sony",
        "RAF": "fujifilm",
        "RW2": "panasonic",
        "ORF": "om-system",
        "PEF": "pentax",
        "DNG": "other",
    ]

    static func isRaw(extension ext: String) -> Bool {
        knownExtensions[ext.uppercased()] != nil
    }

    static func brandID(forExtension ext: String) -> String? {
        knownExtensions[ext.uppercased()]
    }
}
