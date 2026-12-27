import XCTest
@testable import Wasla

/// اختبارات المرحلة 03: ترميز PTP/IP، تحليل مجموعات بيانات PTP،
/// تحليل FTP، قدرات مشتقة من إعلان الكاميرا، أدلة الطرازات،
/// وتحقق مدخلات/أمان. كلها محاكاة بروتوكول — لا كاميرا حقيقية،
/// ونجاحها لا يعني دعم طراز بعينه.
final class CameraEngineTests: XCTestCase {

    // MARK: - حزم PTP/IP

    func testPacketEncodeDecodeRoundTrip() throws {
        let packet = PTPIPPacket(type: .probeRequest, payload: Data([1, 2, 3, 4]))
        let encoded = packet.encoded()
        XCTAssertEqual(encoded.count, 12)
        // الطول الكلي little-endian في أول 4 بايتات
        XCTAssertEqual(Array(encoded.prefix(4)), [12, 0, 0, 0])
        let decoded = try PTPIPPacket.decode(from: encoded)
        XCTAssertEqual(decoded?.packet, packet)
        XCTAssertEqual(decoded?.consumed, 12)
    }

    func testPacketDecodeWaitsForMoreData() throws {
        let encoded = PTPIPPacket(type: .data, payload: Data(repeating: 7, count: 100)).encoded()
        XCTAssertNil(try PTPIPPacket.decode(from: encoded.prefix(20)))
        XCTAssertNil(try PTPIPPacket.decode(from: Data([1, 2])))
    }

    func testPacketDecodeRejectsAbsurdLength() {
        var bogus = Data()
        bogus.appendLE(UInt32(999_999_999))
        bogus.appendLE(UInt32(6))
        XCTAssertThrowsError(try PTPIPPacket.decode(from: bogus))
    }

    func testInitCommandRequestLayout() throws {
        let guid = (0..<16).map { UInt8($0) }
        let packet = PTPIPHandshake.initCommandRequest(guid: guid, friendlyName: "Wasla")
        XCTAssertEqual(packet.type, .initCommandRequest)
        XCTAssertEqual(Array(packet.payload.prefix(16)), guid)
        // الاسم UTF-16LE منتهٍ بصفر ثم نسخة 1.0
        var reader = PTPReader(data: packet.payload)
        _ = try reader.bytes(16)
        XCTAssertEqual(try reader.utf16NullTerminated(), "Wasla")
        XCTAssertEqual(try reader.u32(), 0x0001_0000)
    }

    func testInitCommandAckParsing() throws {
        var payload = Data()
        payload.appendLE(UInt32(42))
        payload.append(Data(repeating: 0xAB, count: 16))
        payload.appendUTF16LE("EOS R3", nullTerminated: true)
        payload.appendLE(UInt32(0x0001_0000))
        let ack = try PTPIPHandshake.parseInitCommandAck(payload)
        XCTAssertEqual(ack.connectionNumber, 42)
        XCTAssertEqual(ack.friendlyName, "EOS R3")
        XCTAssertEqual(ack.guid.count, 16)
    }

    func testOperationRequestLayout() throws {
        let request = PTPOperationRequest(
            operation: .getObject, transactionID: 9,
            parameters: [12345], expectsData: true)
        let packet = request.packet()
        XCTAssertEqual(packet.type, .operationRequest)
        var reader = PTPReader(data: packet.payload)
        XCTAssertEqual(try reader.u32(), 1) // 1 = لا بيانات أو بيانات داخلة (مواصفة PTP/IP)
        XCTAssertEqual(try reader.u16(), PTPOperation.getObject.rawValue)
        XCTAssertEqual(try reader.u32(), 9)
        XCTAssertEqual(try reader.u32(), 12345)
    }

    func testOperationResponseParsing() throws {
        var payload = Data()
        payload.appendLE(PTPResponseCode.ok.rawValue)
        payload.appendLE(UInt32(9))
        payload.appendLE(UInt32(777))
        let response = try PTPOperationResponse.parse(payload)
        XCTAssertTrue(response.isOK)
        XCTAssertEqual(response.transactionID, 9)
        XCTAssertEqual(response.parameters, [777])
    }

    // MARK: - مجموعات بيانات PTP

    private func ptpString(_ text: String) -> Data {
        var data = Data([UInt8(text.utf16.count + 1)])
        data.appendUTF16LE(text, nullTerminated: true)
        return data
    }

    private func u16Array(_ values: [UInt16]) -> Data {
        var data = Data()
        data.appendLE(UInt32(values.count))
        values.forEach { data.appendLE($0) }
        return data
    }

