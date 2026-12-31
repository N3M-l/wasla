import XCTest
import UIKit
@testable import Wasla

/// نويز AI محلي (NAFNet Core ML مدمج): منطق البلاطات والمزج،
/// توافق الوصفات القديمة، وتوفر النموذج داخل الحزمة فعليًا.
final class AIDenoiseTests: XCTestCase {

    func testTileOriginsCoverFully() {
        XCTAssertEqual(AIDenoiseEngine.tileOrigins(length: 0), [])
        XCTAssertEqual(AIDenoiseEngine.tileOrigins(length: 300), [0])
        XCTAssertEqual(AIDenoiseEngine.tileOrigins(length: 512), [0])
        XCTAssertEqual(AIDenoiseEngine.tileOrigins(length: 1024),
                       [0, 512])
        // آخر بلاطة تنتهي عند الطول تمامًا بلا فجوة
        let origins = AIDenoiseEngine.tileOrigins(length: 5472)
        XCTAssertEqual(origins.last, 5120)
        XCTAssertTrue(origins.allSatisfy { $0 % 32 == 0 })
        XCTAssertGreaterThanOrEqual((origins.last ?? 0) + 512, 5472)
        for (a, b) in zip(origins, origins.dropFirst()) {
            XCTAssertLessThanOrEqual(b - a, 512)
        }
    }

    func testBlendStrength() {
        XCTAssertEqual(AIDenoiseEngine.blended(
            original: 100, denoised: 200, strength: 0), 100)
        XCTAssertEqual(AIDenoiseEngine.blended(
            original: 100, denoised: 200, strength: 100), 200)
        XCTAssertEqual(AIDenoiseEngine.blended(
            original: 100, denoised: 200, strength: 50), 150)
        // قص آمن خارج المدى
        XCTAssertEqual(AIDenoiseEngine.blended(
            original: 100, denoised: 999, strength: 100), 255)
        XCTAssertEqual(AIDenoiseEngine.blended(
            original: 100, denoised: -50, strength: 100), 0)
    }

    func testSuggestedStrengthAndActive() throws {
        let high = try XCTUnwrap(NoiseCurve.suggested(iso: 6400))
        let low = try XCTUnwrap(NoiseCurve.suggested(iso: 250))
        XCTAssertGreaterThan(
            AIDenoiseEngine.suggestedStrength(from: high),
            AIDenoiseEngine.suggestedStrength(from: low))
        XCTAssertLessThanOrEqual(
            AIDenoiseEngine.suggestedStrength(from: high), 85)

        var edit = EditSettings()
        XCTAssertFalse(AIDenoiseEngine.isActive(edit))
        edit.aiNoiseEnabled = true
        XCTAssertTrue(AIDenoiseEngine.isActive(edit))
        edit.aiNoiseStrength = 0
        XCTAssertFalse(AIDenoiseEngine.isActive(edit))
    }

    func testTraditionalZeroedOnlyInRenderCopy() {
        var edit = EditSettings()
        edit.noiseReduction = 58
        edit.colorNoiseReduction = 55
        edit.aiNoiseEnabled = true
        let clean = AIDenoiseEngine.editWithoutTraditionalNoise(edit)
        XCTAssertEqual(clean.noiseReduction, 0)
        XCTAssertEqual(clean.colorNoiseReduction, 0)
        // الوصفة الأصلية تبقى للتراجع عند فشل النموذج
        XCTAssertEqual(edit.noiseReduction, 58)
        XCTAssertTrue(clean.aiNoiseEnabled)
    }

    func testOldRecipeDecodesWithAIDefaults() throws {
        let json = """
        {"exposure":0.5,"noiseReduction":20,"noiseMode":"جودة"}
        """
        let decoded = try JSONDecoder().decode(
            EditSettings.self, from: Data(json.utf8))
        XCTAssertFalse(decoded.aiNoiseEnabled)
        XCTAssertEqual(decoded.aiNoiseStrength, 70)
        XCTAssertEqual(decoded.noiseReduction, 20)

        var edit = EditSettings()
        edit.aiNoiseEnabled = true
        edit.aiNoiseStrength = 42
        let roundTrip = try JSONDecoder().decode(
            EditSettings.self,
            from: JSONEncoder().encode(edit))
        XCTAssertTrue(roundTrip.aiNoiseEnabled)
        XCTAssertEqual(roundTrip.aiNoiseStrength, 42)
    }

    func testClipboardNoiseGroupCarriesAI() {
        var source = EditSettings()
        source.aiNoiseEnabled = true
        source.aiNoiseStrength = 33
        let applied = EditClipboard.applying(
            groups: [.noise], from: source, to: EditSettings())
        XCTAssertTrue(applied.aiNoiseEnabled)
        XCTAssertEqual(applied.aiNoiseStrength, 33)
    }

    /// النموذج مدمج في حزمة التطبيق ويُحمَّل دون شبكة،
    /// واستدلال بلاطة واحدة على صورة صغيرة يرجع بنفس الأبعاد.
    func testBundledModelAvailableAndRuns() throws {
        XCTAssertTrue(AIDenoiseEngine.isAvailable,
                      "نموذج NAFNet يجب أن يكون مدمجًا وقابلًا للتحميل")
        let size = 256
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        for i in 0..<(size * size) {
            let value = UInt8(100 + (i * 37) % 60)
            pixels[i * 4] = value
            pixels[i * 4 + 1] = value
            pixels[i * 4 + 2] = value
            pixels[i * 4 + 3] = 255
        }
        let context = try XCTUnwrap(CGContext(
            data: &pixels, width: size, height: size,
            bitsPerComponent: 8, bytesPerRow: size * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let denoised = try XCTUnwrap(
            AIDenoiseEngine.denoise(image, strength: 70),
            "استدلال النموذج المدمج يجب أن ينجح على الجهاز/المحاكي")
        XCTAssertEqual(denoised.width, size)
        XCTAssertEqual(denoised.height, size)
    }
}
