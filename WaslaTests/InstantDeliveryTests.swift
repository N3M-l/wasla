import XCTest
@testable import Wasla

/// اختبارات منطق «التسليم الفوري» النقي: منع التكرار، دفتر
/// واسترداد، قرار زوج RAW+JPEG، وانتقالات الاعتماد اليدوي.
/// لا جهاز ولا ألبوم صور هنا — نجاحها يثبت المنطق، والحفظ
/// الفعلي في الألبوم يحتاج جهازًا وإذن صور.
final class InstantDeliveryTests: XCTestCase {

    private let session = UUID()
    private let otherSession = UUID()
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func candidate(
        _ fileName: String,
        fingerprint: String? = nil,
        sessionID: UUID? = nil
    ) -> DeliveryCandidate {
        DeliveryCandidate(
            photoID: UUID(),
            sessionID: sessionID ?? session,
            sessionName: "مباراة",
            fileName: fileName,
            format: (fileName as NSString).pathExtension.uppercased(),
            fingerprint: fingerprint ?? "fp-\(fileName)",
            pairKey: ReceiveLogic.pairKey(fileName: fileName),
            relativePath: "Sessions/x/Originals/\(fileName)",
            iso: 3200,
            fileSize: 1_000,
            previewWidth: 6000,
            previewHeight: 4000,
            hasPreview: true)
    }

    private func settings(
        approval: DeliveryApprovalMode = .automatic,
        pairWait: Int = 10,
        template: String = "تسليم سريع كامل"
    ) -> InstantDeliverySettings {
        var settings = InstantDeliverySettings()
        settings.isEnabled = true
        settings.approvalMode = approval
        settings.pairWaitSeconds = pairWait
        settings.templateName = template
        return settings
    }

    // MARK: - منع التكرار

    func testDuplicatePhotoAndTemplateIsSkipped() {
        var ledger = DeliveryLedger()
        let photo = candidate("IMG_1.JPG", fingerprint: "same")
        let first = ledger.enqueue(candidate: photo,
                                   settings: settings(), now: t0)
        guard case .inserted = first else {
            return XCTFail("الأولى يجب أن تُدرج")
        }
        // نفس البصمة ونفس القالب أثناء الانتظار: مكررة.
        let second = ledger.enqueue(candidate: photo,
                                    settings: settings(), now: t0)
        guard case .skipped(_, .duplicate) = second else {
            return XCTFail("الثانية يجب أن تُتخطى كمكررة")
        }
        XCTAssertEqual(ledger.summary.queued, 1)
        XCTAssertEqual(ledger.summary.skipped, 1)
    }

    func testSamePhotoDifferentTemplateIsAllowed() {
        var ledger = DeliveryLedger()
        let photo = candidate("IMG_1.JPG", fingerprint: "same")
        ledger.enqueue(candidate: photo, settings: settings(), now: t0)
        let other = ledger.enqueue(
            candidate: photo,
            settings: settings(template: "Instagram 4:5"), now: t0)
        guard case .inserted = other else {
            return XCTFail("قالب مختلف تسليم مختلف مشروع")
        }
        XCTAssertEqual(ledger.summary.queued, 2)
    }

    func testDeliveredKeyBlocksAfterLedgerPruneAndClear() {
        var ledger = DeliveryLedger()
        let photo = candidate("IMG_1.JPG", fingerprint: "same")
        guard case .inserted(let id, _) = ledger.enqueue(
            candidate: photo, settings: settings(), now: t0)
        else { return XCTFail("إدراج") }
        XCTAssertTrue(ledger.beginProcessing(id: id))
        XCTAssertTrue(ledger.complete(
            id: id, outputRelativePath: "Delivery/x/IMG_1.jpg",
            outputByteCount: 10, now: t0))
        // مسح سجل المنجزات لا يفتح باب إعادة التسليم الصامت.
        _ = ledger.clearFinished()
        XCTAssertTrue(ledger.tasks.isEmpty)
        let again = ledger.enqueue(candidate: photo,
                                   settings: settings(), now: t0)
        guard case .skipped(_, .duplicate) = again else {
            return XCTFail("البصمة المحفوظة يجب أن تمنع التكرار")
        }
        // نسيان البصمات صراحة وحده يسمح بإعادة التسليم.
        ledger.forgetDeliveredKeys()
        let afterForget = ledger.enqueue(candidate: photo,
                                         settings: settings(), now: t0)
        guard case .inserted = afterForget else {
            return XCTFail("بعد نسيان البصمات يُدرج من جديد")
        }
    }