    func testDeviceInfoParsingAndCapabilities() throws {
        var data = Data()
        data.appendLE(UInt16(100))
        data.appendLE(UInt32(6)) // امتداد كانون تقريبي
        data.append(ptpString("Canon Inc."))
        data.appendLE(UInt16(0))
        data.append(u16Array([
            PTPOperation.getDeviceInfo.rawValue,
            PTPOperation.openSession.rawValue,
            PTPOperation.getStorageIDs.rawValue,
            PTPOperation.getStorageInfo.rawValue,
            PTPOperation.getObjectHandles.rawValue,
            PTPOperation.getObjectInfo.rawValue,
            PTPOperation.getObject.rawValue,
            PTPOperation.getThumb.rawValue,
        ]))
        data.append(u16Array([])) // أحداث
        data.append(u16Array([ptpBatteryLevelProperty]))
        data.append(u16Array([])) // صيغ التقاط
        data.append(u16Array([0x3801]))
        data.append(ptpString("Canon Inc."))
        data.append(ptpString("Canon EOS R3"))
        data.append(ptpString("1.7.1"))
        data.append(ptpString("123456789"))

        let info = try PTPDeviceInfo.parse(data)
        XCTAssertEqual(info.manufacturer, "Canon Inc.")
        XCTAssertEqual(info.model, "Canon EOS R3")
        XCTAssertEqual(info.serialNumber, "123456789")
        XCTAssertEqual(info.brandID, "canon")
        XCTAssertTrue(info.capabilities.contains(.browseCard))
        XCTAssertTrue(info.capabilities.contains(.fileTransfer))
        XCTAssertTrue(info.capabilities.contains(.batteryLevel))
        XCTAssertTrue(info.capabilities.contains(.storageInfo))
        // لم تعلن الكاميرا الالتقاط فلا قدرة مخترعة
        XCTAssertFalse(info.capabilities.contains(.remoteCapture))
        XCTAssertFalse(info.capabilities.contains(.liveView))
    }

    func testObjectInfoParsing() throws {
        var data = Data()
        data.appendLE(UInt32(0x00010001))
        data.appendLE(UInt16(0xB103)) // CR3 تقريبي
        data.appendLE(UInt16(0))
        data.appendLE(UInt32(25_000_000))
        data.appendLE(UInt16(0x3801))
        data.appendLE(UInt32(50_000))
        data.appendLE(UInt32(160)); data.appendLE(UInt32(120))
        data.appendLE(UInt32(6000)); data.appendLE(UInt32(4000))
        data.appendLE(UInt32(14))
        data.appendLE(UInt32(0))
        data.appendLE(UInt16(0)); data.appendLE(UInt32(0)); data.appendLE(UInt32(1))
        data.append(ptpString("IMG_0001.CR3"))
        data.append(ptpString("20261227T010203"))
        data.append(ptpString("20261227T010203"))

        let info = try PTPObjectInfo.parse(data)
        XCTAssertEqual(info.fileName, "IMG_0001.CR3")
        XCTAssertEqual(info.compressedSize, 25_000_000)
        XCTAssertFalse(info.isAssociation)
        XCTAssertNotNil(info.captureDate)
    }

    func testTruncatedDatasetThrowsNotCrashes() {
        XCTAssertThrowsError(try PTPDeviceInfo.parse(Data([1, 2, 3])))
        XCTAssertThrowsError(try PTPObjectInfo.parse(Data()))
        XCTAssertThrowsError(try PTPStorageInfo.parse(Data(repeating: 0, count: 5)))
    }

    func testPTPDateParsing() {
        XCTAssertNotNil(PTPDate.parse("20261227T235959"))
        XCTAssertNotNil(PTPDate.parse("20261227T235959Z"))
        XCTAssertNil(PTPDate.parse("ليس تاريخًا"))
        XCTAssertNil(PTPDate.parse(""))
    }

    // MARK: - FTP

    func testFTPReplyLineParsing() {
        XCTAssertEqual(FTPParsing.parseReplyLine("230 Login successful")?.code, 230)
        XCTAssertEqual(FTPParsing.parseReplyLine("230 Login successful")?.isFinal, true)
        XCTAssertEqual(FTPParsing.parseReplyLine("230-أهلًا")?.isFinal, false)
        XCTAssertNil(FTPParsing.parseReplyLine("بلا رمز"))
        XCTAssertNil(FTPParsing.parseReplyLine("23 قصير"))
    }

