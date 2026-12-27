import CoreGraphics
import Foundation

/// هندسة القص: منطق نقي بلا حالة. إحداثيات `CropSettings`
/// مُطبّعة (0...1) نسبة لأبعاد الصورة المصدر، والنسبة دائمًا
/// العرض ÷ الارتفاع بالبكسل لا بالمُطبّع.
enum CropGeometry {

    /// أصغر بُعد مسموح للقص بالمُطبّع (5% من البُعد).
    static let minimumDimension = 0.05

    /// نسب القص المعروضة. `nil` تعني بلا نسبة مفروضة: «حر»
    /// يبقي القص كما هو، و«أصلي» يأخذ نسبة الصورة نفسها عند
    /// التطبيق (يُميَّزان بالاسم).
    static let aspectRatios: [(name: String, ratio: Double?)] = [
        ("حر", nil),
        ("أصلي", nil),
        ("1:1", 1.0),
        ("4:5", 4.0 / 5.0),
        ("3:2", 3.0 / 2.0),
        ("16:9", 16.0 / 9.0),
        ("9:16", 9.0 / 16.0),
        ("5:4", 5.0 / 4.0)
    ]

    /// النسبة الفعلية لاسم معروض، مع حلّ «أصلي» من حجم الصورة.
    /// يعيد `nil` لـ«حر» ولأي اسم غير معروف.
    static func ratio(forName name: String, imageSize: CGSize) -> Double? {
        if name == "أصلي" {
            guard imageSize.width > 0, imageSize.height > 0 else {
                return nil
            }
            return Double(imageSize.width / imageSize.height)
        }
        guard let entry = aspectRatios.first(where: { $0.name == name }),
              let ratio = entry.ratio, ratio > 0, ratio.isFinite else {
            return nil
        }
        return ratio
    }

    // MARK: - مستطيلات النسبة

