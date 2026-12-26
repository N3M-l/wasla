import SwiftUI

/// تنقّل بمرجع المحرر البصري (2026-12-27): أسود وأحمر مرجاني.
/// على الآيفون شريط سفلي بأيقونات وعناوين صغيرة والمفعّل أحمر،
/// وعلى الآيباد سكة جانبية نحيفة والمفعّل بخلفية حمراء كما سكة
/// أدوات المحرر في المرجع. مظهر داكن مفروض على التطبيق كله.
struct ContentView: View {
    enum Section: String, CaseIterable, Identifiable {
        case match = "مباراة"
        case shoot = "تصوير"
        case photobooth = "فوتوبوث"
        case camera = "كاميرا"
        var id: String { rawValue }
        var accessibilityID: String {
            switch self {
            case .match: return "section-match"
            case .shoot: return "section-shoot"
            case .photobooth: return "section-photobooth"
            case .camera: return "section-camera"
            }
        }
        var icon: String {
            switch self {
            case .match: return "sportscourt"
            case .shoot: return "camera.viewfinder"
            case .photobooth: return "person.crop.rectangle.stack"
            case .camera: return "camera"
            }
        }
    }

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var section: Section = .match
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
        .preferredColorScheme(.dark)
    }

    private var content: some View {
        Group {
            switch section {
            case .match: MatchView()
            case .shoot: ShootView(engine: cameraEngine)
            case .photobooth: PhotoboothView()
            case .camera: CameraView(engine: cameraEngine)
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

    private func tabButton(_ item: Section, isRail: Bool) -> some View {
        let isSelected = section == item
        return Button {
            section = item
        } label: {
            VStack(spacing: 3) {
                Image(systemName: item.icon)
                    .font(.system(size: 19, weight: .regular))
                Text(item.rawValue)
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
        .foregroundStyle(isRail && isSelected ? .white
                         : isSelected ? WaslaTheme.accent
                                      : WaslaTheme.textSecondary)
        .accessibilityIdentifier(item.accessibilityID)
        .accessibilityLabel(item.rawValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