    func testPASVParsing() {
        let endpoint = FTPParsing.parsePASV(
            "227 Entering Passive Mode (192,168,1,50,19,136)")
        XCTAssertEqual(endpoint?.host, "192.168.1.50")
        XCTAssertEqual(endpoint?.port, 19 * 256 + 136)
        XCTAssertNil(FTPParsing.parsePASV("227 بلا أقواس"))
        XCTAssertNil(FTPParsing.parsePASV("(999,1,1,1,1,1)"))
    }

    func testEPSVParsing() {
        XCTAssertEqual(FTPParsing.parseEPSV(
            "229 Entering Extended Passive Mode (|||5000|)"), 5000)
        XCTAssertNil(FTPParsing.parseEPSV("229 (|||99999|)"))
    }

    func testMLSDParsing() {
        let file = FTPParsing.parseMLSDLine(
            "type=file;size=25000000;modify=20261227010203; IMG_0002.CR3",
            directory: "/DCIM/100CANON")
        XCTAssertEqual(file?.fileName, "IMG_0002.CR3")
        XCTAssertEqual(file?.fileSize, 25_000_000)
        XCTAssertEqual(file?.id, "ftp:/DCIM/100CANON/IMG_0002.CR3")
        XCTAssertTrue(file?.isRaw == true)
        XCTAssertNotNil(file?.captureDate)
        // مجلد لا يُعرض كملف
        XCTAssertNil(FTPParsing.parseMLSDLine(
            "type=dir;modify=20261227010203; 100CANON", directory: "/DCIM"))
    }

    func testLISTParsing() {
        let file = FTPParsing.parseLISTLine(
            "-rw-r--r-- 1 owner group 1234567 Dec 27 01:02 IMG_0003.NEF",
            directory: "/")
        XCTAssertEqual(file?.fileName, "IMG_0003.NEF")
        XCTAssertEqual(file?.fileSize, 1_234_567)
        XCTAssertNil(FTPParsing.parseLISTLine(
            "drwxr-xr-x 2 owner group 4096 Dec 27 01:02 DCIM", directory: "/"))
    }

    func testFTPPathSafety() {
        XCTAssertTrue(FTPParsing.isSafeRemotePath("/DCIM/IMG_1.CR3"))
        XCTAssertFalse(FTPParsing.isSafeRemotePath("/DCIM\r\nDELE x"))
        XCTAssertFalse(FTPParsing.isSafeRemotePath(""))
    }

    // MARK: - مدخلات وأمان

    func testHostValidation() {
        XCTAssertTrue(CameraInputValidation.isValidHost("192.168.1.50"))
        XCTAssertTrue(CameraInputValidation.isValidHost("camera.local"))
        XCTAssertFalse(CameraInputValidation.isValidHost("http://192.168.1.50"))
        XCTAssertFalse(CameraInputValidation.isValidHost("192.168.1.999"))
        XCTAssertFalse(CameraInputValidation.isValidHost("192.168.01.1"))
        XCTAssertFalse(CameraInputValidation.isValidHost("a b"))
        XCTAssertFalse(CameraInputValidation.isValidHost(""))
        XCTAssertFalse(CameraInputValidation.isValidHost("user@host"))
    }

    func testPrivateIPDetection() {
        XCTAssertTrue(CameraInputValidation.isPrivateIPv4("192.168.0.1"))
        XCTAssertTrue(CameraInputValidation.isPrivateIPv4("10.0.0.5"))
        XCTAssertTrue(CameraInputValidation.isPrivateIPv4("172.20.1.1"))
        XCTAssertFalse(CameraInputValidation.isPrivateIPv4("8.8.8.8"))
        XCTAssertFalse(CameraInputValidation.isPrivateIPv4("172.32.1.1"))
    }

    func testSafeFileNameBlocksTraversal() {
        XCTAssertEqual(CameraInputValidation.safeFileName("../../etc/passwd"), "passwd")
        XCTAssertEqual(CameraInputValidation.safeFileName("IMG_1.CR3"), "IMG_1.CR3")
        XCTAssertFalse(CameraInputValidation.safeFileName("..").contains(".."))
    }

    func testSecretStoreRoundTripAndDelete() throws {
        let store = InMemorySecretStore()
        try store.save(secret: "s3cret", account: "cam-1")
        XCTAssertEqual(store.read(account: "cam-1"), "s3cret")
        try store.save(secret: "", account: "cam-1")
        XCTAssertNil(store.read(account: "cam-1"))
        try store.save(secret: "x", account: "cam-2")
        store.delete(account: "cam-2")
        XCTAssertNil(store.read(account: "cam-2"))
    }

