import XCTest
@testable import Wasla

/// اختبارات تحكم الكاميرا — المرحلة 09. منطق نقي: اشتقاق قدرات
/// من إعلان الكاميرا، فك وصف خاصية وأحداث Canon، استخراج إطار
/// بث، تنسيق قيم، مؤقت، وفرق ملفات الالتقاط. لا جهاز هنا، فلا
/// ادعاء دعم طراز؛ النجاح يعني صحة الترميز والحالة فقط.
final class CameraControlTests: XCTestCase {

    private func deviceInfo(manufacturer: String, model: String,
                            operations: [UInt16],
                            properties: [UInt16] = []) -> PTPDeviceInfo {
        var info = PTPDeviceInfo()
        info.manufacturer = manufacturer
        info.model = model
        info.operationsSupported = operations
        info.devicePropertiesSupported = properties
        return info
    }

    // MARK: - اشتقاق القدرات

    func testCanonCapabilitiesFromAnnouncedOperations() {
        let info = deviceInfo(
            manufacturer: "Canon Inc.", model: "Canon EOS R3",
            operations: [
                CameraControlOpcode.canonGetViewfinderData,
                CameraControlOpcode.canonRemoteReleaseOn,
                CameraControlOpcode.canonSetPropValue,
                CameraControlOpcode.canonGetEvent,
            ])
        let caps = CameraControlCapabilities.derive(deviceInfo: info)
        XCTAssertTrue(caps.contains(.liveView))
        XCTAssertTrue(caps.contains(.remoteCapture))
        XCTAssertTrue(caps.contains(.exposureSettings))
        XCTAssertTrue(caps.contains(.focusControl))
    }

    func testCanonWithoutViewfinderGetsNoLiveView() {
        let info = deviceInfo(
            manufacturer: "Canon Inc.", model: "Canon EOS 5D Mark IV",
            operations: [CameraControlOpcode.canonRemoteRelease])
        let caps = CameraControlCapabilities.derive(deviceInfo: info)
        XCTAssertFalse(caps.contains(.liveView))
        XCTAssertTrue(caps.contains(.remoteCapture))
    }

    func testNikonLiveViewNeedsStartAndFrameOperations() {
        let full = deviceInfo(
            manufacturer: "Nikon Corporation", model: "Z 9",
            operations: [
                CameraControlOpcode.nikonStartLiveView,
                CameraControlOpcode.nikonGetLiveViewImageEx,
                CameraControlOpcode.nikonCaptureRecInMedia,
                CameraControlOpcode.nikonAfDrive,
            ])
        let caps = CameraControlCapabilities.derive(deviceInfo: full)
        XCTAssertTrue(caps.contains(.liveView))
        XCTAssertTrue(caps.contains(.remoteCapture))
        XCTAssertTrue(caps.contains(.focusControl))

        let startOnly = deviceInfo(
            manufacturer: "Nikon Corporation", model: "Z 9",
            operations: [CameraControlOpcode.nikonStartLiveView])
        XCTAssertFalse(
            CameraControlCapabilities.derive(deviceInfo: startOnly)
                .contains(.liveView))
    }

    func testSonyLikeCodesDoNotClaimLiveView() {
        // أكواد مشابهة رقميًا لا تعني بروتوكول بث منفذًا
        let info = deviceInfo(
            manufacturer: "Sony Corporation", model: "ILCE-7M4",
            operations: [
                CameraControlOpcode.canonGetViewfinderData,
                CameraControlOpcode.nikonStartLiveView,
                CameraControlOpcode.nikonGetLiveViewImageEx,
                CameraControlOpcode.initiateCapture,
            ])
        let caps = CameraControlCapabilities.derive(deviceInfo: info)
        XCTAssertFalse(caps.contains(.liveView))
        XCTAssertTrue(caps.contains(.remoteCapture))
    }

    func testStandardExposureCapabilityFromProperties() {
        let info = deviceInfo(
            manufacturer: "OM Digital", model: "OM-1",
            operations: [CameraControlOpcode.getDevicePropDesc],
            properties: [CameraControlProperty.standard[.iso]!])
        XCTAssertTrue(CameraControlCapabilities.derive(deviceInfo: info)
            .contains(.exposureSettings))
    }

    // MARK: - وصف خاصية قياسية

    private func propDesc(code: UInt16, dataType: UInt16, getSet: UInt8,
                          defaultValue: Int64, current: Int64,
                          formFlag: UInt8,
                          formValues: [Int64]) -> Data {
        var data = Data()
        data.appendLE(code)
        data.appendLE(dataType)
        data.append(getSet)
        data.append(PTPValue.encode(defaultValue, dataType: dataType)!)
        data.append(PTPValue.encode(current, dataType: dataType)!)
        data.append(formFlag)
        if formFlag == 2 {
            data.appendLE(UInt16(formValues.count))
        }
        for value in formValues {
            data.append(PTPValue.encode(value, dataType: dataType)!)
        }
        return data
    }

