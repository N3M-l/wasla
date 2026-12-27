import Foundation

/// نقل معاملات PTP الخام — PTP/IP وUSB خلف واجهة واحدة حتى
/// يعمل منطق التحكم نفسه على الطريقتين.
protocol PTPTransacting: AnyObject {
    func transactRaw(operationCode: UInt16, parameters: [UInt32],
                     dataOut: Data?)
        async throws -> (data: Data, response: PTPOperationResponse)
}

extension PTPIPClient: PTPTransacting {}
extension USBCameraClient: PTPTransacting {}

/// جلسة تحكم كاميرا متصلة — المرحلة 09.
///
/// القاعدة: لا عملية ولا خاصية تُرسل إلا إن أعلنتها الكاميرا في
/// DeviceInfo، ولا قيمة تُكتب إلا من قائمة أعلنتها الكاميرا.
/// Canon EOS لا يقرأ خصائصه بعملية قراءة؛ قيمه وقوائمه تأتي من
/// أحداث GetEvent، فتُجمع هنا مرآةً وتُكتب بـ SetDevicePropValueEx.
/// كل هذا «يحتاج اختبار جهاز» حتى ينجح على جسم فعلي.
final class CameraControlSession: @unchecked Sendable {
    let deviceInfo: PTPDeviceInfo
    private let transactor: PTPTransacting
    private var canonValues: [UInt16: Int64] = [:]
    private var canonAllowed: [UInt16: [Int64]] = [:]
    private var canonModesStarted = false
    private(set) var liveViewActive = false

    init(deviceInfo: PTPDeviceInfo, transactor: PTPTransacting) {
        self.deviceInfo = deviceInfo
        self.transactor = transactor
    }

    var brandID: String? { deviceInfo.brandID }
    var capabilities: CameraCapabilities {
        CameraControlCapabilities.derive(deviceInfo: deviceInfo)
    }

    private func announced(_ opcode: UInt16) -> Bool {
        deviceInfo.operationsSupported.contains(opcode)
    }

    private func require(_ opcode: UInt16, _ what: String) throws {
        guard announced(opcode) else {
            throw CameraEngineError.unsupportedByCamera(what)
        }
    }

    private func transact(_ opcode: UInt16, parameters: [UInt32] = [],
                          dataOut: Data? = nil, what: String)
        async throws -> Data {
        try require(opcode, what)
        let result = try await transactor.transactRaw(
            operationCode: opcode, parameters: parameters, dataOut: dataOut)
        guard result.response.isOK else {
            throw CameraEngineError.protocolError(
                "\(what): \(result.response.code.arabicDescription)")
        }
        return result.data
    }

    // MARK: - قراءة التحكمات

    /// كل التحكمات التي أعلنتها الكاميرا فعلًا، بحالتها الحالية.
    /// خاصية تفشل قراءتها تُحذف من القائمة ولا تُعرض بقيمة مخترعة.
    func readControls() async -> [CameraControlState] {
        var states: [CameraControlState] = []
        if brandID == "canon",
           announced(CameraControlOpcode.canonGetEvent) {
            await pollCanonEvents()
            for kind in CameraControlKind.allCases {
                guard let code = CameraControlProperty.canon[kind],
                      let allowed = canonAllowed[code], !allowed.isEmpty
                else { continue }
                states.append(CameraControlState(
                    kind: kind, propertyCode: code,
                    currentRaw: canonValues[code],
                    options: allowed.map {
                        CameraControlOption(
                            raw: $0,
                            label: CameraControlFormatting.label(
                                kind: kind, raw: $0, source: .canonEventList))
                    },
                    isWritable: announced(CameraControlOpcode.canonSetPropValue),
                    source: .canonEventList))
            }
            if !states.isEmpty { return states }
        }
        guard announced(CameraControlOpcode.getDevicePropDesc) else {
            return states
        }
        for kind in CameraControlKind.allCases {
            guard let code = CameraControlProperty.standard[kind],
                  deviceInfo.devicePropertiesSupported.contains(code),
                  let data = try? await transact(
                    CameraControlOpcode.getDevicePropDesc,
                    parameters: [UInt32(code)], what: "وصف خاصية \(kind.arabicName)"),
                  let desc = try? PTPDevicePropDesc.parse(data)
            else { continue }
            states.append(CameraControlState(
                kind: kind, propertyCode: code,
                currentRaw: desc.currentRaw,
                options: desc.optionRaws.map {
                    CameraControlOption(
                        raw: $0,
                        label: CameraControlFormatting.label(
                            kind: kind, raw: $0, source: .standardProperty))
                },
                isWritable: desc.isWritable
                    && announced(CameraControlOpcode.setDevicePropValue),
                source: .standardProperty))
        }
        return states
    }

