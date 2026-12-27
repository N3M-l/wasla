import XCTest
import CoreGraphics
@testable import Wasla

/// اختبارات المرحلة 07: قرار الأوتو من إحصاءات، حدة/اهتزاز،
/// درجة جودة، بصمة إدراكية وتشابه، دفعات وأفضل لقطة، قص ذكي،
/// عيون مغلقة، توافق وصفة القناع مع وصفات أقدم، وحفظ التحليل.
/// Vision نفسه (أشخاص/وجوه/تقسيم) يحتاج محاكيًا/جهازًا ولا
/// يُدّعى هنا — المنطق النقي حوله هو المختبر.
final class SmartSortPhase07Tests: XCTestCase {

    private func stats(median: Double = 0.42, mean: Double = 0.42,
                       p5: Double = 0.05, p95: Double = 0.9,
                       shadowClip: Double = 0.01,
                       highlightClip: Double = 0.005,
                       r: Double = 0.42, g: Double = 0.42,
                       b: Double = 0.42, saturation: Double = 0.3,
                       sharpness: Double = 0.004) -> SmartImageStats {
        var s = SmartImageStats()
        s.medianLuminance = median
        s.meanLuminance = mean
        s.percentile5 = p5
        s.percentile95 = p95
        s.shadowClipRatio = shadowClip
        s.highlightClipRatio = highlightClip
        s.meanRed = r; s.meanGreen = g; s.meanBlue = b
        s.meanSaturation = saturation
        s.sharpness = sharpness
        return s
    }

    // MARK: - قرار الأوتو

    func testAutoDarkImageRaisesExposureAndFlags() {
        let decision = SmartSortLogic.autoDecision(
            stats: stats(median: 0.1, mean: 0.12, p95: 0.5,
                         shadowClip: 0.2),
            iso: 3200, horizonDegrees: 0)
        XCTAssertGreaterThan(decision.edit.exposure, 0.5)
        XCTAssertTrue(decision.findings.contains { $0.kind == .dark })
        XCTAssertTrue(decision.findings
            .contains { $0.kind == .clippedShadows })
        XCTAssertGreaterThan(decision.edit.shadows, 0)
        // نويز ISO 3200 من منحنى المرحلة 05
        XCTAssertGreaterThan(decision.edit.noiseReduction, 30)
        XCTAssertTrue((0.3...0.95).contains(decision.confidence))
    }

    func testAutoBrightClippedLowersExposureAndHighlights() {
        let decision = SmartSortLogic.autoDecision(
            stats: stats(median: 0.8, mean: 0.78, p5: 0.4,
                         highlightClip: 0.08),
            iso: 250, horizonDegrees: 0)
        XCTAssertLessThan(decision.edit.exposure, 0)
        XCTAssertLessThan(decision.edit.highlights, -15)
        XCTAssertTrue(decision.findings.contains { $0.kind == .bright })
        XCTAssertTrue(decision.findings
            .contains { $0.kind == .clippedHighlights })
    }

    func testAutoWarmCastCoolsTemperatureWithinCap() {
        let decision = SmartSortLogic.autoDecision(
            stats: stats(r: 0.62, g: 0.42, b: 0.24),
            iso: 400, horizonDegrees: 0)
        XCTAssertLessThan(decision.edit.temperature, 0)
        XCTAssertGreaterThanOrEqual(decision.edit.temperature, -800)
        XCTAssertTrue(decision.findings
            .contains { $0.kind == .warmCast })
    }

    func testAutoStraightenCappedAndIgnoredWhenIntentional() {
        let small = SmartSortLogic.autoDecision(
            stats: stats(), iso: nil, horizonDegrees: 2.5)
        XCTAssertEqual(small.edit.straighten, -2.5, accuracy: 0.001)
        let big = SmartSortLogic.autoDecision(
            stats: stats(), iso: nil, horizonDegrees: 20)
        XCTAssertEqual(big.edit.straighten, 0)
    }

    func testAutoBalancedImageNearNeutral() {
        let decision = SmartSortLogic.autoDecision(
            stats: stats(), iso: 400, horizonDegrees: 0)
        XCTAssertEqual(decision.edit.exposure, 0, accuracy: 0.05)
        XCTAssertFalse(decision.findings.contains { $0.kind == .dark })
        XCTAssertFalse(decision.findings.contains { $0.kind == .bright })
        XCTAssertGreaterThan(decision.confidence, 0.7)
    }

    // MARK: - حدة واهتزاز وجودة

