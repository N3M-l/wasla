import SwiftUI

/// الإعدادات (المرحلة 10): مظهر ولغة وإصدار واختصارات وخصوصية.
/// كل خيار هنا عامل فعليًا ويُحفظ فورًا.
struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var diagnostics = DiagnosticLog.shared
    @State private var showDiagnostics = false

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    var body: some View {
        VStack(spacing: 0) {
            WaslaTopBar(title: settings.t("الإعدادات", "Settings"),
                        subtitle: settings.t("المظهر واللغة والخصوصية",
                                             "Appearance, language, privacy"))
            Form {
                Section(settings.t("المظهر", "Appearance")) {
                    // حاوية وصول صريحة: معرّف المنتقي المجزّأ وحده
                    // لا يظهر في شجرة الوصول على الآيفون داخل Form.
                    VStack(spacing: 0) {
                        Picker(settings.t("المظهر", "Appearance"),
                               selection: $settings.appearance) {
                            ForEach(AppSettings.Appearance.allCases) { item in
                                Text(item.label(settings.language)).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("settings-appearance")
                }
                Section(settings.t("اللغة", "Language")) {
                    VStack(spacing: 0) {
                        Picker(settings.t("اللغة", "Language"),
                               selection: $settings.language) {
                            ForEach(AppSettings.Language.allCases) { item in
                                Text(item.label).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("settings-language")
                    Text(settings.t("اتجاه الواجهة يتبع اللغة فورًا. شاشات التحرير التفصيلية عربية حاليًا.",
                                    "Layout direction follows the language immediately. Detailed editor screens are Arabic for now."))
                        .font(.caption)
                        .foregroundStyle(WaslaTheme.textSecondary)
                }
                Section(settings.t("اختصارات لوحة المفاتيح", "Keyboard shortcuts")) {
                    shortcutRow("⌘1", settings.t("المباراة", "Match"))
                    shortcutRow("⌘2", settings.t("تصوير", "Shoot"))
                    shortcutRow("⌘3", settings.t("فوتوبوث", "Photobooth"))
                    shortcutRow("⌘4", settings.t("الكاميرا", "Camera"))
                    shortcutRow("⌘5", settings.t("الإعدادات", "Settings"))
                    shortcutRow("⌘Z / ⇧⌘Z", settings.t("تراجع / إعادة في المحرر",
                                                      "Undo / redo in editor"))
                }
                Section(settings.t("الخصوصية", "Privacy")) {
                    Text(settings.t("الصور والجلسات محلية على جهازك. لا رفع سحابي ولا تتبع. كلمات مرور الكاميرات محفوظة في Keychain على هذا الجهاز. إذا تغيّر فريق توقيع التطبيق فقد تحتاج لإدخالها من جديد. لا ترسل كلمة المرور لأحد.",
                                    "Photos and sessions stay on your device. No cloud upload, no tracking. Camera passwords stay in Keychain on this device. After a signing team change you may need to enter them again. Never share your password."))
                        .font(.caption)
                        .foregroundStyle(WaslaTheme.textSecondary)
                }
                Section(settings.t("التشخيص", "Diagnostics")) {
                    Button {
                        showDiagnostics = true
                    } label: {
                        HStack {
                            Label(settings.t("سجل الأخطاء والتشخيص",
                                             "Error & diagnostics log"),
                                  systemImage: "stethoscope")
                            Spacer()
                            Text("\(diagnostics.entries.count)")
                                .foregroundStyle(WaslaTheme.textSecondary)
                                .monospacedDigit()
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings-diagnostics")
                    Text(settings.t("أخطاء الاتصال والنقل والاستقبال والتصدير تُسجل تلقائيًا هنا، وتُصدَّر بتقرير واحد عند الحاجة. لا كلمات مرور في السجل.",
                                    "Connection, transfer, receive and export errors are logged here automatically and export as one report. No passwords are ever logged."))
                        .font(.caption)
                        .foregroundStyle(WaslaTheme.textSecondary)
                }
                Section(settings.t("عن وَصلة", "About Wasla")) {
                    HStack {
                        Text(settings.t("الإصدار", "Version"))
                        Spacer()
                        Text(version).foregroundStyle(WaslaTheme.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("settings-version")
                }
            }
            .scrollContentBackground(.hidden)
        }
        .waslaScreen()
        .sheet(isPresented: $showDiagnostics) { DiagnosticsView() }
    }

    private func shortcutRow(_ keys: String, _ label: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(keys)
                .font(.caption.monospaced())
                .foregroundStyle(WaslaTheme.textSecondary)
                .environment(\.layoutDirection, .leftToRight)
        }
        .frame(minHeight: 44)
    }
}
