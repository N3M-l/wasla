import Foundation
import UIKit
import Photos

/// استخراج ومشاركة بكامل الجودة: الأبعاد كما هي، JPEG بجودة 0.99،
/// وبلا تعديل يُسلَّم الملف الأصلي كما هو دون إعادة ضغط.
enum ExportService {

    /// يكتب الصورة المعدّلة في ملف مؤقت جاهز للمشاركة أو الرفع.
    static func exportEdited(_ photo: PhotoItem) -> URL? {
        guard let data = photo.previewData else { return nil }
        let name = (photo.fileName as NSString).deletingPathExtension + "-edited.jpg"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        if photo.edit.isNeutral {
            // بلا تعديل: المعاينة المدمجة كما هي، صفر فقدان
            try? data.write(to: url)
            return url
        }
        guard let image = ImageEditor.render(data: data, edit: photo.edit),
              let jpeg = image.jpegData(compressionQuality: 0.99) else { return nil }
        try? jpeg.write(to: url)
        return url
    }

    /// حفظ في مكتبة الصور بكامل الدقة.
    static func saveToLibrary(_ photo: PhotoItem) async throws {
        guard let url = exportEdited(photo) else { return }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
        }
    }

    // رفع Google Drive: يحتاج تسجيل دخول Google داخل التطبيق
    // (GoogleSignIn + Drive API برفع قابل للاستئناف Resumable Upload)
    // في مجلد باسم المباراة، مع قائمة انتظار تعيد المحاولة عند انقطاع الشبكة.
    // نقطة الدمج هنا، ولا يُفعَّل قبل إضافة بيانات اعتماد OAuth الخاصة بالمستخدم.
}
