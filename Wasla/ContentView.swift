import SwiftUI

/// واجهة هادئة للآيباد أولًا: شريط تنقل جانبي واحد، وكل شاشة مهمة واحدة.
struct ContentView: View {
    enum Section: String, CaseIterable, Identifiable {
        case shoot = "تصوير"
        case match = "مباراة"
        case photobooth = "فوتو بوث"
        case camera = "الكاميرا"
        var id: String { rawValue }
        var accessibilityID: String {
            switch self {
            case .shoot: return "section-shoot"
            case .match: return "section-match"
            case .photobooth: return "section-photobooth"
            case .camera: return "section-camera"
            }
        }
        var icon: String {
            switch self {
            case .shoot: return "camera.viewfinder"
            case .match: return "sportscourt"
            case .photobooth: return "person.crop.rectangle.stack"
            case .camera: return "camera"
            }
        }
    }

    @State private var section: Section? = .match
    @StateObject private var cameraEngine = CameraEngine()

    var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $section) { item in
                Label(item.rawValue, systemImage: item.icon)
                    .font(.title3)
                    .frame(minHeight: 48)
                    .tag(item)
                    .accessibilityIdentifier(item.accessibilityID)
            }
            .navigationTitle("وَصلة")
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 260)
        } detail: {
            switch section ?? .match {
            case .shoot: ShootView(engine: cameraEngine)
            case .match: MatchView()
            case .photobooth: PhotoboothView()
            case .camera: CameraView(engine: cameraEngine)
            }
        }
        .tint(.red)
    }
}