    func testDevicePropDescEnumeration() throws {
        let data = propDesc(
            code: 0x500F, dataType: 6, getSet: 1,
            defaultValue: 100, current: 400, formFlag: 2,
            formValues: [100, 200, 400, 800])
        let desc = try PTPDevicePropDesc.parse(data)
        XCTAssertEqual(desc.propertyCode, 0x500F)
        XCTAssertTrue(desc.isWritable)
        XCTAssertEqual(desc.currentRaw, 400)
        XCTAssertEqual(desc.optionRaws, [100, 200, 400, 800])
    }

    func testDevicePropDescSignedRange() throws {
        // تعويض تعريض INT16 بأجزاء من ألف EV
        let data = propDesc(
            code: 0x5010, dataType: 3, getSet: 1,
            defaultValue: 0, current: -333, formFlag: 1,
            formValues: [-3000, 3000, 333])
        let desc = try PTPDevicePropDesc.parse(data)
        XCTAssertEqual(desc.currentRaw, -333)
        XCTAssertEqual(desc.range?.min, -3000)
        XCTAssertEqual(desc.range?.max, 3000)
        XCTAssertEqual(desc.optionRaws.first, -3000)
        XCTAssertLessThanOrEqual(desc.optionRaws.count, 256)
    }

    func testDevicePropDescTruncatedThrows() {
        XCTAssertThrowsError(try PTPDevicePropDesc.parse(Data([0x0F, 0x50])))
        let data = propDesc(
            code: 0x500F, dataType: 6, getSet: 0,
            defaultValue: 100, current: 100, formFlag: 2,
            formValues: [100, 200])
        XCTAssertThrowsError(
            try PTPDevicePropDesc.parse(data.dropLast(3)))
    }

    func testPTPValueSignedRoundTrip() {
        for (value, type) in [(Int64(-1), UInt16(1)), (-12345, 3),
                              (-2_000_000, 5), (400, 6), (255, 2)] {
            let encoded = PTPValue.encode(value, dataType: type)
            XCTAssertNotNil(encoded)
            XCTAssertEqual(PTPValue.decode(encoded!, dataType: type), value)
        }
        XCTAssertNil(PTPValue.encode(1, dataType: 99))
        XCTAssertNil(PTPValue.decode(Data([1]), dataType: 6))
    }

    // MARK: - أحداث Canon

    private func canonRecord(code: UInt32, body: Data) -> Data {
        var data = Data()
        data.appendLE(UInt32(8 + body.count))
        data.appendLE(code)
        data.append(body)
        return data
    }

    func testCanonEventParsing() {
        var propBody = Data()
        propBody.appendLE(UInt32(0xD103)) // ISO
        propBody.appendLE(UInt32(72))
        var listBody = Data()
        listBody.appendLE(UInt32(0xD103))
        listBody.appendLE(UInt32(1)) // نوع قائمة
        listBody.appendLE(UInt32(3))
        for value in [UInt32(64), 72, 80] { listBody.appendLE(value) }
        var objectBody = Data()
        objectBody.appendLE(UInt32(0x1234))
        var data = Data()
        data.append(canonRecord(code: CanonEventParser.propValueChanged,
                                body: propBody))
        data.append(canonRecord(code: CanonEventParser.availListChanged,
                                body: listBody))
        data.append(canonRecord(code: CanonEventParser.objectAddedEx,
                                body: objectBody))
        data.appendLE(UInt32(0)) // نهاية

        let records = CanonEventParser.parse(data)
        XCTAssertEqual(records.count, 3)
        XCTAssertEqual(records[0].propertyCode, 0xD103)
        XCTAssertEqual(records[0].valueRaw, 72)
        XCTAssertEqual(records[1].allowedRaws, [64, 72, 80])
        XCTAssertEqual(records[2].objectHandle, 0x1234)
    }

    func testCanonEventMalformedStopsCleanly() {
        var data = Data()
        data.appendLE(UInt32(9999)) // طول أكبر من البيانات
        data.appendLE(CanonEventParser.propValueChanged)
        XCTAssertTrue(CanonEventParser.parse(data).isEmpty)
        XCTAssertTrue(CanonEventParser.parse(Data()).isEmpty)
        XCTAssertTrue(CanonEventParser.parse(Data([1, 2, 3])).isEmpty)
    }

    func testCanonSetPropDataset() {
        let dataset = CanonEventParser.setPropDataset(
            propertyCode: 0xD103, raw: 72)
        XCTAssertEqual(dataset.count, 12)
        var reader = PTPReader(data: dataset)
        XCTAssertEqual(try? reader.u32(), 12)
        XCTAssertEqual(try? reader.u32(), 0xD103)
        XCTAssertEqual(try? reader.u32(), 72)
    }