    /// كتابة قيمة من قائمة الكاميرا المعلنة فقط، ثم إعادة قراءة
    /// الحالة للتحقق — لا نجاح مُدّعى من مجرد قبول الأمر.
    func setControl(_ state: CameraControlState, raw: Int64)
        async throws -> [CameraControlState] {
        guard state.canChoose,
              state.options.contains(where: { $0.raw == raw }) else {
            throw CameraEngineError.unsupportedByCamera(
                "قيمة \(state.kind.arabicName) غير معلنة من الكاميرا")
        }
        switch state.source {
        case .canonEventList:
            let dataset = CanonEventParser.setPropDataset(
                propertyCode: state.propertyCode, raw: raw)
            _ = try await transact(
                CameraControlOpcode.canonSetPropValue,
                dataOut: dataset, what: "كتابة \(state.kind.arabicName)")
            await pollCanonEvents()
        case .standardProperty:
            // نوع البيانات من وصف الخاصية الحالي
            let descData = try await transact(
                CameraControlOpcode.getDevicePropDesc,
                parameters: [UInt32(state.propertyCode)],
                what: "وصف خاصية \(state.kind.arabicName)")
            let desc = try PTPDevicePropDesc.parse(descData)
            guard desc.isWritable,
                  let encoded = PTPValue.encode(raw, dataType: desc.dataType)
            else {
                throw CameraEngineError.unsupportedByCamera(
                    "خاصية \(state.kind.arabicName) للقراءة فقط")
            }
            _ = try await transact(
                CameraControlOpcode.setDevicePropValue,
                parameters: [UInt32(state.propertyCode)],
                dataOut: encoded, what: "كتابة \(state.kind.arabicName)")
        }
        return await readControls()
    }

    // MARK: - أحداث Canon

    /// بدء وضعي التحكم والأحداث عند Canon إن أُعلنا، ثم تفريغ
    /// الأحداث إلى مرآة القيم والقوائم. الفشل هنا لا يكسر الجلسة:
    /// التحكمات ببساطة لن تظهر.
    func pollCanonEvents() async {
        guard brandID == "canon",
              announced(CameraControlOpcode.canonGetEvent) else { return }
        if !canonModesStarted {
            canonModesStarted = true
            if announced(CameraControlOpcode.canonSetRemoteMode) {
                _ = try? await transact(
                    CameraControlOpcode.canonSetRemoteMode,
                    parameters: [1], what: "وضع تحكم Canon")
            }
            if announced(CameraControlOpcode.canonSetEventMode) {
                _ = try? await transact(
                    CameraControlOpcode.canonSetEventMode,
                    parameters: [1], what: "وضع أحداث Canon")
            }
        }
        // تفريغ محدود حتى لا تعلّق قائمة أحداث ضخمة الواجهة
        for _ in 0..<8 {
            guard let data = try? await transact(
                CameraControlOpcode.canonGetEvent, what: "أحداث Canon"),
                  !data.isEmpty else { return }
            let records = CanonEventParser.parse(data)
            if records.isEmpty { return }
            for record in records {
                guard let code32 = record.propertyCode,
                      code32 <= UInt32(UInt16.max) else { continue }
                let code = UInt16(code32)
                if record.eventCode == CanonEventParser.propValueChanged,
                   let value = record.valueRaw {
                    canonValues[code] = value
                }
                if record.eventCode == CanonEventParser.availListChanged,
                   !record.allowedRaws.isEmpty {
                    canonAllowed[code] = record.allowedRaws
                }
            }
        }
    }

    // MARK: - بث مباشر

    func startLiveView() async throws {
        guard capabilities.contains(.liveView) else {
            throw CameraEngineError.unsupportedByCamera("البث المباشر")
        }
        if brandID == "canon" {
            if announced(CameraControlOpcode.canonInitiateViewfinder) {
                _ = try await transact(
                    CameraControlOpcode.canonInitiateViewfinder,
                    what: "بدء بث Canon")
            }
        } else if brandID == "nikon" {
            _ = try await transact(
                CameraControlOpcode.nikonStartLiveView,
                what: "بدء بث Nikon")
            if announced(CameraControlOpcode.nikonDeviceReady) {
                // انتظار جاهزية محدود؛ المشغولية المؤقتة طبيعية بعد البدء
                for _ in 0..<20 {
                    let result = try await transactor.transactRaw(
                        operationCode: CameraControlOpcode.nikonDeviceReady,
                        parameters: [], dataOut: nil)
                    if result.response.isOK { break }
                    try await Task.sleep(nanoseconds: 50_000_000)
                }
            }
        }
        liveViewActive = true
    }

