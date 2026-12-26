import SwiftUI
import SwiftData

@main
struct WaslaApp: App {
    /// حاوية قاعدة البيانات المحلية. عند فشل فتحها نعرض شاشة استرداد
    /// صريحة ولا نسقط بصمت إلى قاعدة ذاكرة مؤقتة تضيّع جلسات المستخدم.
    private let containerResult: Result<ModelContainer, Error> = {
        do {
            let schema = Schema([SessionRecord.self, PhotoRecord.self, SavedCameraRecord.self])
            let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
            return .success(try ModelContainer(for: schema, configurations: [config]))
        } catch {
            return .failure(error)
        }
    }()

    var body: some Scene {
        WindowGroup {
            switch containerResult {
            case .success(let container):
                ContentView()
                    .environment(\.layoutDirection, .rightToLeft)
                    .modelContainer(container)
            case .failure(let error):
                DatabaseRecoveryView(error: error)
                    .environment(\.layoutDirection, .rightToLeft)
            }
        }
    }
}

/// حالة آمنة عند تعذر فتح قاعدة البيانات: لا حذف ولا استبدال،
/// فقط شرح عربي وإرشاد لإعادة التشغيل أو استعادة نسخة احتياطية.
struct DatabaseRecoveryView: View {
    let error: Error

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(.system(size: 52))
                .foregroundStyle(.secondary)
            Text("تعذّر فتح قاعدة بيانات الجلسات")
                .font(.title2.bold())
            Text("لم يُحذف أي شيء. أغلق التطبيق وأعد فتحه، وإن تكرر الخطأ استعد جلستك من نسخة احتياطية صدّرتها سابقًا.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text(error.localizedDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: 520)
    }
}
