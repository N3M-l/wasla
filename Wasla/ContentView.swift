import SwiftUI

/// تنقّل بأسلوب Lightroom Mobile: على الآيفون شريط سفلي بأيقونات
/// وعناوين صغيرة، وعلى الآيباد شريط جانبي نحيف بنفس النظام.
/// مظهر داكن محايد مفروض على التطبيق كله، ولون تمييز واحد هادئ.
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
                    tabButton(item)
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
                tabButton(item)
                    .frame(width: 72)
            }
            Spacer(minLength: 4)
        }
        .frame(width: 84)
        .background(WaslaTheme.panel)
    }

    private func tabButton(_ item: Section) -> some View {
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
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(isSelected ? WaslaTheme.panelElevated : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? WaslaTheme.accent : WaslaTheme.textSecondary)
        .accessibilityIdentifier(item.accessibilityID)
        .accessibilityLabel(item.rawValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
