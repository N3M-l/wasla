import XCTest
@testable import Wasla

final class Phase10Tests: XCTestCase {

    // MARK: مكتبات ضغط 100/500/1000

    func testSimulatedLibrariesSortAndFilter() {
        for count in [100, 500, 1000] {
            let library = StressLogic.simulatedLibrary(count: count)
            XCTAssertEqual(library.count, count)
            let sorted = StressLogic.sortedByCapture(library)
            XCTAssertEqual(sorted.count, count)
            for i in 1..<sorted.count {
                XCTAssertLessThanOrEqual(sorted[i - 1].captureTime,
                                         sorted[i].captureTime)
            }
            // حتمية: نفس البذرة نفس المكتبة
            XCTAssertEqual(library, StressLogic.simulatedLibrary(count: count))
        }
    }

    func testDuplicateDetection() {
        var items = StressLogic.simulatedLibrary(count: 50)
        items[10] = StressLogic.PhotoRecordSim(
            id: 10, fileName: "DUP.CR2", captureTime: items[10].captureTime,
            iso: 400, fingerprint: items[3].fingerprint)
        let groups = StressLogic.duplicateGroups(items)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(Set(groups[0].map(\.id)), [3, 10])
    }

    // MARK: دفعات بريست/أوتو/نويز/تصدير

    func testBatchKindsWithFailuresAndResume() {
        let items = StressLogic.simulatedLibrary(count: 1000)
        for kind in StressLogic.BatchKind.allCases {
            let result = StressLogic.runBatch(
                kind: kind, items: items, failingIDs: [5, 500, 999])
            XCTAssertEqual(result.total, 1000, "\(kind)")
            XCTAssertEqual(result.failed.count, 3, "\(kind) فشل محقون")
            if kind == .export {
                XCTAssertEqual(result.skipped.count,
                               items.filter(\.rejected).count)
            } else {
                XCTAssertTrue(result.skipped.isEmpty)
            }
            // استئناف: المكتمل لا يُعاد ولا يتكرر
            let done = Set(result.succeeded.prefix(400))
            let resumed = StressLogic.runBatch(
                kind: kind, items: items, failingIDs: [5, 500, 999],
                alreadyDone: done)
            XCTAssertEqual(resumed.total, 1000)
            XCTAssertEqual(Set(resumed.succeeded).count, resumed.succeeded.count)
        }
    }

    func testNoiseStrengthByISO() {
        XCTAssertEqual(StressLogic.suggestedNoiseStrength(iso: 100), 0)
        XCTAssertGreaterThan(StressLogic.suggestedNoiseStrength(iso: 6400),
                             StressLogic.suggestedNoiseStrength(iso: 800))
        XCTAssertLessThanOrEqual(StressLogic.suggestedNoiseStrength(iso: 51200), 0.75)
    }

    // MARK: تخزين/أسماء/تلف

    func testStorageFitsWithReserve() {
        XCTAssertTrue(StressLogic.storageFits(freeBytes: 1100, neededBytes: 1000))
        XCTAssertFalse(StressLogic.storageFits(freeBytes: 1000, neededBytes: 1000))
        XCTAssertFalse(StressLogic.storageFits(freeBytes: 0, neededBytes: 1))
        XCTAssertTrue(StressLogic.storageFits(freeBytes: 0, neededBytes: 0))
    }

    func testUniqueNamesNeverOverwrite() {
        var existing: Set<String> = []
        for _ in 0..<1000 {
            let name = StressLogic.uniqueName("IMG_0001.jpg", existing: existing)
            XCTAssertFalse(existing.contains(name))
            existing.insert(name)
        }
        XCTAssertEqual(existing.count, 1000)
        XCTAssertTrue(existing.contains("IMG_0001-1000.jpg"))
    }

    func testCorruptAndRealHeaders() {
        XCTAssertNil(StressLogic.detectedFormat(header: Data()))
        XCTAssertNil(StressLogic.detectedFormat(header: Data([0x00, 0x01, 0x02])))
        XCTAssertNil(StressLogic.detectedFormat(
            header: Data("not an image at all".utf8)))
        XCTAssertEqual(StressLogic.detectedFormat(
            header: Data([0xFF, 0xD8, 0xFF, 0xE1])), "jpeg")
        var cr2 = Data([0x49, 0x49, 0x2A, 0x00, 0x10, 0x00, 0x00, 0x00,
                        0x43, 0x52, 0x02, 0x00])
        XCTAssertEqual(StressLogic.detectedFormat(header: cr2), "cr2")
        cr2[8] = 0x00
        XCTAssertEqual(StressLogic.detectedFormat(header: cr2), "tiff")
    }

    // MARK: انهيار/انقطاع

    func testCrashJournalRoundTripAndResume() throws {
        let journal = StressLogic.CrashJournal(
            operation: "export", pendingIDs: [1, 2, 3, 3, 4],
            completedIDs: [1, 3],
            startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let data = try StressLogic.encodeJournal(journal)
        XCTAssertEqual(StressLogic.decodeJournal(data), journal)
        XCTAssertEqual(StressLogic.resumePending(journal), [2, 4])
        XCTAssertNil(StressLogic.decodeJournal(Data("broken".utf8)))
    }

    // MARK: إعدادات مظهر/لغة

    @MainActor
    func testSettingsLaunchArgumentsAndPersistence() {
        let suite = "wasla.phase10.tests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let settings = AppSettings(
            defaults: defaults,
            arguments: ["Wasla", "-wasla.appearance", "light",
                        "-wasla.language", "en"])
        XCTAssertEqual(settings.appearance, .light)
        XCTAssertEqual(settings.language, .en)
        XCTAssertEqual(settings.language.layoutDirection, .leftToRight)
        settings.appearance = .dark
        settings.language = .ar
        let restored = AppSettings(defaults: defaults, arguments: ["Wasla"])
        XCTAssertEqual(restored.appearance, .dark)
        XCTAssertEqual(restored.language, .ar)
        XCTAssertEqual(restored.language.layoutDirection, .rightToLeft)
        defaults.removePersistentDomain(forName: suite)
    }
}
