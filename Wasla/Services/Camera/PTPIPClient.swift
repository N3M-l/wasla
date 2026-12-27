import Foundation

/// عميل PTP/IP حقيقي (CIPA DC-005): قناتا TCP على المنفذ 15740 —
/// أوامر/بيانات وأحداث — مصافحة GUID، جلسة PTP، معلومات جهاز وبطارية
/// وتخزين، تصفح بطاقة، ونقل ملف إلى القرص على دفعات مع تحقق الحجم.
///
/// حدود صدق: بعض الأجسام (خصوصًا عند وضع «الاتصال بهاتف») تطلب
/// اقترانًا خاصًا بالشركة فوق القياسي أو ترفض عملاء غير تطبيقها.
/// هذا العميل يتكلم القياسي فقط، وحالة كل موديل «يحتاج اختبار جهاز»
/// حتى ينجح اتصال وتصفح ونقل على الجسم الفعلي.
final class PTPIPClient: @unchecked Sendable {
    private var commandConnection: TCPConnection?
    private var eventConnection: TCPConnection?
    private var transactionID: UInt32 = 0
    private let sessionID: UInt32 = 1
    private(set) var deviceInfo: PTPDeviceInfo?
    private(set) var friendlyName: String = ""

    var isConnected: Bool { commandConnection != nil && deviceInfo != nil }

    func connect(host: String, port: Int = 15740) async throws -> ConnectedCameraInfo {
        guard CameraInputValidation.isValidHost(host) else {
            throw CameraEngineError.invalidHost(host)
        }
        guard CameraInputValidation.isValidPort(port) else {
            throw CameraEngineError.invalidPort(port)
        }
        disconnect()

        let command = TCPConnection(host: host, port: port)
        commandConnection = command
        do {
            try await command.connect(timeout: 10)
            let request = PTPIPHandshake.initCommandRequest(
                guid: PTPClientIdentity.guid(), friendlyName: "Wasla")
            try await command.send(request.encoded())
            let ackPacket = try await receivePacket(on: command, timeout: 10)
            switch ackPacket.type {
            case .initCommandAck:
                let ack = try PTPIPHandshake.parseInitCommandAck(ackPacket.payload)
                friendlyName = ack.friendlyName
                // قناة الأحداث تربط بالاتصال برقم الاتصال نفسه
                let event = TCPConnection(host: host, port: port)
                eventConnection = event
                try await event.connect(timeout: 10)
                try await event.send(
                    PTPIPHandshake.initEventRequest(connectionNumber: ack.connectionNumber).encoded())
                let eventAck = try await receivePacket(on: event, timeout: 10)
                guard eventAck.type == .initEventAck else {
                    throw CameraEngineError.handshakeRejected(
                        "قناة الأحداث ردت بحزمة \(eventAck.type.rawValue) بدل قبول")
                }
            case .initFail:
                let reason = PTPIPHandshake.parseInitFail(ackPacket.payload)
                throw CameraEngineError.handshakeRejected(
                    reason.map { "رمز الرفض \($0) — قد تطلب الكاميرا اقترانًا من قائمتها أولًا" }
                        ?? "رفض دون سبب معلن")
            default:
                throw CameraEngineError.protocolError(
                    "حزمة \(ackPacket.type.rawValue) غير متوقعة أثناء المصافحة")
            }

            // معلومات الجهاز قبل فتح الجلسة أو بعده بحسب الجسم؛ القياسي
            // يسمح بـ GetDeviceInfo دون جلسة، وبعض الأجسام تطلب الجلسة أولًا.
            var info: PTPDeviceInfo?
            if let data = try? await transact(.getDeviceInfo, parameters: [], expectsData: true) {
                info = try? PTPDeviceInfo.parse(data)
            }
            let openResponse = try await transactResponse(
                .openSession, parameters: [sessionID], expectsData: false)
            guard openResponse.isOK else {
                throw CameraEngineError.handshakeRejected(openResponse.code.arabicDescription)
            }
            if info == nil {
                let data = try await transact(.getDeviceInfo, parameters: [], expectsData: true)
                info = try PTPDeviceInfo.parse(data)
            }
            guard let deviceInfo = info else {
                throw CameraEngineError.protocolError("تعذّر قراءة معلومات الجهاز")
            }
            self.deviceInfo = deviceInfo

            var battery: Int?
            if deviceInfo.capabilities.contains(.batteryLevel) {
                battery = await readBatteryPercent()
            }
            var storageText: String?
            if deviceInfo.capabilities.contains(.storageInfo) {
                storageText = await readStorageDescription()
            }

            let model = deviceInfo.model.isEmpty ? friendlyName : deviceInfo.model
            return ConnectedCameraInfo(
                displayName: model.isEmpty ? host : model,
                manufacturer: deviceInfo.manufacturer.isEmpty ? nil : deviceInfo.manufacturer,
                model: deviceInfo.model.isEmpty ? nil : deviceInfo.model,
                serialNumber: deviceInfo.serialNumber.isEmpty ? nil : deviceInfo.serialNumber,
                firmwareVersion: deviceInfo.deviceVersion.isEmpty ? nil : deviceInfo.deviceVersion,
                transport: .ptpIP, host: host,
                capabilities: CameraControlCapabilities.derive(deviceInfo: deviceInfo),
                batteryPercent: battery,
                storageDescription: storageText)
        } catch {
            disconnect()
            throw error
        }
    }

