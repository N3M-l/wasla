import Foundation
import ImageCaptureCore

/// ربط USB عبر ImageCaptureCore من Apple (متاح iOS 13+): اكتشاف
/// كاميرات موصلة بكابل، فتح جلسة، تصفح ملفات البطاقة، تنزيلها،
/// وقراءة البطارية إن أعلنها الجهاز.
///
/// حدود iOS الصريحة: لا وصول خام لمنافذ USB ولا PTP حر خارج هذه
/// الواجهة؛ ما يظهر هنا هو ما يسمح به النظام والكاميرا. بعض الأجسام
/// تحتاج وضع USB على «PTP/استيراد صور» لا «تخزين/شحن»، وبعضها لا
/// يظهر أصلًا على آيفون/آيباد. لا حذف من الكاميرا أبدًا.
final class USBCameraClient: NSObject, @unchecked Sendable {
    private let browser = ICDeviceBrowser()
    private var devices: [String: ICCameraDevice] = [:]
    private var connectedDevice: ICCameraDevice?
    private var onDevicesChanged: (@Sendable ([DiscoveredCamera]) -> Void)?
    private var readyContinuation: CheckedContinuation<Void, Error>?
    private var readyGate = ResumeGate()
    private var downloadProgress: Progress?

    override init() {
        super.init()
        browser.delegate = self
        let mask = ICDeviceTypeMask.camera.rawValue
            | ICDeviceTypeMask.local.rawValue
            | ICDeviceTypeMask.remote.rawValue
        if let deviceMask = ICDeviceTypeMask(rawValue: mask) {
            browser.browsedDeviceTypeMask = deviceMask
        }
    }

    func startDiscovery(onChange: @escaping @Sendable ([DiscoveredCamera]) -> Void) {
        onDevicesChanged = onChange
        browser.start()
        publishDevices()
    }

    func stopDiscovery() {
        browser.stop()
        onDevicesChanged = nil
    }

    var discovered: [DiscoveredCamera] {
        devices.values.map { device in
            DiscoveredCamera(
                id: "usb:\(deviceKey(device))",
                name: device.name ?? "كاميرا USB",
                brandID: Self.brandID(fromName: device.name ?? ""),
                transport: .usb)
        }.sorted { $0.name < $1.name }
    }

