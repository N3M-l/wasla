import SwiftUI
import SwiftData

@main
struct WaslaApp: App {
    @StateObject private var settings = AppSettings()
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
            Group {
                switch containerResult {
                case .success(let container):
                    ContentView()
                        .environmentObject(settings)
                        .environment(\.layoutDirection, settings.language.layoutDirection)
                        .environment(\.locale, settings.language.locale)
                        .modelContainer(container)
                case .failure(let error):
                    DatabaseRecoveryView(error: error)
                        .environment(\.layoutDirection, settings.language.layoutDirection)
                }
            }
            // مظهر ليلي/نهاري/نظام من الإعدادات (المرحلة 10)
            .preferredColorScheme(settings.appearance.colorScheme)
            .tint(WaslaTheme.accent)
        }
    }
}

/// حالة آمنة عند تعذر فتح قاعدة البيانات: لا حذف ولا استبدال،
/// فقط شرح عربي وإرشاد لإعادة التشغيل أو استعادة نسخة احتياطية.
struct DatabaseRecoveryView: View {
    let error: Error

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(WaslaTheme.textSecondary)
            Text("تعذّر فتح قاعدة بيانات الجلسات")
                .font(.headline)
            Text("لم يُحذف أي شيء. أغلق التطبيق وأعد فتحه، وإن تكرر الخطأ استعد جلستك من نسخة احتياطية صدّرتها سابقًا.")
                .font(.caption)
                .foregroundStyle(WaslaTheme.textSecondary)
                .multilineTextAlignment(.center)
            Text(error.localizedDescription)
                .font(.caption2)
                .foregroundStyle(WaslaTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .waslaScreen()
    }
}
