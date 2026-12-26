import SwiftUI

/// الفوتوبوث: إعدادات المناسبة وشاشة ضيوف.
/// الالتقاط الفعلي غير منفذ بعد (يحتاج كاميرا الجهاز أو كاميرا
/// خارجية — مرحلة لاحقة)، فلا صور بديلة ولا إيهام بنجاح التصوير:
/// زر البدء معطّل مع شرح صريح حتى يُربط مصدر التقاط حقيقي.
/// الواجهة بمرجع المحرر البصري: أسود وأحمر مرجاني وألواح مدمجة.
struct PhotoboothView: View {
    @State private var eventName = ""
    @State private var shotCount = 3
    @State private var guestMode = false

    var body: some View {
        VStack(spacing: 0) {
            WaslaTopBar(title: "فوتوبوث",
                        subtitle: "إعدادات المناسبة وشاشة الضيوف")
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    settingsPanel
                    notePanel
                    Button {
                        guestMode = true
                    } label: {
                        Label("معاينة شاشة الضيوف", systemImage: "play.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(WaslaTheme.accent,
                                        in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(14)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
        }
        .waslaScreen()
        .fullScreenCover(isPresented: $guestMode) {
            guestScreen
        }
    }

    private var settingsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("المناسبة")
                .font(.caption.weight(.semibold))
                .foregroundStyle(WaslaTheme.textSecondary)
            TextField("اسم المناسبة", text: $eventName)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(WaslaTheme.background,
                            in: RoundedRectangle(cornerRadius: 8))
            Stepper("عدد اللقطات: \(shotCount)", value: $shotCount, in: 3...4)
                .font(.subheadline)
                .frame(minHeight: 44)
        }
        .padding(14)
        .background(WaslaTheme.panel, in: RoundedRectangle(cornerRadius: 10))
    }

    private var notePanel: some View {
        Label("الالتقاط الفعلي غير منفذ بعد — يُربط بكاميرا الجهاز أو الكاميرا الخارجية في مرحلة الفوتوبوث، ولن تُعرض صور بديلة.",
              systemImage: "camera.badge.ellipsis")
            .font(.caption)
            .foregroundStyle(WaslaTheme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(WaslaTheme.panel, in: RoundedRectangle(cornerRadius: 10))
    }

    private var guestScreen: some View {
        ZStack(alignment: .topLeading) {
            WaslaTheme.background.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "person.crop.rectangle.stack")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(WaslaTheme.textSecondary)
                Text(eventName.isEmpty ? "فوتوبوث" : eventName)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(WaslaTheme.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Text("الكاميرا غير موصلة بعد — الالتقاط الفعلي يُفعَّل عند ربط كاميرا الجهاز أو الكاميرا الخارجية.")
                    .font(.subheadline)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
                Button {
                } label: {
                    Text("ابدأ")
                        .font(.headline)
                        .lineLimit(1)
                        .frame(maxWidth: 320, minHeight: 56)
                }
                .buttonStyle(.bordered)
                .tint(WaslaTheme.textSecondary)
                .disabled(true)
                .accessibilityLabel("ابدأ — معطّل حتى ربط كاميرا فعلية")
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            WaslaIconButton(icon: "xmark", label: "إغلاق شاشة الضيوف") {
                guestMode = false
            }
            .padding(10)
        }
        .preferredColorScheme(.dark)
    }
}