    func testClientGUIDStable() {
        let defaults = UserDefaults(suiteName: "wasla-test-guid")!
        defaults.removeObject(forKey: "wasla.ptpClientGUID")
        let first = PTPClientIdentity.guid(defaults: defaults)
        let second = PTPClientIdentity.guid(defaults: defaults)
        XCTAssertEqual(first.count, 16)
        XCTAssertEqual(first, second)
    }

    // MARK: - كتالوج وأدلة

    func testCatalogCoversAllRequiredBrands() {
        let ids = Set(CameraBrandCatalog.all.map(\.id))
        for required in ["canon", "nikon", "sony", "fujifilm",
                         "panasonic", "om-system", "leica", "pentax"] {
            XCTAssertTrue(ids.contains(required), "ماركة مفقودة: \(required)")
        }
        // لا ماركة مدعومة دون اختبار جهاز
        for brand in CameraBrandCatalog.all {
            XCTAssertNotEqual(brand.status.rawValue, "مدعوم")
        }
        XCTAssertTrue(RawFormat.isRaw(extension: "PEF"))
        XCTAssertEqual(RawFormat.brandID(forExtension: "PEF"), "pentax")
    }

    func testGuidesCoverPriorityAndBrands() {
        let guideIDs = Set(CameraGuides.all.map(\.id))
        for required in ["canon-r3", "canon-r6",
                         "canon-1dx-mark-ii", "canon-5d-mark-iv",
                         "nikon", "sony", "fujifilm", "panasonic",
                         "om-system", "leica", "pentax"] {
            XCTAssertTrue(guideIDs.contains(required), "دليل مفقود: \(required)")
        }
        for guide in CameraGuides.all {
            XCTAssertFalse(guide.steps.isEmpty, guide.id)
            XCTAssertFalse(guide.transports.isEmpty, guide.id)
        }
        // الأولوية بترتيبها: R3 ثم R6 ثم الطرازان المؤكدان من EXIF
        XCTAssertEqual(CameraGuides.priority.map(\.id),
                       ["canon-r3", "canon-r6",
                        "canon-1dx-mark-ii", "canon-5d-mark-iv"])
        // 1D X Mark II: Ethernet/FTP وUSB، بلا واي فاي مدمج
        let oneDX = CameraGuides.priority.first { $0.id == "canon-1dx-mark-ii" }
        XCTAssertEqual(oneDX?.transports, [.ftp, .usb])
        XCTAssertTrue(oneDX?.steps.joined().contains("لا واي فاي مدمج") == true)
        XCTAssertTrue(oneDX?.notes.joined().contains("مؤكد من EXIF") == true)
        // 5D Mark IV: واي فاي مدمج وUSB وGPS
        let fiveD = CameraGuides.priority.first { $0.id == "canon-5d-mark-iv" }
        XCTAssertEqual(fiveD?.transports, [.ptpIP, .usb])
        XCTAssertTrue(fiveD?.steps.joined().contains("GPS") == true)
        XCTAssertTrue(fiveD?.notes.joined().contains("مؤكد من EXIF") == true)
        // أجسام الأولوية نفس الطرازات وبنفس الترتيب
        XCTAssertEqual(PriorityCameras.usersBodies.map(\.name),
                       ["Canon EOS R3", "Canon EOS R6",
                        "Canon EOS-1D X Mark II", "Canon EOS 5D Mark IV"])
    }

    func testTransportDefaults() {
        XCTAssertEqual(CameraTransportKind.ptpIP.defaultPort, 15740)
        XCTAssertEqual(CameraTransportKind.ftp.defaultPort, 21)
        XCTAssertEqual(CameraTransportKind.ftps.defaultPort, 990)
        XCTAssertTrue(CameraTransportKind.ftp.needsCredentials)
        XCTAssertFalse(CameraTransportKind.ptpIP.needsCredentials)
        XCTAssertFalse(CameraTransportKind.ftp.isEncrypted)
        XCTAssertTrue(CameraTransportKind.ftps.isEncrypted)
    }

    func testSavedCameraRecordDefaults() {
        let record = SavedCameraRecord(
            name: "R3", brandID: "canon", transportRaw: "ptp-ip",
            host: "192.168.1.50", port: 15740)
        XCTAssertEqual(record.transport, .ptpIP)
        XCTAssertFalse(record.autoReconnect)
        XCTAssertNil(record.lastConnectedAt)
    }

    func testUSBBrandGuess() {
        XCTAssertEqual(USBCameraClient.brandID(fromName: "Canon EOS R3"), "canon")
        XCTAssertEqual(USBCameraClient.brandID(fromName: "NIKON Z 9"), "nikon")
        XCTAssertNil(USBCameraClient.brandID(fromName: "جهاز مجهول"))
    }
}
