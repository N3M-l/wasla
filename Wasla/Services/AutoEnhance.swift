import Foundation
import CoreGraphics
import Vision

enum LightingLook: String, CaseIterable, Identifiable, Sendable {
    case night, morning, afternoon, sunset, cool, warm
    var id: String { rawValue }
    var labels: (String, String, String) {
        switch self {
        case .night: return ("ليل", "Night", "moon.stars")
        case .morning: return ("صباح", "Morning", "sunrise")
        case .afternoon: return ("عصر", "Afternoon", "sun.max")
        case .sunset: return ("مغرب", "Sunset", "sunset")
        case .cool: return ("بارد", "Cool", "snowflake")
        case .warm: return ("دافئ", "Warm", "sun.haze")
        }
    }

    func apply(to base: EditSettings) -> EditSettings {
        var e = base
        let p: (Double, Double, Double, Double, Double, Double, Double)
        // EV, contrast, highlights, shadows, temperature, tint, vibrance.
        switch self {
        case .night:     p = (0.18, 8, -24, 15, -180, 4, 5)
        case .morning:   p = (0.16, -6, -10, 9, 190, 1, 8)
        case .afternoon: p = (-0.08, 7, -17, 5, 330, 2, 6)
        case .sunset:    p = (-0.16, 12, -26, 4, 670, 9, 16)
        case .cool:      p = (0, 2, -6, 3, -560, 1, 4)
        case .warm:      p = (0, 2, -6, 3, 560, 3, 4)
        }
        func tone(_ value: Double) -> Double { min(100, max(-100, value)) }
        e.exposure = min(3, max(-3, e.exposure + p.0))
        e.contrast = tone(e.contrast + p.1)
        e.highlights = tone(e.highlights + p.2)
        e.shadows = tone(e.shadows + p.3)
        e.temperature = min(2000, max(-2000, e.temperature + p.4))
        e.tint = tone(e.tint + p.5)
        e.vibrance = tone(e.vibrance + p.6)
        if self == .night {
            e.noiseReduction = max(e.noiseReduction, 22)
            e.colorNoiseReduction = max(e.colorNoiseReduction, 18)
        }
        return e
    }
}

enum AutoEnhance {
    // Avoid face, landmark and subject inference for one-tap development.
    static func horizon(_ image: CGImage) -> Double? {
        let request = VNDetectHorizonRequest()
        do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) }
        catch { return nil }
        guard let result = request.results?.first else { return nil }
        return acceptedAngle(degrees: Double(result.angle) * 180 / .pi, confidence: result.confidence)
    }

    static func acceptedAngle(degrees: Double, confidence: Float) -> Double? {
        guard confidence >= 0.65, degrees.isFinite, (0.25...8).contains(abs(degrees)) else { return nil }
        return degrees
    }

    static func recipe(data: Data, iso: Int?, current: EditSettings,
                       look: LightingLook? = nil) -> EditSettings? {
        guard let image = VisionSmartAnalyzer.downscaledImage(data: data, maxPixel: 1024) else { return nil }
        let angle = horizon(image)
        let measuredISO = iso.flatMap { $0 > 0 ? $0 : nil }
        let suggestion = SmartSortLogic.autoDecision(
            stats: VisionSmartAnalyzer.stats(from: image), iso: measuredISO, horizonDegrees: angle ?? 0,
            noiseEstimate: measuredISO == nil ? NoiseEstimator.estimate(data: data) : nil).edit
        var e = current
        e.exposure = suggestion.exposure
        e.contrast = suggestion.contrast
        e.highlights = suggestion.highlights
        e.shadows = suggestion.shadows
        e.whites = suggestion.whites
        e.blacks = suggestion.blacks
        e.temperature = suggestion.temperature
        e.tint = suggestion.tint
        e.vibrance = suggestion.vibrance
        e.saturation = suggestion.saturation
        e.sharpness = suggestion.sharpness
        e.clarity = suggestion.clarity
        e.noiseReduction = suggestion.noiseReduction
        e.colorNoiseReduction = suggestion.colorNoiseReduction
        e.noiseDetail = suggestion.noiseDetail
        if e.aiNoiseEnabled {
            e.aiNoiseStrength = min(85, max(25, e.noiseReduction + 20))
        }
        if angle != nil { e.straighten = suggestion.straighten }
        return look?.apply(to: e) ?? e
    }

    static func analyze(data: Data, iso: Int?) -> EditSettings {
        recipe(data: data, iso: iso, current: EditSettings()) ?? EditSettings()
    }
}
