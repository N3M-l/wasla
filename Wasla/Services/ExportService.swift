import Foundation
import UIKit
import Photos

/// استخراج ومشاركة بكامل الجودة: الأبعاد كما هي، JPEG بجودة 0.99،
/// وبلا تعديل تُسلَّم المعاينة المدمجة كما هي دون إعادة ضغط.
/// كل تصدير باسم فريد لا يستبدل ملفًا موجودًا، والأخطاء تُرمى لا تُبتلع.
enum ExportService {

    /// يكتب الصورة المعدّلة في ملف مؤقت فريد الاسم جاهز للمشاركة.
    /// - Throws: WaslaError عند غياب المعاينة أو فشل الرسم أو الكتابة.
    static func exportEdited(_ photo: PhotoItem,
                             directory: URL = FileManager.default.temporaryDirectory) throws -> URL {
        guard let data = photo.previewData else {
            throw WaslaError.noPreview(name: photo.fileName)
        }
        let base = (photo.fileName as NSString).deletingPathExtension + "-edited"
        let url = UniqueFileName.uniqueURL(in: directory, baseName: base, pathExtension: "jpg")
        let payload: Data
        if photo.edit.isNeutral {
            // بلا تعديل: المعاينة المدمجة كما هي، صفر فقدان
            payload = data
        } else {
            guard let image = ImageEditor.render(data: data, edit: photo.edit),
                  let jpeg = image.jpegData(compressionQuality: 0.99) else {
                throw WaslaError.renderFailed(name: photo.fileName)
            }
            payload = jpeg
        }
        do {
            try payload.write(to: url, options: [.atomic])
        } catch {
            throw WaslaError.fileWriteFailed(name: url.lastPathComponent)
        }
        return url
    }

    /// حفظ في مكتبة الصور بكامل الدقة.
    static func saveToLibrary(_ photo: PhotoItem) async throws {
        let url = try exportEdited(photo)
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
        }
    }

    // رفع Google Drive: يحتاج تسجيل دخول Google داخل التطبيق
    // (GoogleSignIn + Drive API برفع قابل للاستئناف Resumable Upload)
    // في مجلد باسم المباراة، مع قائمة انتظار تعيد المحاولة عند انقطاع الشبكة.
    // نقطة الدمج هنا، ولا يُفعَّل قبل إضافة بيانات اعتماد OAuth الخاصة بالمستخدم.
}