    func connect(id: String) async throws -> ConnectedCameraInfo {
        let key = id.hasPrefix("usb:") ? String(id.dropFirst(4)) : id
        guard let device = devices[key] else {
            throw CameraEngineError.connectionFailed(
                "الكاميرا لم تعد ظاهرة عبر USB. أعد توصيل الكابل وتأكد من وضع USB في الكاميرا.")
        }
        connectedDevice = device
        readyGate = ResumeGate()
        device.delegate = self
        if !device.hasOpenSession {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                readyContinuation = continuation
                device.requestOpenSession()
                DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                    guard let self, self.readyGate.claim() else { return }
                    self.readyContinuation?.resume(throwing: CameraEngineError.timedOut(
                        "فتح جلسة USB — قد تكون الكاميرا تفهرس بطاقة كبيرة"))
                    self.readyContinuation = nil
                }
            }
        }
        return info(for: device)
    }

    func disconnect() {
        if let device = connectedDevice, device.hasOpenSession {
            device.requestCloseSession()
        }
        connectedDevice = nil
    }

    func listFiles() throws -> [CameraFileInfo] {
        guard let device = connectedDevice else { throw CameraEngineError.notConnected }
        let items = device.mediaFiles ?? []
        return items.compactMap { item -> CameraFileInfo? in
            guard let file = item as? ICCameraFile else { return nil }
            let name = file.name ?? file.originalFilename ?? "ملف"
            return CameraFileInfo(
                id: "usbfile:\(name):\(file.fileSize)",
                fileName: CameraInputValidation.safeFileName(name),
                fileSize: Int64(file.fileSize),
                format: (name as NSString).pathExtension.uppercased(),
                captureDate: file.creationDate)
        }
        .filter(\.isImage)
        .sorted { ($0.captureDate ?? .distantPast) > ($1.captureDate ?? .distantPast) }
    }

    func download(file: CameraFileInfo, to destination: URL,
                  progress: @escaping @Sendable (Int64, Int64) -> Void = { _, _ in })
        async throws {
        guard let device = connectedDevice else { throw CameraEngineError.notConnected }
        guard let item = (device.mediaFiles ?? []).first(where: { item in
            guard let candidate = item as? ICCameraFile else { return false }
            let name = candidate.name ?? candidate.originalFilename ?? ""
            return "usbfile:\(name):\(candidate.fileSize)" == file.id
        }) as? ICCameraFile else {
            throw CameraEngineError.protocolError("الملف لم يعد ظاهرًا على الكاميرا — حدّث القائمة")
        }
        let directory = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: destination)
        let options: [ICDownloadOption: Any] = [
            .downloadsDirectoryURL: directory,
            .saveAsFilename: destination.lastPathComponent,
            .overwrite: true,
        ]
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let gate = ResumeGate()
            downloadProgress = item.requestDownload(options: options) { _, error in
                guard gate.claim() else { return }
                if let error {
                    continuation.resume(throwing: CameraEngineError.transferFailed(
                        name: file.fileName, reason: error.localizedDescription))
                } else {
                    continuation.resume()
                }
            }
            // تقدم التنزيل عبر KVO على Progress إن توفر
            if let downloadProgress {
                let observation = downloadProgress.observe(\.fractionCompleted) { value, _ in
                    progress(Int64(value.fractionCompleted * Double(max(file.fileSize, 1))),
                             file.fileSize)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 600) {
                    observation.invalidate()
                }
            }
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size]
            as? NSNumber)?.int64Value ?? 0
        if file.fileSize > 0, size != file.fileSize {
            try? FileManager.default.removeItem(at: destination)
            throw CameraEngineError.sizeMismatch(
                name: file.fileName, expected: file.fileSize, received: size)
        }
    }

    func cancelDownload() {
        downloadProgress?.cancel()
        connectedDevice?.cancelDownload()
    }

    // MARK: - داخلي

    private func info(for device: ICCameraDevice) -> ConnectedCameraInfo {
        var caps: CameraCapabilities = [.browseCard, .fileTransfer]
        var battery: Int?
        if device.batteryLevelAvailable {
            caps.insert(.batteryLevel)
            battery = (0...100).contains(device.batteryLevel) ? device.batteryLevel : nil
        }
        return ConnectedCameraInfo(
            displayName: device.name ?? "كاميرا USB",
            manufacturer: nil,
            model: device.name,
            serialNumber: device.serialNumberString,
            firmwareVersion: nil,
            transport: .usb, host: nil,
            capabilities: caps,
            batteryPercent: battery,
            storageDescription: nil)
    }

    private func deviceKey(_ device: ICDevice) -> String {
        if let serial = device.serialNumberString, !serial.isEmpty {
            return "serial-\(serial)"
        }
        return "usb-\(device.usbVendorID)-\(device.usbProductID)-\(device.name ?? "camera")"
    }

    private func publishDevices() {
        onDevicesChanged?(discovered)
    }

    static func brandID(fromName name: String) -> String? {
        let lower = name.lowercased()
        if lower.contains("canon") || lower.contains("eos") { return "canon" }
        if lower.contains("nikon") { return "nikon" }
        if lower.contains("sony") || lower.contains("ilce") { return "sony" }
        if lower.contains("fuji") { return "fujifilm" }
        if lower.contains("panasonic") || lower.contains("lumix") { return "panasonic" }
        if lower.contains("olympus") || lower.contains("om-") { return "om-system" }
        if lower.contains("leica") { return "leica" }
        if lower.contains("pentax") || lower.contains("ricoh") { return "pentax" }
        return nil
    }
}

extension USBCameraClient: ICDeviceBrowserDelegate {
    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice,
                       moreComing: Bool) {
        if let camera = device as? ICCameraDevice {
            devices[deviceKey(camera)] = camera
            publishDevices()
        }
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice,
                       moreGoing: Bool) {
        devices.removeValue(forKey: deviceKey(device))
        publishDevices()
    }
}

extension USBCameraClient: ICCameraDeviceDelegate {
    func deviceDidBecomeReady(_ device: ICDevice) {
        if readyGate.claim() {
            readyContinuation?.resume()
            readyContinuation = nil
        }
    }

    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        if let error, readyGate.claim() {
            readyContinuation?.resume(throwing: CameraEngineError.connectionFailed(
                error.localizedDescription))
            readyContinuation = nil
        }
    }

    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {}

    func device(_ device: ICDevice, didEncounterError error: Error?) {}

    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {}

    func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}

    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}

    func cameraDevice(_ camera: ICCameraDevice,
                      didReceiveMetadata metadata: [AnyHashable: Any]?,
                      for item: ICCameraItem, error: Error?) {}

    func cameraDevice(_ camera: ICCameraDevice,
                      didReceiveThumbnail thumbnail: CGImage?,
                      for item: ICCameraItem, error: Error?) {}

    func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}

    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}

    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}

    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}

    func didRemove(_ device: ICDevice) {
        devices.removeValue(forKey: deviceKey(device))
        publishDevices()
    }

    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        if readyGate.claim() {
            readyContinuation?.resume()
            readyContinuation = nil
        }
    }
}
