import Foundation
import CoreGraphics

/// يستخرج معاينة JPEG المدمجة من ملفات RAW عبر الماركات
/// (CR2/CR3 وNEF وARW وRAF وRW2 وORF وDNG).
///
/// وجود المعاينة المدمجة ودقتها يختلفان باختلاف الصيغة والموديل:
/// بعض الكاميرات تدمج معاينة كاملة الدقة، وبعضها مصغّرة أو بلا معاينة.
/// كل صيغة تحتاج عينات حقيقية من كاميرات فعلية للتحقق قبل ادعاء
/// أن المعاينة كاملة الدقة لتلك الصيغة.
///
/// تنبيه مهم تعلّمناه بالتجربة: أضخم مقطع JPEG داخل CR2 هو بيانات RAW
/// الخام مضغوطة Lossless ‏(SOF3، 14-بت، مكوّنان)، وفكّها يعطي صورة سوداء.
/// لذلك نقبل فقط SOF0/1/2 بعمق 8-بت و3 مكوّنات، ونرتّب بالمساحة لا بالحجم.
enum EmbeddedPreviewExtractor {

    struct Result {
        let data: Data
        let size: CGSize
    }

    private struct Candidate {
        let range: Range<Int>
        let width: Int
        let height: Int
        var area: Int { width * height }
    }

    static func extract(from data: Data) -> Result? {
        let bytes = [UInt8](data)
        var candidates: [Candidate] = []
        var i = 0
        while i + 3 < bytes.count {
            // بداية JPEG: FF D8 FF
            if bytes[i] == 0xFF, bytes[i + 1] == 0xD8, bytes[i + 2] == 0xFF {
                if let (end, w, h) = parseJPEG(bytes, start: i) {
                    candidates.append(Candidate(range: i..<end, width: w, height: h))
                    i = end
                    continue
                }
            }
            i += 1
        }
        guard let best = candidates.max(by: { $0.area < $1.area }) else { return nil }
        return Result(data: data.subdata(in: best.range),
                      size: CGSize(width: best.width, height: best.height))
    }

    /// يحلّل مقطع JPEG: يعيد نهايته وأبعاده إن كان قابلًا للعرض.
    private static func parseJPEG(_ b: [UInt8], start: Int) -> (end: Int, width: Int, height: Int)? {
        var i = start + 2
        var width = 0, height = 0
        var displayable = false
        while i + 3 < b.count {
            guard b[i] == 0xFF else { return nil }
            var marker = b[i + 1]
            while marker == 0xFF { i += 1; guard i + 1 < b.count else { return nil }; marker = b[i + 1] }
            if marker == 0xD9 { // EOI
                return displayable ? (i + 2, width, height) : nil
            }
            if marker == 0xDA { // SOS: بيانات مضغوطة حتى EOI
                guard displayable else { return nil }
                var j = i + 2
                while j + 1 < b.count {
                    if b[j] == 0xFF, b[j + 1] == 0xD9 { return (j + 2, width, height) }
                    if b[j] == 0xFF, b[j + 1] == 0x00 { j += 2; continue }
                    j += 1
                }
                return nil
            }
            let length = Int(b[i + 2]) << 8 | Int(b[i + 3])
            guard length >= 2, i + 2 + length <= b.count else { return nil }
            // SOF0/1/2 فقط قابلة للعرض؛ SOF3 هو بيانات RAW الخام
            if marker == 0xC0 || marker == 0xC1 || marker == 0xC2 {
                let precision = b[i + 4]
                height = Int(b[i + 5]) << 8 | Int(b[i + 6])
                width = Int(b[i + 7]) << 8 | Int(b[i + 8])
                let components = b[i + 9]
                displayable = (precision == 8 && components == 3)
            }
            i += 2 + length
        }
        return nil
    }
}