    /// أكبر مستطيل مركزي داخل الصورة بنسبة العرض/الارتفاع
    /// المعطاة، بالبكسل. نسبة `nil` أو غير صالحة تعني الإطار
    /// الكامل، وحجم صورة غير صالح يعني مستطيلًا صفريًا.
    static func rect(forAspect ratio: Double?, in imageSize: CGSize)
        -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return .zero
        }
        let full = CGRect(origin: .zero, size: imageSize)
        guard let ratio, ratio > 0, ratio.isFinite else { return full }

        let target = CGFloat(ratio)
        let imageRatio = imageSize.width / imageSize.height
        let size: CGSize
        if imageRatio > target {
            // الصورة أعرض من النسبة: الارتفاع كامل والعرض مقصوص.
            size = CGSize(width: imageSize.height * target,
                          height: imageSize.height)
        } else {
            size = CGSize(width: imageSize.width,
                          height: imageSize.width / target)
        }
        return CGRect(x: (imageSize.width - size.width) / 2,
                      y: (imageSize.height - size.height) / 2,
                      width: size.width,
                      height: size.height)
    }

    /// أكبر مستطيل مركزي بالنسبة المعطاة، بإحداثيات مُطبّعة 0...1.
    static func normalizedRect(forAspect ratio: Double?,
                               in imageSize: CGSize) -> CGRect {
        normalizedRect(rect(forAspect: ratio, in: imageSize),
                       in: imageSize)
    }

    /// تحويل مستطيل بالبكسل إلى إحداثيات مُطبّعة 0...1.
    static func normalizedRect(_ rect: CGRect, in imageSize: CGSize)
        -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return .zero
        }
        return CGRect(x: rect.origin.x / imageSize.width,
                      y: rect.origin.y / imageSize.height,
                      width: rect.width / imageSize.width,
                      height: rect.height / imageSize.height)
    }

    /// مستطيل القص بالبكسل داخل الصورة المصدر.
    static func pixelRect(crop: CropSettings, in imageSize: CGSize)
        -> CGRect {
        let clampedCrop = clamp(crop)
        return CGRect(x: CGFloat(clampedCrop.x) * imageSize.width,
                      y: CGFloat(clampedCrop.y) * imageSize.height,
                      width: CGFloat(clampedCrop.width) * imageSize.width,
                      height: CGFloat(clampedCrop.height) * imageSize.height)
    }

    // MARK: - تطبيق نسبة على قص قائم

    /// يفرض نسبة `crop.aspectName` على القص الحالي: يحافظ على
    /// مركزه ويصغّر أحد بُعديه فقط (لا يكبّر فوق اختيار
    /// المستخدم)، فقصّ كامل الإطار يعطي أكبر مستطيل مركزي.
    /// «حر» أو اسم غير معروف يبقي القص مضغوطًا كما هو.
    /// عند دوران ربعي فردي تُقلب النسبة، لأن النسبة المقصودة
    /// هي نسبة الناتج المعروض لا المصدر.
    static func applyingAspect(to crop: CropSettings,
                               imageSize: CGSize) -> CropSettings {
        var result = clamp(crop)
        guard imageSize.width > 0, imageSize.height > 0,
              var ratio = ratio(forName: result.aspectName,
                                imageSize: imageSize) else {
            return result
        }
        if result.quarterTurns % 2 != 0 {
            ratio = 1 / ratio
        }

        // الحساب بالبكسل: النسبة بالمُطبّع تختلف ما لم تكن
        // الصورة مربعة.
        let current = pixelRect(crop: result, in: imageSize)
        guard current.width > 0, current.height > 0 else { return result }
        let target = CGFloat(ratio)
        let currentRatio = current.width / current.height
        var size = current.size
        if currentRatio > target {
            size.width = current.height * target
        } else {
            size.height = current.width / target
        }
        let fitted = CGRect(
            x: current.midX - size.width / 2,
            y: current.midY - size.height / 2,
            width: size.width,
            height: size.height)
        let normalized = normalizedRect(fitted, in: imageSize)
        result.width = Double(normalized.width)
        result.height = Double(normalized.height)
        // المستطيل داخل الإطار أصلًا؛ يُضغط الأصل فقط احتياطًا
        // لأخطاء عشرية، دون مساس بالبُعدين حتى لا تنكسر النسبة
        // (قصّ صغير جدًا قد ينزل بُعده عن الحد الأدنى في clamp).
        result.x = clampedOrigin(Double(normalized.origin.x),
                                 dimension: result.width)
        result.y = clampedOrigin(Double(normalized.origin.y),
                                 dimension: result.height)
        return result
    }

    // MARK: - التسوية (Straighten)

    /// أكبر مقياس (≤ 1) لإطار بنسبة `aspect` (العرض ÷ الارتفاع)
    /// بعد تدويره `angleDegrees` بحيث يبقى كاملًا داخل الإطار
    /// الأصلي دون زوايا فارغة. زاوية صفر تعيد 1، ونسبة غير
    /// صالحة تعيد 1 (بلا تصغير).
    static func straightenInscribedScale(angleDegrees: Double,
                                         aspect: Double) -> Double {
        guard aspect > 0, aspect.isFinite, angleDegrees.isFinite else {
            return 1
        }
        let radians = abs(angleDegrees) * Double.pi / 180
        let cosine = abs(cos(radians))
        let sine = abs(sin(radians))
        // إطار عرضه aspect وارتفاعه 1؛ صندوقه المحيط بعد التدوير
        // عرضه aspect·cos + sin وارتفاعه aspect·sin + cos،
        // والمقياس الأكبر هو الأصغر من قيدي العرض والارتفاع.
        let widthLimit = aspect / (aspect * cosine + sine)
        let heightLimit = 1 / (aspect * sine + cosine)
        return min(1, widthLimit, heightLimit)
    }

    // MARK: - الضغط داخل الإطار

    /// يضغط القص داخل 0...1 بحد أدنى للبُعدين، ويطبّع الدوران
    /// الربعي إلى 0...3، ويصلح القيم غير المنتهية. الانعكاسات
    /// واسم النسبة يُحفظان (الاسم الفارغ يعود «حر»).
    static func clamp(_ crop: CropSettings) -> CropSettings {
        var result = crop
        result.width = clampedDimension(crop.width)
        result.height = clampedDimension(crop.height)
        result.x = clampedOrigin(crop.x, dimension: result.width)
        result.y = clampedOrigin(crop.y, dimension: result.height)
        result.quarterTurns = ((crop.quarterTurns % 4) + 4) % 4
        if result.aspectName.isEmpty {
            result.aspectName = "حر"
        }
        return result
    }

    /// ضغط مستطيل مُطبّع داخل وحدة الإطار بنفس قواعد `clamp`.
    static func clamp(rect: CGRect) -> CGRect {
        let width = clampedDimension(Double(rect.width))
        let height = clampedDimension(Double(rect.height))
        return CGRect(
            x: clampedOrigin(Double(rect.origin.x), dimension: width),
            y: clampedOrigin(Double(rect.origin.y), dimension: height),
            width: width,
            height: height)
    }

    private static func clampedDimension(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return 1 }
        return min(1, max(minimumDimension, value))
    }

    private static func clampedOrigin(_ value: Double,
                                      dimension: Double) -> Double {
        let origin = value.isFinite ? value : 0
        return min(1 - dimension, max(0, origin))
    }

    // MARK: - حجم الناتج

    /// حجم الناتج بالبكسل بعد القص والدوران الربعي: يُقرَّب
    /// لأقرب بكسل وبحد أدنى 1، ويُبدَّل البُعدان عند دوران فردي.
    static func outputSize(crop: CropSettings, imageSize: CGSize,
                           quarterTurns: Int) -> CGSize {
        let clampedCrop = clamp(crop)
        var width = (CGFloat(clampedCrop.width) * imageSize.width).rounded()
        var height = (CGFloat(clampedCrop.height)
            * imageSize.height).rounded()
        width = max(1, width.isFinite ? width : 1)
        height = max(1, height.isFinite ? height : 1)
        let turns = ((quarterTurns % 4) + 4) % 4
        if turns % 2 != 0 {
            swap(&width, &height)
        }
        return CGSize(width: width, height: height)
    }

    /// حجم الناتج مستخدمًا دوران القص نفسه.
    static func outputSize(crop: CropSettings, imageSize: CGSize)
        -> CGSize {
        outputSize(crop: crop, imageSize: imageSize,
                   quarterTurns: crop.quarterTurns)
    }
}
