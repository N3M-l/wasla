import SwiftUI

/// التصوير: معاينة كبيرة، شريط قيم واحد، زر غالق كبير.
/// الضغط على أي قيمة يفتح منزلقًا واحدًا كبيرًا.
struct ShootView: View {
    @StateObject private var camera = MockCameraService()
    @State private var iso = 250
    @State private var shutter = "1/160"
    @State private var aperture = 4.0
    private enum EditingValue: String, Identifiable {
        case shutter, aperture, iso
        var id: String { rawValue }
    }
    @State private var editingValue: EditingValue?

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Rectangle().fill(.black)
                if let image = camera.liveViewImage {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "camera.viewfinder").font(.system(size: 56))
                        Text(camera.cameraName).font(.title3)
                        Text("الربط الفعلي غير منفذ بعد — يحتاج محرك ربط متعدد الماركات واختبارًا على كاميرتك")
                            .font(.callout).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(.white)
                    .padding()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))

            HStack(spacing: 8) {
                valueButton("الغالق", shutter) { editingValue = .shutter }
                valueButton("الفتحة", "f/\(String(format: "%.1f", aperture))") { editingValue = .aperture }
                valueButton("الحساسية", "\(iso)") { editingValue = .iso }
                Button {
                    // الالتقاط معطّل: لا كاميرا موصلة فعليًا بعد.
                } label: {
                    Circle().fill(.white).frame(width: 64, height: 64)
                        .overlay(Circle().stroke(.red, lineWidth: 4))
                }
                .disabled(true)
                .accessibilityLabel("التقاط — معطّل حتى توصيل كاميرا فعليًا")
            }
        }
        .padding(16)
        .navigationTitle("التصوير")
        .sheet(item: $editingValue) { value in
            VStack(spacing: 20) {
                Text(value == .iso ? "الحساسية" : value == .aperture ? "فتحة العدسة" : "سرعة الغالق")
                    .font(.title2)
                if value == .iso {
                    Slider(value: Binding(get: { Double(iso) }, set: { iso = Int($0) }),
                           in: 100...25600, step: 50)
                    Text("\(iso)").font(.title).monospacedDigit()
                } else if value == .aperture {
                    Slider(value: $aperture, in: 1.4...16, step: 0.1)
                    Text("f/\(String(format: "%.1f", aperture))").font(.title).monospacedDigit()
                } else {
                    Picker("الغالق", selection: $shutter) {
                        ForEach(["1/30", "1/60", "1/125", "1/160", "1/250", "1/500", "1/1000", "1/2000"], id: \.self) {
                            Text($0)
                        }
                    }
                    .pickerStyle(.wheel)
                }
                Button("تم") { editingValue = nil }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
            .padding(24)
            .presentationDetents([.medium])
        }
    }

    private func valueButton(_ title: String, _ value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(value).font(.title3).monospacedDigit().lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
        }
        .buttonStyle(.bordered)
    }
}