    func testFailedTaskDoesNotBlockReenqueue() {
        var ledger = DeliveryLedger()
        let photo = candidate("IMG_1.JPG", fingerprint: "same")
        guard case .inserted(let id, _) = ledger.enqueue(
            candidate: photo, settings: settings(), now: t0)
        else { return XCTFail("إدراج") }
        XCTAssertTrue(ledger.beginProcessing(id: id))
        XCTAssertTrue(ledger.fail(id: id, message: "خطأ", now: t0))
        let again = ledger.enqueue(candidate: photo,
                                   settings: settings(), now: t0)
        guard case .inserted = again else {
            return XCTFail("الفاشلة لا تمنع إدراجًا جديدًا")
        }
    }

    // MARK: - قرار الزوج RAW+JPEG

    func testRawWaitsThenJpegSupersedesIt() {
        var ledger = DeliveryLedger()
        let raw = ledger.enqueue(candidate: candidate("IMG_1.CR3"),
                                 settings: settings(), now: t0)
        guard case .inserted(let rawID, _) = raw else {
            return XCTFail("RAW يُدرج")
        }
        XCTAssertEqual(ledger.task(id: rawID)?.state, .pairHold)
        XCTAssertEqual(ledger.task(id: rawID)?.pairDeadline,
                       t0.addingTimeInterval(10))

        let jpeg = ledger.enqueue(
            candidate: candidate("IMG_1.JPG"), settings: settings(),
            now: t0.addingTimeInterval(3))
        guard case .inserted(let jpegID, let superseded) = jpeg else {
            return XCTFail("JPEG تُدرج")
        }
        XCTAssertEqual(superseded, [rawID])
        XCTAssertEqual(ledger.task(id: rawID)?.state, .skipped)
        XCTAssertEqual(ledger.task(id: rawID)?.skipReason, .pairCovered)
        XCTAssertEqual(ledger.task(id: jpegID)?.state, .queued)
    }

    func testRawAloneDeliversAfterPairWaitExpires() {
        var ledger = DeliveryLedger()
        guard case .inserted(let rawID, _) = ledger.enqueue(
            candidate: candidate("IMG_1.CR3"),
            settings: settings(), now: t0)
        else { return XCTFail("إدراج") }
        // قبل المهلة لا انتقال.
        XCTAssertTrue(ledger.expirePairHolds(
            now: t0.addingTimeInterval(9)).isEmpty)
        XCTAssertEqual(ledger.task(id: rawID)?.state, .pairHold)
        // بعدها RAW نفسه للطابور.
        XCTAssertEqual(ledger.expirePairHolds(
            now: t0.addingTimeInterval(10)), [rawID])
        XCTAssertEqual(ledger.task(id: rawID)?.state, .queued)
    }

    func testRawPairWaitZeroDeliversImmediately() {
        var ledger = DeliveryLedger()
        guard case .inserted(let rawID, _) = ledger.enqueue(
            candidate: candidate("IMG_1.CR3"),
            settings: settings(pairWait: 0), now: t0)
        else { return XCTFail("إدراج") }
        XCTAssertEqual(ledger.task(id: rawID)?.state, .queued)
    }

    func testJpegFirstCoversLaterRaw() {
        var ledger = DeliveryLedger()
        ledger.enqueue(candidate: candidate("IMG_1.JPG"),
                       settings: settings(), now: t0)
        let raw = ledger.enqueue(
            candidate: candidate("IMG_1.CR3"), settings: settings(),
            now: t0.addingTimeInterval(2))
        guard case .skipped(_, .pairCovered) = raw else {
            return XCTFail("RAW بعد JPEG مغطى بزوجه")
        }
    }

    func testLateJpegAfterRawCommittedIsCovered() {
        var ledger = DeliveryLedger()
        guard case .inserted(let rawID, _) = ledger.enqueue(
            candidate: candidate("IMG_1.CR3"),
            settings: settings(pairWait: 0), now: t0)
        else { return XCTFail("إدراج") }
        XCTAssertEqual(ledger.task(id: rawID)?.state, .queued)
        // RAW التزم بالطابور؛ JPEG المتأخرة لا تكرر اللقطة.
        let jpeg = ledger.enqueue(
            candidate: candidate("IMG_1.JPG"), settings: settings(),
            now: t0.addingTimeInterval(60))
        guard case .skipped(let jpegID, .pairCovered) = jpeg else {
            return XCTFail("JPEG متأخرة بعد التزام RAW مغطاة")
        }
        // لكن إعادة التسليم اليدوية قرار صريح يتجاوز القاعدة.
        XCTAssertTrue(ledger.retry(id: jpegID))
        XCTAssertEqual(ledger.task(id: jpegID)?.state, .queued)
    }

