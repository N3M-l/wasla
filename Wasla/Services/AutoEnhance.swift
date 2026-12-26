import CoreImage
import CoreImage.CIFilterBuiltins
import Vision
import UIKit

/// زر «أوتو»: يحدد التعديل حسب إضاءة الصورة ولونها وزاويتها.
/// - الإضاءة: متوسط سطوع المشهد يحدد التعريض والإضاءات والظلال.
/// - اللون: متوسط قنوات RGB يقدّر انحراف توازن الأبيض فيصحح الحرارة والصبغة.
/// - الزاوية: كشف الأفق بـ Vision لتسوية الميل.
/// - الأيزو العالي: تقليل ضوضاء متدرج حسب قيمة ISO.
enum AutoEnhance {

    static func analyze(data: Data, iso: Int?) -> EditSettings {
        var edit = EditSettings()
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]),
              let avg = averageColor(of: image) else { return edit }

        // الإضاءة
        let luminance = 0.2126 * avg.r + 0.7152 * avg.g + 0.0722 * avg.b
        if luminance > 0.01 {
            edit.exposure = min(1.2, max(-1.0, log2(0.45 / luminance) * 0.7))
        }
        edit.shadows = luminance < 0.35 ? 35 : 12
        edit.highlights = luminance > 0.6 ? -35 : -15
        edit.contrast = 14
        edit.vibrance = 18
        edit.clarity = 16
        edit.sharpness = 45

        // اللون: انحراف الأحمر/الأزرق عن الأخضر يقدّر حرارة المشهد
        let warmBias = (avg.r - avg.b) / max(avg.g, 0.01)
        edit.temperature = min(900, max(-900, -warmBias * 1400))
        let greenBias = (avg.g - (avg.r + avg.b) / 2) / max(avg.g, 0.01)
        edit.tint = min(40, max(-40, greenBias * 90))

        // الزاوية
        edit.straighten = horizonAngle(data: data)

        // نويز الأيزو العالي
        if let iso {
            switch iso {
            case ..<800: edit.noiseReduction = 8
            case 800..<3200: edit.noiseReduction = 28
            case 3200..<12800: edit.noiseReduction = 48
            default: edit.noiseReduction = 68
            }
        }
        return edit
    }

    private static func averageColor(of image: CIImage) -> (r: Double, g: Double, b: Double)? {
        let f = CIFilter.areaAverage()
        f.inputImage = image
        f.extent = image.extent
        guard let out = f.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        ImageEditor.context.render(out, toBitmap: &pixel, rowBytes: 4,
                                   bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                   format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return (Double(pixel[0]) / 255, Double(pixel[1]) / 255, Double(pixel[2]) / 255)
    }

    private static func horizonAngle(data: Data) -> Double {
        guard let cg = UIImage(data: data)?.cgImage else { return 0 }
        let request = VNDetectHorizonRequest()
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try? handler.perform([request])
        guard let observation = request.results?.first else { return 0 }
        let degrees = Double(observation.angle) * 180 / .pi
        // لا نسوّي ميلًا مقصودًا كبيرًا
        return abs(degrees) <= 8 ? -degrees : 0
    }
}
