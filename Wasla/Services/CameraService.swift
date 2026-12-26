import Foundation
import SwiftUI
import UIKit

/// نقطة دمج ربط الكاميرات الفعلي — محايدة للماركة.
///
/// «وَصلة» مفتوحة على أغلب الماركات (انظر CameraBrandCatalog)، لذلك
/// الواجهة هنا لا تفترض كانون ولا أي شركة: اكتشاف، اتصال، بث مباشر،
/// التقاط، إعدادات، ونقل ملفات، مع قدرات اختيارية تختلف من كاميرا لأخرى.
///
/// محركات الربط المرشحة عند التنفيذ الفعلي:
/// 1) محرك موحد متعدد الماركات مثل CascableCore SDK — أوسع تغطية
///    (بث وتحكم ونقل لماركات كثيرة)، لكنه تجاري يحتاج ترخيصًا مدفوعًا.
/// 2) واجهات الشركات الرسمية حيث توجد: Canon CCAPI وSony Camera Remote،
///    كلٌّ باعتماد وترخيص شركته، وتغطي ماركة واحدة فقط.
/// 3) PTP/IP وUSB القياسيان مباشرة، أو libgphoto2 — مع تنبيه أن
///    libgphoto2 بترخيص GPL، فلا يُدمج قبل مراجعة أثر الترخيص على التطبيق.
///
/// حتى يُدمج محرك ويُختبر على كاميرا فعلية، تعمل الواجهة على خدمة
/// تجريبية (Mock) لا تدّعي اتصالًا ولا دعمًا لأي ماركة.

/// قدرات كاميرا متصلة — اختيارية، لأن كل موديل يدعم مجموعة مختلفة.
struct CameraCapabilities: OptionSet, Equatable {
    let rawValue: Int

    static let liveView = CameraCapabilities(rawValue: 1 << 0)
    static let remoteCapture = CameraCapabilities(rawValue: 1 << 1)
    static let exposureSettings = CameraCapabilities(rawValue: 1 << 2)
    static let focusControl = CameraCapabilities(rawValue: 1 << 3)
    static let fileTransfer = CameraCapabilities(rawValue: 1 << 4)
    static let videoRecording = CameraCapabilities(rawValue: 1 << 5)
}

/// كاميرا اكتُشفت على الشبكة أو عبر USB، قبل الاتصال بها.
struct DiscoveredCamera: Identifiable, Equatable {
    let id: String                 // معرّف ثابت من محرك الربط
    let name: String               // اسم الجسم كما تعلنه الكاميرا
    let brandID: String?           // من CameraBrandCatalog إن عُرفت الماركة
    let connectionMethod: CameraConnectionMethod
}

/// ملف صورة على الكاميرا جاهز للنقل.
struct CameraFileInfo: Identifiable, Equatable {
    let id: String
    let fileName: String
    let fileSize: Int64
    let isRaw: Bool
}

/// واجهة ربط الكاميرا الموحدة لكل الماركات.
///
/// كل دالة قد لا تدعمها كاميرا بعينها تُعلن عبر `capabilities`،
/// والواجهة تخفي أو تعطّل ما لا تدعمه الكاميرا المتصلة بدل افتراضه.
protocol CameraService: ObservableObject {
    var isConnected: Bool { get }
    var cameraName: String { get }
    /// ماركة الكاميرا المتصلة من CameraBrandCatalog، إن عُرفت.
    var connectedBrandID: String? { get }
    var capabilities: CameraCapabilities { get }
    var liveViewImage: UIImage? { get }
    var discoveredCameras: [DiscoveredCamera] { get }

    /// البحث عن كاميرات على الشبكة المحلية وUSB.
    func discover() async
    func connect(to camera: DiscoveredCamera) async
    func disconnect() async
    func capture() async
    func setISO(_ value: Int) async
    func setShutter(_ value: String) async
    func setAperture(_ value: Double) async
    /// قائمة ملفات الكاميرا القابلة للنقل.
    func listFiles() async -> [CameraFileInfo]
    /// نقل ملف واحد من الكاميرا إلى مجلد محلي، وإعادة رابطه عند النجاح.
    func transferFile(_ file: CameraFileInfo) async -> URL?
}

/// خدمة تجريبية للمعاينة فقط — لا اتصال فعلي ولا دعم لأي ماركة.
final class MockCameraService: ObservableObject, CameraService {
    @Published var isConnected = false
    @Published var cameraName = "غير متصلة — وضع المعاينة"
    @Published var connectedBrandID: String?
    @Published var capabilities: CameraCapabilities = []
    @Published var liveViewImage: UIImage?
    @Published var discoveredCameras: [DiscoveredCamera] = []

    func discover() async { /* محرك الربط هنا: CascableCore / واجهة شركة / PTP-IP */ }
    func connect(to camera: DiscoveredCamera) async {}
    func disconnect() async {}
    func capture() async {}
    func setISO(_ value: Int) async {}
    func setShutter(_ value: String) async {}
    func setAperture(_ value: Double) async {}
    func listFiles() async -> [CameraFileInfo] { [] }
    func transferFile(_ file: CameraFileInfo) async -> URL? { nil }
}