    func testPairRuleIsScopedToSession() {
        var ledger = DeliveryLedger()
        ledger.enqueue(candidate: candidate("IMG_1.JPG"),
                       settings: settings(), now: t0)
        // نفس الاسم في جلسة أخرى لقطة أخرى لا تُغطى.
        let raw = ledger.enqueue(
            candidate: candidate("IMG_1.CR3", sessionID: otherSession),
            settings: settings(), now: t0)
        guard case .inserted = raw else {
            return XCTFail("زوج جلسة أخرى لا يغطي")
        }
    }

    func testFailedRawDoesNotCoverJpeg() {
        var ledger = DeliveryLedger()
        guard case .inserted(let rawID, _) = ledger.enqueue(
            candidate: candidate("IMG_1.CR3"),
            settings: settings(pairWait: 0), now: t0)
        else { return XCTFail("إدراج") }
        XCTAssertTrue(ledger.beginProcessing(id: rawID))
        XCTAssertTrue(ledger.fail(id: rawID, message: "خطأ", now: t0))
        let jpeg = ledger.enqueue(
            candidate: candidate("IMG_1.JPG"), settings: settings(),
            now: t0.addingTimeInterval(5))
        guard case .inserted = jpeg else {
            return XCTFail("فشل RAW لا يمنع تسليم JPEG")
        }
    }

    // MARK: - اعتماد يدوي وانتقالات

    func testManualApprovalFlow() {
        var ledger = DeliveryLedger()
        guard case .inserted(let id, _) = ledger.enqueue(
            candidate: candidate("IMG_1.JPG"),
            settings: settings(approval: .manual), now: t0)
        else { return XCTFail("إدراج") }
        XCTAssertEqual(ledger.task(id: id)?.state, .awaitingApproval)
        XCTAssertNil(ledger.nextQueued())
        XCTAssertTrue(ledger.approve(id: id))
        XCTAssertEqual(ledger.task(id: id)?.state, .queued)
        XCTAssertEqual(ledger.nextQueued()?.id, id)
        // اعتماد ثانٍ بلا معنى يُرفض.
        XCTAssertFalse(ledger.approve(id: id))
    }

    func testManualSkipKeepsPhotoAndAllowsRedelivery() {
        var ledger = DeliveryLedger()
        guard case .inserted(let id, _) = ledger.enqueue(
            candidate: candidate("IMG_1.JPG"),
            settings: settings(approval: .manual), now: t0)
        else { return XCTFail("إدراج") }
        XCTAssertTrue(ledger.skip(id: id, now: t0))
        XCTAssertEqual(ledger.task(id: id)?.state, .skipped)
        XCTAssertEqual(ledger.task(id: id)?.skipReason, .manual)
        XCTAssertTrue(ledger.retry(id: id))
        XCTAssertEqual(ledger.task(id: id)?.state, .queued)
    }

    func testManualRawHoldExpiresToAwaitingApproval() {
        var ledger = DeliveryLedger()
        guard case .inserted(let rawID, _) = ledger.enqueue(
            candidate: candidate("IMG_1.CR3"),
            settings: settings(approval: .manual), now: t0)
        else { return XCTFail("إدراج") }
        XCTAssertEqual(ledger.task(id: rawID)?.state, .pairHold)
        _ = ledger.expirePairHolds(now: t0.addingTimeInterval(11))
        XCTAssertEqual(ledger.task(id: rawID)?.state, .awaitingApproval)
    }

    func testManualJpegSupersedesRawAwaitingApproval() {
        var ledger = DeliveryLedger()
        guard case .inserted(let rawID, _) = ledger.enqueue(
            candidate: candidate("IMG_1.CR3"),
            settings: settings(approval: .manual, pairWait: 0), now: t0)
        else { return XCTFail("إدراج") }
        XCTAssertEqual(ledger.task(id: rawID)?.state, .awaitingApproval)
        let jpeg = ledger.enqueue(
            candidate: candidate("IMG_1.JPG"),
            settings: settings(approval: .manual), now: t0)
        guard case .inserted(let jpegID, let superseded) = jpeg else {
            return XCTFail("JPEG تُدرج")
        }
        XCTAssertEqual(superseded, [rawID])
        XCTAssertEqual(ledger.task(id: jpegID)?.state, .awaitingApproval)
    }