    func testBlurDetectionAndISONoiseDiscount() {
        XCTAssertTrue(SmartSortLogic.isBlurry(
            stats: stats(sharpness: 0.00005), iso: 400))
        XCTAssertFalse(SmartSortLogic.isBlurry(
            stats: stats(sharpness: 0.01), iso: 400))
        // نفس الحدة عند ISO عالٍ ثقة اهتزاز أعلى (نويز يزوّر)
        let lowISO = SmartSortLogic.blurConfidence(
            stats: stats(sharpness: 0.001), iso: 400)
        let highISO = SmartSortLogic.blurConfidence(
            stats: stats(sharpness: 0.001), iso: 6400)
        XCTAssertGreaterThan(highISO, lowISO)
        // مظلمة جدًا: لا حكم واثق
        XCTAssertLessThan(SmartSortLogic.blurConfidence(
            stats: stats(median: 0.03, sharpness: 0), iso: 400), 0.55)
    }

    func testQualityScoreOrdersSharpWellExposedAboveBlurryDark() {
        let good = SmartSortLogic.qualityScore(
            stats: stats(sharpness: 0.01), iso: 400,
            closedEyeConfidence: 0.05, largestPersonArea: 0.3)
        let poor = SmartSortLogic.qualityScore(
            stats: stats(median: 0.1, shadowClip: 0.25,
                         sharpness: 0.00005),
            iso: 6400, closedEyeConfidence: 0.9,
            largestPersonArea: 0)
        XCTAssertGreaterThan(good, poor + 25)
        XCTAssertTrue((0...100).contains(good))
        XCTAssertTrue((0...100).contains(poor))
    }

    // MARK: - بصمة وتشابه ودفعات

    func testDHashAndSimilarityGroups() {
        let descending = (0..<8).map { _ in
            (0..<9).map { Double(9 - $0) }
        }
        let ascending = (0..<8).map { _ in
            (0..<9).map { Double($0) }
        }
        let hashA = SmartSortLogic.dHash(gray9x8: descending)
        let hashB = SmartSortLogic.dHash(gray9x8: ascending)
        XCTAssertEqual(SmartSortLogic.hammingDistance(hashA, hashA), 0)
        XCTAssertEqual(SmartSortLogic.hammingDistance(hashA, hashB), 64)
        XCTAssertEqual(SmartSortLogic.dHash(gray9x8: [[1, 2]]), 0)

        struct Item { let name: String; let hash: UInt64 }
        let items = [Item(name: "a", hash: hashA),
                     Item(name: "a2", hash: hashA ^ 0b101),
                     Item(name: "b", hash: hashB),
                     Item(name: "none", hash: 0)]
        let groups = SmartSortLogic.similarityGroups(
            items, hash: \.hash)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(Set(groups[0].map(\.name)), ["a", "a2"])
    }