    func disconnect() {
        commandConnection?.close()
        eventConnection?.close()
        commandConnection = nil
        eventConnection = nil
        deviceInfo = nil
    }

    /// تصفح البطاقة: كل وحدات التخزين، مقابض الصور فقط، معلومات كل ملف.
    /// حد أعلى صريح حتى لا تعلّق بطاقة ضخمة الواجهة؛ يُبلَّغ عنه للمستدعي.
    func listFiles(limit: Int = 2000,
                   progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in })
        async throws -> (files: [CameraFileInfo], truncated: Bool) {
        guard let deviceInfo else { throw CameraEngineError.notConnected }
        guard deviceInfo.capabilities.contains(.browseCard) else {
            throw CameraEngineError.unsupportedByCamera("تصفح البطاقة عبر PTP")
        }
        let storageData = try await transact(.getStorageIDs, parameters: [], expectsData: true)
        var storageReader = PTPReader(data: storageData)
        let storageIDs = try storageReader.u32Array()

        var files: [CameraFileInfo] = []
        var truncated = false
        for storageID in storageIDs {
            // صيغة 0 = كل الصيغ، مقبض أب 0xFFFFFFFF = الجذر وكل المجلدات
            let handlesData = try await transact(
                .getObjectHandles,
                parameters: [storageID, 0, 0xFFFF_FFFF], expectsData: true)
            var handlesReader = PTPReader(data: handlesData)
            let handles = try handlesReader.u32Array()
            for (index, handle) in handles.enumerated() {
                if Task.isCancelled { throw CameraEngineError.cancelled }
                if files.count >= limit { truncated = true; break }
                progress(index + 1, handles.count)
                guard let infoData = try? await transact(
                    .getObjectInfo, parameters: [handle], expectsData: true),
                      let object = try? PTPObjectInfo.parse(infoData),
                      !object.isAssociation, !object.fileName.isEmpty else {
                    continue
                }
                let format = (object.fileName as NSString).pathExtension.uppercased()
                files.append(CameraFileInfo(
                    id: "ptp:\(handle)",
                    fileName: CameraInputValidation.safeFileName(object.fileName),
                    fileSize: Int64(object.compressedSize),
                    format: format,
                    captureDate: object.captureDate))
            }
            if truncated { break }
        }
        files.sort { ($0.captureDate ?? .distantPast) > ($1.captureDate ?? .distantPast) }
        return (files, truncated)
    }

    /// نقل ملف واحد إلى ملف مؤقت على القرص على دفعات، مع تحقق أن
    /// الحجم المستلم يساوي المعلن قبل إعلان النجاح. الأصل على الكاميرا
    /// لا يُعدَّل ولا يُحذف.
    func download(file: CameraFileInfo, to destination: URL,
                  progress: @escaping @Sendable (Int64, Int64) -> Void = { _, _ in })
        async throws {
        guard let deviceInfo else { throw CameraEngineError.notConnected }
        guard deviceInfo.capabilities.contains(.fileTransfer) else {
            throw CameraEngineError.unsupportedByCamera("نقل الملفات عبر PTP")
        }
        guard file.id.hasPrefix("ptp:"),
              let handle = UInt32(file.id.dropFirst(4)) else {
            throw CameraEngineError.protocolError("معرّف ملف PTP غير صالح")
        }
        let received = try await transactToFile(
            .getObject, parameters: [handle], destination: destination,
            expectedSize: file.fileSize, progress: progress)
        if file.fileSize > 0, received != file.fileSize {
            try? FileManager.default.removeItem(at: destination)
            throw CameraEngineError.sizeMismatch(
                name: file.fileName, expected: file.fileSize, received: received)
        }
    }

    // MARK: - داخلي

    private func readBatteryPercent() async -> Int? {
        guard let data = try? await transact(
            .getDevicePropValue, parameters: [UInt32(ptpBatteryLevelProperty)],
            expectsData: true), !data.isEmpty else { return nil }
        // القيمة غالبًا UInt8 نسبة؛ بعض الأجسام ترسل UInt16
        let value = data.count >= 2
            ? Int(data[0]) | (Int(data[1]) << 8)
            : Int(data[0])
        return (0...100).contains(value) ? value : nil
    }

    private func readStorageDescription() async -> String? {
        guard let idsData = try? await transact(.getStorageIDs, parameters: [], expectsData: true)
        else { return nil }
        var reader = PTPReader(data: idsData)
        guard let ids = try? reader.u32Array(), let first = ids.first,
              let infoData = try? await transact(
                .getStorageInfo, parameters: [first], expectsData: true),
              let info = try? PTPStorageInfo.parse(infoData) else { return nil }
        let freeGB = Double(info.freeSpaceBytes) / 1_000_000_000
        let totalGB = Double(info.maxCapacity) / 1_000_000_000
        let label = info.volumeLabel.isEmpty ? info.description : info.volumeLabel
        let prefix = label.isEmpty ? "البطاقة" : label
        return String(format: "%@: متاح %.1f من %.1f GB", prefix, freeGB, totalGB)
    }

    private func nextTransactionID() -> UInt32 {
        transactionID &+= 1
        if transactionID == 0 { transactionID = 1 }
        return transactionID
    }

    /// معاملة ببيانات قادمة تُجمع في الذاكرة — للردود الصغيرة فقط
    /// (معلومات جهاز/ملف/تخزين)، لا لنقل الصور.
    private func transact(_ operation: PTPOperation, parameters: [UInt32],
                          expectsData: Bool) async throws -> Data {
        let result = try await perform(operation, parameters: parameters,
                                       expectsData: expectsData) { _ in }
        guard result.response.isOK else {
            throw CameraEngineError.protocolError(result.response.code.arabicDescription)
        }
        return result.data
    }

    private func transactResponse(_ operation: PTPOperation, parameters: [UInt32],
                                  expectsData: Bool) async throws -> PTPOperationResponse {
        try await perform(operation, parameters: parameters,
                          expectsData: expectsData) { _ in }.response
    }

    private func transactToFile(_ operation: PTPOperation, parameters: [UInt32],
                                destination: URL, expectedSize: Int64,
                                progress: @escaping @Sendable (Int64, Int64) -> Void)
        async throws -> Int64 {
        try? FileManager.default.removeItem(at: destination)
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        var written: Int64 = 0
        do {
            _ = try await perform(operation, parameters: parameters, expectsData: true) { chunk in
                try handle.write(contentsOf: chunk)
                written += Int64(chunk.count)
                progress(written, expectedSize)
            }
            try handle.close()
            return written
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    /// معاملة خام بكود عملية أيًا كان (قياسي أو ماركة) — للتحكم
    /// في المرحلة 09. البيانات الخارجة تُرسل StartData/Data/EndData
    /// بعد الطلب كما في مواصفة PTP/IP.
    func transactRaw(operationCode: UInt16, parameters: [UInt32] = [],
                     dataOut: Data? = nil)
        async throws -> (data: Data, response: PTPOperationResponse) {
        try await perform(operationCode: operationCode,
                          parameters: parameters,
                          expectsData: dataOut == nil,
                          dataOut: dataOut) { _ in }
    }

    /// تحديث بطارية ومساحة من الكاميرا نفسها؛ nil إن لم تعلنهما.
    func refreshBatteryAndStorage() async -> (battery: Int?, storage: String?) {
        var battery: Int?
        var storage: String?
        if deviceInfo?.capabilities.contains(.batteryLevel) == true {
            battery = await readBatteryPercent()
        }
        if deviceInfo?.capabilities.contains(.storageInfo) == true {
            storage = await readStorageDescription()
        }
        return (battery, storage)
    }

    /// قلب المعاملة: طلب ← (StartData ← Data* ← EndData) ← رد.
    /// البيانات تُسلَّم على دفعات للمستهلك فلا تُحمل صورة كاملة بالذاكرة.
    private func perform(_ operation: PTPOperation, parameters: [UInt32],
                         expectsData: Bool,
                         consume: (Data) throws -> Void)
        async throws -> (data: Data, response: PTPOperationResponse) {
        try await perform(operationCode: operation.rawValue,
                          parameters: parameters,
                          expectsData: expectsData,
                          dataOut: nil, consume: consume)
    }

    private func perform(operationCode: UInt16, parameters: [UInt32],
                         expectsData: Bool, dataOut: Data?,
                         consume: (Data) throws -> Void)
        async throws -> (data: Data, response: PTPOperationResponse) {
        guard let connection = commandConnection else {
            throw CameraEngineError.notConnected
        }
        let tid = nextTransactionID()
        let request = PTPOperationRequest(
            operationCode: operationCode, transactionID: tid,
            parameters: parameters,
            dataPhase: dataOut == nil ? .noDataOrDataIn : .dataOut)
        try await connection.send(request.packet().encoded())
        if let dataOut {
            var startPayload = Data()
            startPayload.appendLE(tid)
            startPayload.appendLE(UInt32(dataOut.count))
            startPayload.appendLE(UInt32(0))
            try await connection.send(
                PTPIPPacket(type: .startData, payload: startPayload).encoded())
            var endPayload = Data()
            endPayload.appendLE(tid)
            endPayload.append(dataOut)
            try await connection.send(
                PTPIPPacket(type: .endData, payload: endPayload).encoded())
        }

        var collected = Data()
        var declaredTotal: UInt64?
        var receivedTotal: UInt64 = 0
        while true {
            if Task.isCancelled {
                // إلغاء PTP/IP صريح ثم إغلاق: لا نترك الكاميرا بنصف معاملة
                var cancelPayload = Data()
                cancelPayload.appendLE(tid)
                try? await connection.send(
                    PTPIPPacket(type: .cancel, payload: cancelPayload).encoded())
                disconnect()
                throw CameraEngineError.cancelled
            }
            let packet = try await receivePacket(on: connection, timeout: 30)
            switch packet.type {
            case .startData:
                var reader = PTPReader(data: packet.payload)
                _ = try reader.u32() // معرّف المعاملة
                declaredTotal = try reader.u64()
            case .data, .endData:
                var reader = PTPReader(data: packet.payload)
                _ = try reader.u32()
                let chunk = packet.payload.subdata(in: 4..<packet.payload.count)
                receivedTotal += UInt64(chunk.count)
                if declaredTotal == nil || declaredTotal! <= 8 * 1024 * 1024 {
                    collected.append(chunk)
                }
                try consume(chunk)
                if packet.type == .endData {
                    // الرد يلي نهاية البيانات
                    continue
                }
            case .operationResponse:
                let response = try PTPOperationResponse.parse(packet.payload)
                guard response.transactionID == tid else {
                    throw CameraEngineError.protocolError(
                        "رد بمعرّف معاملة مختلف (\(response.transactionID) بدل \(tid))")
                }
                if let declaredTotal, declaredTotal != receivedTotal,
                   response.isOK, expectsData {
                    throw CameraEngineError.protocolError(
                        "بيانات ناقصة: وصل \(receivedTotal) من \(declaredTotal) بايت")
                }
                return (collected, response)
            case .event:
                continue // حدث على قناة الأوامر: نتجاهله هنا
            default:
                throw CameraEngineError.protocolError(
                    "حزمة \(packet.type.rawValue) غير متوقعة أثناء عملية 0x\(String(operationCode, radix: 16, uppercase: true))")
            }
        }
    }

    private func receivePacket(on connection: TCPConnection,
                               timeout: TimeInterval) async throws -> PTPIPPacket {
        let header = try await connection.receiveExact(8, timeout: timeout)
        var reader = PTPReader(data: header)
        let length = try reader.u32()
        let rawType = try reader.u32()
        guard length >= 8, length <= 64 * 1024 * 1024 else {
            throw CameraEngineError.protocolError("طول حزمة PTP/IP غير معقول: \(length)")
        }
        guard let type = PTPIPPacketType(rawValue: rawType) else {
            throw CameraEngineError.protocolError("نوع حزمة PTP/IP مجهول: \(rawType)")
        }
        let payload = length > 8
            ? try await connection.receiveExact(Int(length) - 8, timeout: timeout)
            : Data()
        return PTPIPPacket(type: type, payload: payload)
    }
}