    func testApproveDuringPairHoldDeliversRawNow() {
        var ledger = DeliveryLedger()
        guard case .inserted(let rawID, _) = ledger.enqueue(
            candidate: candidate("IMG_1.CR3"),
            settings: settings(), now: t0)
        else { return XCTFail("إدراج") }
        XCTAssertTrue(ledger.approve(id: rawID))
        XCTAssertEqual(ledger.task(id: rawID)?.state, .queued)
        XCTAssertNil(ledger.task(id: rawID)?.pairDeadline)
    }

    func testInvalidTransitionsAreRejected() {
        var ledger = DeliveryLedger()
        guard case .inserted(let id, _) = ledger.enqueue(
            candidate: candidate("IMG_1.JPG"),
            settings: settings(), now: t0)
        else { return XCTFail("إدراج") }
        // من الطابور: لا إكمال ولا فشل قبل بدء المعالجة.
        XCTAssertFalse(ledger.complete(
            id: id, outputRelativePath: nil, outputByteCount: nil))
        XCTAssertFalse(ledger.fail(id: id, message: "x"))
        XCTAssertTrue(ledger.beginProcessing(id: id))
        // أثناء المعالجة: لا تخطي ولا إلغاء من الدفتر مباشرة.
        XCTAssertFalse(ledger.skip(id: id))
        XCTAssertFalse(ledger.cancel(id: id))
        XCTAssertTrue(ledger.cancelProcessing(id: id, now: t0))
        XCTAssertEqual(ledger.task(id: id)?.state, .cancelled)
        XCTAssertTrue(ledger.retry(id: id))
        XCTAssertEqual(ledger.task(id: id)?.attempts, 1)
    }

    func testCancelQueuedAndRetryAllFailed() {
        var ledger = DeliveryLedger()
        guard case .inserted(let first, _) = ledger.enqueue(
            candidate: candidate("IMG_1.JPG"),
            settings: settings(), now: t0),
              case .inserted(let second, _) = ledger.enqueue(
            candidate: candidate("IMG_2.JPG"),
            settings: settings(), now: t0)
        else { return XCTFail("إدراج") }
        XCTAssertTrue(ledger.cancel(id: first, now: t0))
        XCTAssertTrue(ledger.beginProcessing(id: second))
        XCTAssertTrue(ledger.fail(id: second, message: "خطأ", now: t0))
        XCTAssertEqual(ledger.retryAllFailed(), 1)
        XCTAssertEqual(ledger.task(id: second)?.state, .queued)
        XCTAssertEqual(ledger.task(id: first)?.state, .cancelled)
    }

    // MARK: - دفتر على القرص واسترداد

    func testLedgerDiskRoundTripAndRecovery() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "wasla-delivery-tests-\(UUID().uuidString)",
                isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("ledger.json")

        var ledger = DeliveryLedger()
        guard case .inserted(let doneID, _) = ledger.enqueue(
            candidate: candidate("IMG_1.JPG"),
            settings: settings(), now: t0),
              case .inserted(let processingID, _) = ledger.enqueue(
            candidate: candidate("IMG_2.JPG"),
            settings: settings(), now: t0),
              case .inserted(let awaitingID, _) = ledger.enqueue(
            candidate: candidate("IMG_3.JPG"),
            settings: settings(approval: .manual), now: t0),
              case .inserted(let holdID, _) = ledger.enqueue(
            candidate: candidate("IMG_4.CR3"),
            settings: settings(), now: t0)
        else { return XCTFail("إدراج") }
        XCTAssertTrue(ledger.beginProcessing(id: doneID))
        XCTAssertTrue(ledger.complete(
            id: doneID, outputRelativePath: "Delivery/x/IMG_1.jpg",
            outputByteCount: 42, now: t0))
        XCTAssertTrue(ledger.beginProcessing(id: processingID))

        try DeliveryLedgerStore.save(ledger, fileURL: fileURL)
        var recovered = try DeliveryLedgerStore.load(fileURL: fileURL)
        XCTAssertEqual(recovered, ledger)

