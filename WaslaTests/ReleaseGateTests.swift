import UIKit
import CoreImage
import XCTest
import Network
@testable import Wasla

final class ReleaseGateTests: XCTestCase {
    func testAutomaticDevelopment() throws {
        XCTAssertNil(AutoEnhance.acceptedAngle(degrees: 2, confidence: 0.1))
        XCTAssertNil(AutoEnhance.acceptedAngle(degrees: 12, confidence: 1))
        XCTAssertEqual(AutoEnhance.acceptedAngle(degrees: -3, confidence: 0.95), -3)
        let box = CGRect(x: 0, y: 0, width: 480, height: 320)
        let image = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: box)
        for angle in [-8.0, 3.5, 8.0] {
            var e = EditSettings()
            e.straighten = angle
            let result = ImageEditor.apply(e, to: image)
            XCTAssertEqual(result.extent, box)
            let cg = try XCTUnwrap(ImageEditor.context.createCGImage(result, from: box))
            let bytes = try XCTUnwrap(UIImage(cgImage: cg).pngData())
            let decoded = try XCTUnwrap(VisionSmartAnalyzer.downscaledImage(data: bytes, maxPixel: 480))
            XCTAssertGreaterThan(VisionSmartAnalyzer.stats(from: decoded).meanGreen, 0.995)
        }
        func sample(_ gray: CGFloat) -> Data {
            UIGraphicsImageRenderer(size: box.size).jpegData(withCompressionQuality: 0.95) { ctx in
                ctx.cgContext.setFillColor(gray: gray, alpha: 1)
                ctx.cgContext.fill(box)
            }
        }
        var prior = EditSettings()
        prior.straighten = 1.25
        prior.lensCorrection = true
        prior.maskExposure = 0.75
        let dark = sample(0.18)
        let a = try XCTUnwrap(AutoEnhance.recipe(data: dark, iso: 6400, current: prior))
        let b = try XCTUnwrap(AutoEnhance.recipe(data: sample(0.85), iso: 100, current: prior))
        XCTAssertGreaterThan(a.exposure, b.exposure)
        XCTAssertGreaterThan(a.noiseReduction, b.noiseReduction)
        XCTAssertEqual(a.maskExposure, prior.maskExposure)
        XCTAssertTrue(a.lensCorrection)
        XCTAssertEqual(a.straighten, prior.straighten)
        XCTAssertNil(AutoEnhance.recipe(data: Data(), iso: nil, current: prior))
        let looks = LightingLook.allCases.map { $0.apply(to: a) }
        XCTAssertEqual(looks.count, 6)
        for (index, look) in looks.enumerated() {
            XCTAssertFalse(looks.prefix(index).contains(look))
            XCTAssertEqual(look.straighten, a.straighten)
        }
    }

    func testOverlapContinuity() {
        let ramp = (0..<32).map { AIDenoiseEngine.mix(0, 255, offset: $0) }
        XCTAssertEqual(ramp.first, 0)
        XCTAssertEqual(ramp.last, 255)
        for (a, b) in zip(ramp, ramp.dropFirst()) {
            XCTAssertTrue(b >= a && Int(b) - Int(a) <= 12)
        }
        for x in 0..<32 {
            XCTAssertEqual(AIDenoiseEngine.mix(135, 135, offset: x), 135)
        }
    }

    func testLocalHTTP() async throws {
        let policy = try XCTUnwrap(Bundle.main.infoDictionary?["NSAppTransportSecurity"] as? [String: Bool])
        XCTAssertEqual(policy, ["NSAllowsLocalNetworking": true])
        let queue = DispatchQueue(label: "wasla.local.test")
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        let listener = try NWListener(using: parameters)
        defer { listener.cancel() }
        let ready = expectation(description: "Loopback ready")
        listener.stateUpdateHandler = { state in if case .ready = state { ready.fulfill() } }
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { _,_,_,_ in
                let response = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nOK"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: queue)
        await fulfillment(of: [ready], timeout: 8)
        let port = try XCTUnwrap(listener.port)
        let url = try XCTUnwrap(URL(string: "http://localhost:\(port.rawValue)/"))
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (body, _) = try await session.data(for: URLRequest(url: url, timeoutInterval: 6))
        XCTAssertEqual(body, Data("OK".utf8))
    }

    func testCR2() throws { try roundTrip("cr2") }
    func testCR3() throws { try roundTrip("cr3") }
    func testDNG() throws { try roundTrip("dng") }

    private func roundTrip(_ ext: String) throws {
        let bundle = Bundle(for: type(of: self))
        guard let src = bundle.url(forResource: "sample", withExtension: ext, subdirectory: "Fixtures") else {
            throw XCTSkip("RAW_INPUT_MISSING \(ext)")
        }
        let session = UUID()
        defer { try? FileManager.default.removeItem(at: StorageLayout.sessionOriginals(sessionID: session)) }
        guard case let .imported(f) = SessionImporter.importOne(url: src, sessionID: session, existing: [], allowDuplicates: false) else {
            return XCTFail("import failed \(ext)")
        }
        let url = StorageLayout.absoluteURL(relativePath: f.relativePath)
        let preview = StorageLayout.previewCacheURL(photoID: f.id)
        defer {
            try? FileManager.default.removeItem(at: preview)
            try? FileManager.default.removeItem(at: StorageLayout.thumbnailCacheURL(photoID: f.id))
        }
        var photo = PhotoItem(fileName: f.fileName, format: f.format, fileSize: f.fileSize)
        photo.previewData = try? Data(contentsOf: preview)
        photo.originalURL = url
        photo.edit.exposure = 0.55
        let result = try ExportService.exportEditedDetailed(photo)
        defer { try? FileManager.default.removeItem(at: result.url) }
        let size = try XCTUnwrap(result.dimensions)
        print("RAW_E2E \(ext) \(result.path) \(size)")
        XCTAssertNotNil(UIImage(contentsOfFile: result.url.path))
        XCTAssertEqual(try FileFingerprint.fingerprint(ofFileAt: url), f.fingerprint)
        guard result.path == .rawOriginal else { throw XCTSkip("RAW_FALLBACK \(ext) \(result.path)") }
        let probe = try XCTUnwrap(RawEngine.probe(url: url))
        XCTAssertEqual(max(size.width, size.height), max(probe.nativeSize.width, probe.nativeSize.height), accuracy: 2)
        // Compare decoded content, not JPEG metadata or a changed filename.
        var neutral = photo
        neutral.edit = EditSettings()
        let baseline = try ExportService.exportEditedDetailed(neutral)
        defer { try? FileManager.default.removeItem(at: baseline.url) }
        func pixels(_ file: URL) throws -> Data {
            let thumb = try XCTUnwrap(ThumbnailImageCache.decode(data: Data(contentsOf: file), maxPixel: 256))
            return try XCTUnwrap(thumb.pngData())
        }
        XCTAssertEqual(baseline.path, .rawOriginal)
        let changed = try pixels(result.url)
        let original = try pixels(baseline.url)
        XCTAssertTrue(original != changed, "No exposure change in exported RAW")
        if ext == "cr2" || ext == "cr3" {
            let frame = try RawEngine.render(url: url, edit: photo.edit).cgImage
            let denoised = try XCTUnwrap(AIDenoiseEngine.denoise(frame, strength: 75))
            XCTAssertEqual(denoised.width, frame.width)
            XCTAssertEqual(denoised.height, frame.height)
            let rect = CGRect(x: 256, y: 256, width: 1024, height: 1024)
            let before = try XCTUnwrap(frame.cropping(to: rect))
            let after = try XCTUnwrap(denoised.cropping(to: rect))
            XCTAssertTrue(UIImage(cgImage: before).pngData() != UIImage(cgImage: after).pngData())
            for (label, image) in [("input", frame), ("output", denoised)] {
                let crop = try XCTUnwrap(image.cropping(to: CGRect(x: 256, y: 256, width: 1024, height: 1024)))
                let shot = XCTAttachment(image: UIImage(cgImage: crop))
                shot.name = "NAF-\(ext)-\(label)"
                shot.lifetime = .keepAlways
                add(shot)
            }
        }
    }
}