    func testBurstGroupsByCaptureGapAndBestPick() {
        struct Item { let name: String; let date: Date?; let q: Double }
        let base = Date(timeIntervalSince1970: 1_000_000)
        let items = [
            Item(name: "1", date: base, q: 60),
            Item(name: "2", date: base.addingTimeInterval(0.4), q: 82),
            Item(name: "3", date: base.addingTimeInterval(0.9), q: 70),
            Item(name: "far", date: base.addingTimeInterval(60), q: 99),
            Item(name: "nodate", date: nil, q: 100),
        ]
        let groups = SmartSortLogic.burstGroups(
            items, captureDate: \.date)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].map(\.name), ["1", "2", "3"])
        let best = SmartSortLogic.bestInGroup(groups[0],
                                              quality: \.q)
        XCTAssertEqual(best?.best.name, "2")
        XCTAssertGreaterThan(best?.confidence ?? 0, 0.6)
        XCTAssertNil(SmartSortLogic.bestInGroup(
            [items[0]], quality: \.q))
    }

    // MARK: - قص ذكي وعيون

    func testSmartCropPreservesSubjectWithinFrame() {
        let subject = SmartRect(x: 0.55, y: 0.15,
                                width: 0.3, height: 0.7)
        let crop = SmartSortLogic.smartCrop(
            subjects: [subject], aspect: 4.0 / 5.0, imageAspect: 1.5)
        XCTAssertNotNil(crop)
        guard let crop else { return }
        XCTAssertLessThanOrEqual(crop.x, subject.x)
        XCTAssertLessThanOrEqual(crop.y, subject.y + 0.001)
        XCTAssertGreaterThanOrEqual(crop.x + crop.width,
                                    subject.x + subject.width - 0.001)
        XCTAssertGreaterThanOrEqual(crop.x, 0)
        XCTAssertLessThanOrEqual(crop.x + crop.width, 1.001)
        XCTAssertLessThanOrEqual(crop.y + crop.height, 1.001)
        XCTAssertNil(SmartSortLogic.smartCrop(
            subjects: [], aspect: 1, imageAspect: 1.5))
    }

    func testClosedEyeConfidence() {
        let open = [(x: 0.0, y: 0.5), (x: 0.5, y: 0.85),
                    (x: 1.0, y: 0.5), (x: 0.5, y: 0.15)]
        let closed = [(x: 0.0, y: 0.5), (x: 0.5, y: 0.55),
                      (x: 1.0, y: 0.5), (x: 0.5, y: 0.45)]
        let openRatio = SmartSortLogic.eyeOpenness(points: open)
        let closedRatio = SmartSortLogic.eyeOpenness(points: closed)
        XCTAssertGreaterThan(openRatio ?? 0, 0.5)
        XCTAssertLessThan(closedRatio ?? 1, 0.15)
        XCTAssertGreaterThan(
            SmartSortLogic.closedEyeConfidence(
                leftOpenness: closedRatio,
                rightOpenness: closedRatio) ?? 0, 0.8)
        XCTAssertLessThan(
            SmartSortLogic.closedEyeConfidence(
                leftOpenness: openRatio,
                rightOpenness: openRatio) ?? 1, 0.2)
        // غمزة بعين واحدة لا تنبيه واثق
        XCTAssertLessThan(
            SmartSortLogic.closedEyeConfidence(
                leftOpenness: closedRatio,
                rightOpenness: openRatio) ?? 1, 0.2)
        XCTAssertNil(SmartSortLogic.closedEyeConfidence(
            leftOpenness: nil, rightOpenness: nil))
    }

    // MARK: - وصفة قناع وحفظ تحليل

    func testMaskFieldsDecodeLegacyRecipeWithDefaults() throws {
        let legacy = """
        {"exposure":0.35,"contrast":18,"noiseMode":"سريع"}
        """
        let decoded = try JSONDecoder().decode(
            EditSettings.self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded.exposure, 0.35)
        XCTAssertFalse(decoded.maskEnabled)
        XCTAssertEqual(decoded.maskExposure, 0)
        XCTAssertEqual(decoded.maskBackgroundNoise, 0)

        var edit = EditSettings()
        edit.maskEnabled = true
        edit.maskInverted = true
        edit.maskExposure = 0.45
        edit.maskShadows = 22
        edit.maskClarity = 12
        edit.maskBackgroundNoise = 40
        let roundTrip = try JSONDecoder().decode(
            EditSettings.self,
            from: JSONEncoder().encode(edit))
        XCTAssertEqual(roundTrip, edit)
        XCTAssertFalse(edit.isNeutral)
    }

    func testSmartAnalysisCodableRoundTrip() throws {
        var analysis = SmartAnalysis()
        analysis.qualityScore = 73
        analysis.perceptualHash = 0xDEAD_BEEF
        analysis.personBoxes = [SmartRect(x: 0.2, y: 0.1,
                                          width: 0.3, height: 0.8)]
        analysis.findings = [SmartFinding(
            kind: .blurry, confidence: 0.7, detail: "حدة منخفضة")]
        let decoded = try JSONDecoder().decode(
            SmartAnalysis.self,
            from: JSONEncoder().encode(analysis))
        XCTAssertEqual(decoded.qualityScore, 73)
        XCTAssertEqual(decoded.perceptualHash, 0xDEAD_BEEF)
        XCTAssertEqual(decoded.personBoxes.count, 1)
        XCTAssertTrue(decoded.isBlurry)
    }

    func testVisionRectConversion() {
        // Vision أصلها أسفل اليسار؛ الواجهة أعلى اليسار
        let rect = VisionSmartAnalyzer.smartRect(
            fromVision: CGRect(x: 0.1, y: 0.2, width: 0.3,
                               height: 0.5))
        XCTAssertEqual(rect.x, 0.1, accuracy: 0.001)
        XCTAssertEqual(rect.y, 0.3, accuracy: 0.001)
        XCTAssertEqual(rect.width, 0.3, accuracy: 0.001)
        XCTAssertEqual(rect.height, 0.5, accuracy: 0.001)
    }
}