    /// إطار بث واحد JPEG كما أرسلته الكاميرا، أو nil إن لم يحمل
    /// الرد صورة صالحة — لا إطار بديل ولا صورة وهمية.
    func liveViewFrame() async throws -> Data? {
        guard liveViewActive else { return nil }
        let data: Data
        if brandID == "canon" {
            data = try await transact(
                CameraControlOpcode.canonGetViewfinderData,
                parameters: [0x0010_0000, 0, 0], what: "إطار بث Canon")
        } else if brandID == "nikon" {
            if announced(CameraControlOpcode.nikonGetLiveViewImageEx) {
                data = try await transact(
                    CameraControlOpcode.nikonGetLiveViewImageEx,
                    what: "إطار بث Nikon")
            } else {
                data = try await transact(
                    CameraControlOpcode.nikonGetLiveViewImg,
                    what: "إطار بث Nikon")
            }
        } else {
            throw CameraEngineError.unsupportedByCamera("البث المباشر")
        }
        return LiveViewFrameExtractor.extractJPEG(from: data)
    }

    func stopLiveView() async {
        guard liveViewActive else { return }
        liveViewActive = false
        if brandID == "canon",
           announced(CameraControlOpcode.canonTerminateViewfinder) {
            _ = try? await transact(
                CameraControlOpcode.canonTerminateViewfinder,
                what: "إيقاف بث Canon")
        } else if brandID == "nikon",
                  announced(CameraControlOpcode.nikonEndLiveView) {
            _ = try? await transact(
                CameraControlOpcode.nikonEndLiveView,
                what: "إيقاف بث Nikon")
        }
    }

    // MARK: - تركيز والتقاط

    /// نصف ضغطة/تشغيل تركيز بحسب ما أعلنته الكاميرا.
    func autofocus() async throws {
        if brandID == "canon",
           announced(CameraControlOpcode.canonRemoteReleaseOn) {
            _ = try await transact(
                CameraControlOpcode.canonRemoteReleaseOn,
                parameters: [1, 0], what: "تركيز Canon")
            if announced(CameraControlOpcode.canonRemoteReleaseOff) {
                _ = try? await transact(
                    CameraControlOpcode.canonRemoteReleaseOff,
                    parameters: [1], what: "تحرير تركيز Canon")
            }
            return
        }
        if brandID == "nikon", announced(CameraControlOpcode.nikonAfDrive) {
            _ = try await transact(
                CameraControlOpcode.nikonAfDrive, what: "تركيز Nikon")
            return
        }
        throw CameraEngineError.unsupportedByCamera("التشغيل عن بعد للتركيز")
    }

    var canAutofocus: Bool {
        (brandID == "canon"
            && announced(CameraControlOpcode.canonRemoteReleaseOn))
            || (brandID == "nikon"
                && announced(CameraControlOpcode.nikonAfDrive))
    }

    /// التقاط عن بعد. الصورة تُحفظ على بطاقة الكاميرا؛ اكتشاف
    /// الملف الجديد ونقله للجلسة مسؤولية المحرك بعد هذا الأمر.
    func capture() async throws {
        guard capabilities.contains(.remoteCapture) else {
            throw CameraEngineError.unsupportedByCamera("الالتقاط عن بعد")
        }
        if brandID == "canon",
           announced(CameraControlOpcode.canonRemoteReleaseOn) {
            _ = try await transact(
                CameraControlOpcode.canonRemoteReleaseOn,
                parameters: [3, 0], what: "التقاط Canon")
            if announced(CameraControlOpcode.canonRemoteReleaseOff) {
                _ = try? await transact(
                    CameraControlOpcode.canonRemoteReleaseOff,
                    parameters: [3], what: "تحرير غالق Canon")
            }
            return
        }
        if brandID == "canon",
           announced(CameraControlOpcode.canonRemoteRelease) {
            _ = try await transact(
                CameraControlOpcode.canonRemoteRelease,
                what: "التقاط Canon")
            return
        }
        if brandID == "nikon",
           announced(CameraControlOpcode.nikonCaptureRecInMedia) {
            _ = try await transact(
                CameraControlOpcode.nikonCaptureRecInMedia,
                what: "التقاط Nikon")
            return
        }
        // قياسي: InitiateCapture بلا معاملات تخزين/صيغة (افتراضي الكاميرا)
        _ = try await transact(
            CameraControlOpcode.initiateCapture,
            parameters: [0, 0], what: "الالتقاط عن بعد")
    }
}
