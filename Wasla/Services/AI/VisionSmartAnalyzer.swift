import Foundation
import CoreGraphics
import ImageIO
import Vision

/// محلل ذكي على الجهاز بـ Vision النظامي فقط (المرحلة 07):
/// أشخاص، وجوه ومعالم عيون، أفق، وبروز بصري. لا نموذج خارجي
/// ولا شبكة ولا إرسال صور لأي خدمة. الكرة لا يكشفها نموذج
/// نظامي موثوق، فلا ندّعي موضعها — يحتاج نموذج Core ML مدربًا
/// على كرات ملاعب، موثق في README كحد صريح.
enum VisionSmartAnalyzer {

    /// تحليل معاينة صورة (JPEG مدمج أو ملف عادي) كاملًا.
    /// يعمل على نسخة مصغرة 1024px: سريع ولا يمس الأصل.
    static func analyze(data: Data, iso: Int?) -> SmartAnalysis? {
        guard let cg = downscaledImage(data: data, maxPixel: 1024)
        else { return nil }
        // بلا ISO: تقدير نويز من نسخة أقرب للأصل (1600px)
        // لأن تصغير 1024 يخفف النويز فيقلل التقدير.
        let estimate = iso == nil ? NoiseEstimator.estimate(data: data)
            : nil
        return analyze(cgImage: cg, iso: iso, noiseEstimate: estimate)
    }

    static func analyze(cgImage: CGImage, iso: Int?,
                        noiseEstimate: NoiseCurve.Suggestion? = nil)
        -> SmartAnalysis {
        var analysis = SmartAnalysis()
        analysis.stats = stats(from: cgImage)
        analysis.perceptualHash = perceptualHash(from: cgImage)

        let handler = VNImageRequestHandler(cgImage: cgImage,
                                            options: [:])
        let horizon = VNDetectHorizonRequest()
        let humans = VNDetectHumanRectanglesRequest()
        let faces = VNDetectFaceLandmarksRequest()
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        try? handler.perform([horizon, humans, faces, saliency])

        if let angle = horizon.results?.first?.angle {
            analysis.horizonDegrees = Double(angle) * 180 / .pi
        }
        analysis.personBoxes = (humans.results ?? [])
            .filter { $0.confidence > 0.4 }
            .map { smartRect(fromVision: $0.boundingBox) }
        // بلا أشخاص: أبرز منطقة بروز كموضوع احتياطي للقص الذكي،
        // موسومة ضمنيًا بحجمها فقط لا بادعاء أنها لاعب
        if analysis.personBoxes.isEmpty,
           let salient = saliency.results?.first?.salientObjects,
           let best = salient.max(by: {
               $0.boundingBox.width * $0.boundingBox.height
                   < $1.boundingBox.width * $1.boundingBox.height
           }) {
            analysis.personBoxes = [smartRect(fromVision: best.boundingBox)]
        }

        let faceObservations = faces.results ?? []
        analysis.faceCount = faceObservations.count
        // أوضح وجه = أكبر مساحة؛ عيناه تحكمان تنبيه الإغلاق
        if let face = faceObservations.max(by: {
            $0.boundingBox.width * $0.boundingBox.height
                < $1.boundingBox.width * $1.boundingBox.height
        }), let landmarks = face.landmarks {
            let left = landmarks.leftEye.map {
                SmartSortLogic.eyeOpenness(points: $0.normalizedPoints
                    .map { (x: Double($0.x), y: Double($0.y)) })
            } ?? nil
            let right = landmarks.rightEye.map {
                SmartSortLogic.eyeOpenness(points: $0.normalizedPoints
                    .map { (x: Double($0.x), y: Double($0.y)) })
            } ?? nil
            analysis.closedEyeConfidence =
                SmartSortLogic.closedEyeConfidence(leftOpenness: left,
                                                   rightOpenness: right)
        }

        let decision = SmartSortLogic.autoDecision(
            stats: analysis.stats, iso: iso,
            horizonDegrees: analysis.horizonDegrees,
            noiseEstimate: noiseEstimate
                ?? (iso == nil
                    ? NoiseEstimator.estimate(cgImage: cgImage) : nil))
        analysis.suggestedEdit = decision.edit
        analysis.autoConfidence = decision.confidence
        analysis.findings = decision.findings
        if let closed = analysis.closedEyeConfidence, closed > 0.6 {
            analysis.findings.append(SmartFinding(
                kind: .closedEyes, confidence: closed,
                detail: "معالم الوجه توحي بعيون مغلقة — راجعها"))
        }
        analysis.qualityScore = SmartSortLogic.qualityScore(
            stats: analysis.stats, iso: iso,
            closedEyeConfidence: analysis.closedEyeConfidence,
            largestPersonArea: analysis.personBoxes
                .map(\.area).max() ?? 0)
        return analysis
    }

    /// مستطيل Vision (أصل أسفل اليسار) إلى معياري أعلى اليسار.
    static func smartRect(fromVision box: CGRect) -> SmartRect {
        SmartRect(x: Double(box.origin.x),
                  y: Double(1 - box.origin.y - box.height),
                  width: Double(box.width),
                  height: Double(box.height))
    }