    // MARK: - إطار بث

    func testLiveViewJPEGExtraction() {
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 0xFF, 0xD9])
        // Canon: مقاطع قبل الصورة
        var canon = Data(repeating: 0x00, count: 16)
        canon.append(jpeg)
        canon.append(Data(repeating: 0x00, count: 8))
        XCTAssertEqual(LiveViewFrameExtractor.extractJPEG(from: canon), jpeg)
        // Nikon: ترويسة معلومات ثم JPEG
        var nikon = Data(repeating: 0xAB, count: 384)
        nikon.append(jpeg)
        XCTAssertEqual(LiveViewFrameExtractor.extractJPEG(from: nikon), jpeg)
        XCTAssertNil(LiveViewFrameExtractor.extractJPEG(
            from: Data(repeating: 0x11, count: 64)))
        XCTAssertNil(LiveViewFrameExtractor.extractJPEG(
            from: Data([0xFF, 0xD8, 0x00, 0x01])))
    }

    // MARK: - تنسيق ومؤقت وفرق التقاط

    func testFormattingLabels() {
        XCTAssertEqual(CameraControlFormatting.label(
            kind: .iso, raw: 3200, source: .standardProperty), "ISO 3200")
        XCTAssertEqual(CameraControlFormatting.label(
            kind: .aperture, raw: 280, source: .standardProperty), "f/2.8")
        XCTAssertEqual(CameraControlFormatting.shutterLabel(raw: 2500),
                       "1/40")
        XCTAssertEqual(CameraControlFormatting.shutterLabel(raw: 200_000),
                       "2.0\"")
        XCTAssertEqual(CameraControlFormatting.label(
            kind: .exposureBias, raw: -667, source: .standardProperty),
            "-0.7 EV")
        // Canon: رمز صريح لا اسم مخترع
        XCTAssertEqual(CameraControlFormatting.label(
            kind: .iso, raw: 72, source: .canonEventList), "رمز 48")
    }

    func testSelfTimerStateMachine() {
        var timer = SelfTimerState()
        timer.start(seconds: 2)
        XCTAssertTrue(timer.isRunning)
        XCTAssertFalse(timer.tick())
        XCTAssertEqual(timer.remainingSeconds, 1)
        XCTAssertTrue(timer.tick())
        XCTAssertFalse(timer.isRunning)
        XCTAssertFalse(timer.tick())

        timer.start(seconds: 10)
        timer.cancel()
        XCTAssertFalse(timer.isRunning)
        XCTAssertFalse(timer.tick())

        timer.start(seconds: 0)
        XCTAssertFalse(timer.isRunning)
    }

    func testCaptureDiff() {
        XCTAssertEqual(
            CaptureDiff.newFileIDs(before: ["a", "b"],
                                   after: ["a", "c", "b", "d", "c"]),
            ["c", "d"])
        XCTAssertTrue(CaptureDiff.newFileIDs(
            before: ["a"], after: ["a"]).isEmpty)
    }

    func testControlCanChooseNeedsWritableAndOptions() {
        let writable = CameraControlState(
            kind: .iso, propertyCode: 0x500F, currentRaw: 100,
            options: [.init(raw: 100, label: "ISO 100"),
                      .init(raw: 200, label: "ISO 200")],
            isWritable: true, source: .standardProperty)
        XCTAssertTrue(writable.canChoose)
        var readOnly = writable
        readOnly.isWritable = false
        XCTAssertFalse(readOnly.canChoose)
    }

    func testDataPhaseEncoding() throws {
        // بيانات خارجة = 2، وداخلة/لا بيانات = 1 (مواصفة PTP/IP)
        let out = PTPOperationRequest(
            operationCode: CameraControlOpcode.setDevicePropValue,
            transactionID: 3, parameters: [0x500F], dataPhase: .dataOut)
        var reader = PTPReader(data: out.packet().payload)
        XCTAssertEqual(try reader.u32(), 2)
        let into = PTPOperationRequest(
            operationCode: CameraControlOpcode.getDevicePropDesc,
            transactionID: 4, parameters: [0x500F])
        var reader2 = PTPReader(data: into.packet().payload)
        XCTAssertEqual(try reader2.u32(), 1)
        // حاوية USB: طول ثم نوع أمر 1 ثم كود
        let container = into.usbCommandContainer()
        var reader3 = PTPReader(data: container)
        XCTAssertEqual(try reader3.u32(), 16)
        XCTAssertEqual(try reader3.u16(), 1)
        XCTAssertEqual(try reader3.u16(),
                       CameraControlOpcode.getDevicePropDesc)
    }
}