        // إغلاق التطبيق أثناء المعالجة وانتظار الزوج:
        // الجارية تعود للطابور، والمهلة المنقضية تنتهي،
        // وبانتظار الاعتماد يبقى بانتظاره بلا اعتماد ضمني.
        recovered.recoverOnLaunch(now: t0.addingTimeInterval(60))
        XCTAssertEqual(recovered.task(id: processingID)?.state, .queued)
        XCTAssertEqual(recovered.task(id: holdID)?.state, .queued)
        XCTAssertEqual(recovered.task(id: awaitingID)?.state,
                       .awaitingApproval)
        XCTAssertEqual(recovered.task(id: doneID)?.state, .done)
        XCTAssertEqual(recovered.summary.remaining, 3)
        // بصمة المنجزة محفوظة عبر القرص.
        let duplicate = recovered.enqueue(
            candidate: candidate("IMG_1.JPG"),
            settings: settings(), now: t0)
        guard case .skipped(_, .duplicate) = duplicate else {
            return XCTFail("منع التكرار يبقى بعد الاسترداد")
        }
    }

    func testCorruptLedgerThrowsInsteadOfSilentReset() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "wasla-delivery-tests-\(UUID().uuidString)",
                isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("ledger.json")
        try Data("ليس JSON".utf8).write(to: fileURL)
        XCTAssertThrowsError(
            try DeliveryLedgerStore.load(fileURL: fileURL))
        // الغائب دفتر فارغ مشروع.
        let missing = directory.appendingPathComponent("missing.json")
        XCTAssertEqual(try DeliveryLedgerStore.load(fileURL: missing),
                       DeliveryLedger())
    }

    func testPruneFinishedKeepsFailedAndDeliveredKeys() {
        var ledger = DeliveryLedger()
        var ids: [UUID] = []
        for index in 1...5 {
            guard case .inserted(let id, _) = ledger.enqueue(
                candidate: candidate("IMG_\(index).JPG"),
                settings: settings(), now: t0)
            else { return XCTFail("إدراج") }
            ids.append(id)
        }
        for id in ids.prefix(4) {
            XCTAssertTrue(ledger.beginProcessing(id: id))
            XCTAssertTrue(ledger.complete(
                id: id, outputRelativePath: nil,
                outputByteCount: nil, now: t0))
        }
        XCTAssertTrue(ledger.beginProcessing(id: ids[4]))
        XCTAssertTrue(ledger.fail(id: ids[4], message: "خطأ", now: t0))
        ledger.pruneFinished(keep: 2)
        XCTAssertEqual(ledger.summary.done, 2)
        XCTAssertEqual(ledger.summary.failed, 1)
        XCTAssertEqual(ledger.deliveredKeys.count, 4)
    }

    func testSequenceIncrementsPerEnqueue() {
        var ledger = DeliveryLedger()
        ledger.enqueue(candidate: candidate("IMG_1.JPG"),
                       settings: settings(), now: t0)
        ledger.enqueue(candidate: candidate("IMG_2.JPG"),
                       settings: settings(), now: t0)
        XCTAssertEqual(ledger.tasks.map(\.sequence), [1, 2])
        XCTAssertEqual(ledger.nextSequence, 3)
    }

    // MARK: - إعدادات محفوظة

    func testSettingsRoundTripThroughUserDefaultsJSON() throws {
        let suite = "wasla-delivery-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var settings = InstantDeliverySettings()
        settings.isEnabled = true
        settings.approvalMode = .manual
        settings.editSource = .preset
        settings.presetName = "ملعب ليلي"
        settings.noiseMode = .byISO
        settings.templateName = "Instagram 4:5"
        settings.destination = .files
        settings.albumName = "مباراة الجمعة"
        settings.folderName = "تسليم العميل"
        settings.pairWaitSeconds = 25
        InstantDeliverySettingsStore.save(settings, defaults: defaults)
        XCTAssertEqual(
            InstantDeliverySettingsStore.load(defaults: defaults),
            settings)
    }

    func testSettingsTolerantDecodeMissingFields() throws {
        let json = Data(#"{"isEnabled":true,"albumName":"ألبوم"}"#.utf8)
        let decoded = try JSONDecoder().decode(
            InstantDeliverySettings.self, from: json)
        XCTAssertTrue(decoded.isEnabled)
        XCTAssertEqual(decoded.albumName, "ألبوم")
        XCTAssertEqual(decoded.approvalMode, .automatic)
        XCTAssertEqual(decoded.noiseMode, .adaptive)
        XCTAssertEqual(decoded.clampedPairWaitSeconds, 10)
    }

    func testSummaryCountsAndProgress() {
        var ledger = DeliveryLedger()
        ledger.enqueue(candidate: candidate("IMG_1.JPG"),
                       settings: settings(), now: t0)
        ledger.enqueue(candidate: candidate("IMG_2.JPG"),
                       settings: settings(approval: .manual), now: t0)
        let summary = ledger.summary
        XCTAssertEqual(summary.queued, 1)
        XCTAssertEqual(summary.awaitingApproval, 1)
        XCTAssertEqual(summary.remaining, 2)
        XCTAssertEqual(summary.progressFraction, 0)
    }
}