    // MARK: - إحصاءات من البكسلات

    /// إحصاءات من نسخة 256px: هيستوغرام سطوع ونسب قصّ ومتوسطات
    /// قنوات وتشبع وحدة لابلاسية. حساب مباشر بلا نموذج.
    static func stats(from cgImage: CGImage) -> SmartImageStats {
        guard let pixels = rgbaPixels(cgImage, maxDimension: 256)
        else { return SmartImageStats() }
        let (bytes, width, height) = pixels
        let count = width * height
        guard count > 0 else { return SmartImageStats() }

        var histogram = [Int](repeating: 0, count: 256)
        var sumR = 0.0, sumG = 0.0, sumB = 0.0, sumSat = 0.0
        var gray = [Double](repeating: 0, count: count)
        for i in 0..<count {
            let r = Double(bytes[i * 4]) / 255
            let g = Double(bytes[i * 4 + 1]) / 255
            let b = Double(bytes[i * 4 + 2]) / 255
            sumR += r; sumG += g; sumB += b
            let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
            gray[i] = lum
            histogram[min(255, Int(lum * 255))] += 1
            let mx = max(r, g, b), mn = min(r, g, b)
            sumSat += mx > 0 ? (mx - mn) / mx : 0
        }
        func percentile(_ fraction: Double) -> Double {
            let target = Int(Double(count) * fraction)
            var seen = 0
            for bin in 0..<256 {
                seen += histogram[bin]
                if seen >= target { return Double(bin) / 255 }
            }
            return 1
        }
        var stats = SmartImageStats()
        stats.meanRed = sumR / Double(count)
        stats.meanGreen = sumG / Double(count)
        stats.meanBlue = sumB / Double(count)
        stats.meanLuminance = 0.2126 * stats.meanRed
            + 0.7152 * stats.meanGreen + 0.0722 * stats.meanBlue
        stats.medianLuminance = percentile(0.5)
        stats.percentile5 = percentile(0.05)
        stats.percentile95 = percentile(0.95)
        stats.shadowClipRatio = Double(histogram[0...5].reduce(0, +))
            / Double(count)
        stats.highlightClipRatio = Double(histogram[250...255]
            .reduce(0, +)) / Double(count)
        stats.meanSaturation = sumSat / Double(count)
        stats.sharpness = laplacianVariance(gray: gray,
                                            width: width, height: height)
        return stats
    }

    /// تباين استجابة لابلاسيان 3×3 على الرمادي المصغر.
    static func laplacianVariance(gray: [Double], width: Int,
                                  height: Int) -> Double {
        guard width > 2, height > 2, gray.count == width * height
        else { return 0 }
        var sum = 0.0, sumSquares = 0.0, n = 0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let i = y * width + x
                let response = gray[i - width] + gray[i + width]
                    + gray[i - 1] + gray[i + 1] - 4 * gray[i]
                sum += response
                sumSquares += response * response
                n += 1
            }
        }
        guard n > 0 else { return 0 }
        let mean = sum / Double(n)
        return max(0, sumSquares / Double(n) - mean * mean)
    }

    /// بصمة dHash من تصغير 9×8 رمادي.
    static func perceptualHash(from cgImage: CGImage) -> UInt64 {
        guard let pixels = rgbaPixels(cgImage, width: 9, height: 8)
        else { return 0 }
        var rows: [[Double]] = []
        for y in 0..<8 {
            var row: [Double] = []
            for x in 0..<9 {
                let i = (y * 9 + x) * 4
                row.append(0.2126 * Double(pixels.bytes[i])
                           + 0.7152 * Double(pixels.bytes[i + 1])
                           + 0.0722 * Double(pixels.bytes[i + 2]))
            }
            rows.append(row)
        }
        return SmartSortLogic.dHash(gray9x8: rows)
    }

    // MARK: - فك وتصغير آمن

    /// فك صورة مصغرة عبر ImageIO بسقف بكسل — لا فك كامل الدقة
    /// لملف ضخم في مسار تحليل، ولا تجاوز لحدود ذاكرة.
    static func downscaledImage(data: Data, maxPixel: Int) -> CGImage? {
        guard data.count <= 80_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0,
                                                   options as CFDictionary)
    }

    private static func rgbaPixels(_ cgImage: CGImage,
                                   maxDimension: Int)
        -> (bytes: [UInt8], width: Int, height: Int)? {
        let scale = min(1, Double(maxDimension)
                        / Double(max(cgImage.width, cgImage.height)))
        let width = max(1, Int(Double(cgImage.width) * scale))
        let height = max(1, Int(Double(cgImage.height) * scale))
        return rgbaPixels(cgImage, width: width, height: height)
    }

    private static func rgbaPixels(_ cgImage: CGImage, width: Int,
                                   height: Int)
        -> (bytes: [UInt8], width: Int, height: Int)? {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &bytes, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0,
                                         width: width, height: height))
        return (bytes, width, height)
    }
}
