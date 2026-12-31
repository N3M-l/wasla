import SwiftUI

/// تنقّل بمرجع المحرر البصري (2026-12-27): ألواح محايدة وتمييز نعناعي.
/// على الآيفون شريط سفلي بأيقونات وعناوين صغيرة والمفعّل أحمر،
/// وعلى الآيباد سكة جانبية نحيفة والمفعّل بخلفية مميزة كما سكة
/// أدوات المحرر في المرجع. مظهر داكن مفروض على التطبيق كله.
struct ContentView: View {
    enum Section: String, CaseIterable, Identifiable {
        case match = "مباراة"
        case shoot = "تصوير"
        case photobooth = "فوتوبوث"
        case camera = "كاميرا"
        case settings = "إعدادات"
        var id: String { rawValue }
        var accessibilityID: String {
            switch self {
            case .match: return "section-match"
            case .shoot: return "section-shoot"
            case .photobooth: return "section-photobooth"
            case .camera: return "section-camera"
            case .settings: return "section-settings"
            }
        }
        var icon: String {
            switch self {
            case .match: return "sportscourt"
            case .shoot: return "camera.viewfinder"
            case .photobooth: return "person.crop.rectangle.stack"
            case .camera: return "camera"
            case .settings: return "gearshape"
            }
        }
    }

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject private var settings: AppSettings
    /// حالة واجهة محفوظة: آخر قسم يبقى بعد الإغلاق (المرحلة 10).
    @AppStorage("wasla.ui.section") private var sectionRaw = Section.match.rawValue
    private var section: Section {
        get { Section(rawValue: sectionRaw) ?? .match }
        nonmutating set { sectionRaw = newValue.rawValue }
    }
    @StateObject private var cameraEngine = CameraEngine()

    var body: some View {
        Group {
            if horizontalSizeClass == .compact {
                VStack(spacing: 0) {
                    content
                    bottomBar
                }
            } else {
                HStack(spacing: 0) {
                    sideRail
                    Rectangle()
                        .fill(WaslaTheme.hairline)
                        .frame(width: 1)
                    content
                }
            }
        }
        .background(WaslaTheme.background)
        .tint(WaslaTheme.accent)
    }

    private var content: some View {
        Group {
            switch section {
            case .match: MatchView()
            case .shoot: ShootView(engine: cameraEngine)
            case .photobooth: PhotoboothView()
            case .camera: CameraView(engine: cameraEngine)
            case .settings: SettingsView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - شريط سفلي (آيفون)

    private var bottomBar: some View {
        VStack(spacing: 0) {
            WaslaHairline()
            HStack(spacing: 0) {
                ForEach(Section.allCases) { item in
                    tabButton(item, isRail: false)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 2)
            .background(WaslaTheme.panel)
        }
    }

    // MARK: - شريط جانبي نحيف (آيباد)

    private var sideRail: some View {
        VStack(spacing: 4) {
            Text("وَصلة")
                .font(.caption.weight(.semibold))
                .foregroundStyle(WaslaTheme.textPrimary)
                .lineLimit(1)
                .padding(.vertical, 12)
            ForEach(Section.allCases) { item in
                tabButton(item, isRail: true)
                    .frame(width: 72)
            }
            Spacer(minLength: 4)
        }
        .frame(width: 84)
        .background(WaslaTheme.background)
    }

    private func label(for item: Section) -> String {
        switch item {
        case .match: return settings.t("مباراة", "Match")
        case .shoot: return settings.t("تصوير", "Shoot")
        case .photobooth: return settings.t("فوتوبوث", "Photobooth")
        case .camera: return settings.t("كاميرا", "Camera")
        case .settings: return settings.t("إعدادات", "Settings")
        }
    }

    private func shortcutKey(for item: Section) -> KeyEquivalent {
        switch item {
        case .match: return "1"
        case .shoot: return "2"
        case .photobooth: return "3"
        case .camera: return "4"
        case .settings: return "5"
        }
    }

    private func tabButton(_ item: Section, isRail: Bool) -> some View {
        let isSelected = section == item
        return Button {
            section = item
        } label: {
            VStack(spacing: 3) {
                Image(systemName: item.icon)
                    .font(.system(size: 19, weight: .regular))
                Text(label(for: item))
                    .font(.caption2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: isRail ? 58 : 52)
            .background(isRail && isSelected ? WaslaTheme.accent
                                             : Color.clear,
                        in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isRail && isSelected ? WaslaTheme.onAccent
                         : isSelected ? WaslaTheme.accent
                                      : WaslaTheme.textSecondary)
        .accessibilityIdentifier(item.accessibilityID)
        .accessibilityLabel(label(for: item))
        .keyboardShortcut(shortcutKey(for: item), modifiers: .command)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
