import Foundation
import Network

/// اكتشاف كاميرات على الشبكة المحلية عبر Bonjour/mDNS لأنواع الخدمات
/// المعلنة في Info.plist ‏(NSBonjourServices). كثير من الكاميرات لا
/// تعلن نفسها بـ Bonjour أصلًا — عندها الإدخال اليدوي لعنوان IP من
/// قائمة الكاميرا هو الطريق، والواجهة تقول ذلك صراحة.
/// إذن الشبكة المحلية من iOS شرط: بدونه لا نتائج ولا خطأ صامت.
final class DiscoveryService: @unchecked Sendable {
    /// نوع خدمة ← طريقة النقل المرجحة. _http._tcp عام جدًا فلا يُستخدم
    /// للاكتشاف حتى لا تمتلئ القائمة بأجهزة ليست كاميرات.
    static let serviceTypes: [(type: String, transport: CameraTransportKind)] = [
        ("_ptp._tcp", .ptpIP),
        ("_canon._tcp", .ptpIP),
        ("_ftp._tcp", .ftp),
        ("_ftps._tcp", .ftps),
    ]

    private var browsers: [NWBrowser] = []
    private var found: [String: DiscoveredCamera] = [:]
    private let lock = NSLock()
    private var onChange: (@Sendable ([DiscoveredCamera]) -> Void)?

    func start(onChange: @escaping @Sendable ([DiscoveredCamera]) -> Void) {
        stop()
        self.onChange = onChange
        for service in Self.serviceTypes {
            let descriptor = NWBrowser.Descriptor.bonjour(
                type: service.type, domain: nil)
            let browser = NWBrowser(for: descriptor, using: .tcp)
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                guard let self else { return }
                self.lock.lock()
                // إزالة نتائج هذا النوع القديمة ثم إعادة بنائها
                self.found = self.found.filter { $0.value.serviceType != service.type }
                for result in results {
                    if case .service(let name, let type, _, _) = result.endpoint {
                        let id = "bonjour:\(type):\(name)"
                        self.found[id] = DiscoveredCamera(
                            id: id, name: name,
                            brandID: Self.brandID(fromServiceName: name),
                            transport: service.transport,
                            host: nil,
                            port: service.transport.defaultPort,
                            serviceType: type)
                    }
                }
                let snapshot = Array(self.found.values)
                    .sorted { $0.name < $1.name }
                self.lock.unlock()
                self.onChange?(snapshot)
            }
            browser.stateUpdateHandler = { state in
                if case .failed = state {
                    // فشل تصفح نوع واحد لا يوقف بقية الأنواع ولا يُخفى:
                    // الواجهة تعرض غياب النتائج مع إرشاد الإذن اليدوي.
                }
            }
            browser.start(queue: .main)
            browsers.append(browser)
        }
    }

    func stop() {
        browsers.forEach { $0.cancel() }
        browsers = []
        lock.lock()
        found = [:]
        lock.unlock()
        onChange = nil
    }

    /// حل اسم خدمة Bonjour إلى عنوان IP ومنفذ عبر اتصال قصير،
    /// لأن NWBrowser يعطي اسم خدمة لا عنوانًا جاهزًا للحفظ.
    static func resolve(serviceName: String, serviceType: String,
                        timeout: TimeInterval = 8) async throws -> (host: String, port: Int) {
        let endpoint = NWEndpoint.service(
            name: serviceName, type: serviceType, domain: "local", interface: nil)
        let connection = NWConnection(to: endpoint, using: .tcp)
        defer { connection.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            let gate = ResumeGate()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard gate.claim() else { return }
                    if let remote = connection.currentPath?.remoteEndpoint,
                       case .hostPort(let host, let port) = remote {
                        continuation.resume(returning: ("\(host)", Int(port.rawValue)))
                    } else {
                        continuation.resume(throwing: CameraEngineError.connectionFailed(
                            "تعذّر حل عنوان الكاميرا المكتشفة"))
                    }
                case .failed(let error), .waiting(let error):
                    if gate.claim() {
                        continuation.resume(throwing: CameraEngineError.connectionFailed(
                            error.localizedDescription))
                    }
                default:
                    break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if gate.claim() {
                    continuation.resume(throwing: CameraEngineError.timedOut(
                        "حل عنوان الكاميرا المكتشفة"))
                }
            }
        }
    }

    static func brandID(fromServiceName name: String) -> String? {
        USBCameraClient.brandID(fromName: name)
    }
}
