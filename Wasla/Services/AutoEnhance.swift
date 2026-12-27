import Foundation

/// زر «أوتو»: من المرحلة 07 يعتمد التحليل الذكي الكامل
/// (إحصاءات بكسل + Vision على الجهاز) بدل المتوسط البسيط،
/// فيبقى مسار أوتو واحد في المكتبة والمحرر. الوصفة مقترحة
/// ومراجعة المستخدم قبل التطبيق في الواجهتين.
enum AutoEnhance {
    static func analyze(data: Data, iso: Int?) -> EditSettings {
        VisionSmartAnalyzer.analyze(data: data, iso: iso)?
            .suggestedEdit ?? EditSettings()
    }
}
