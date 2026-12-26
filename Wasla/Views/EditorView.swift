import SwiftUI

/// محرر هادئ: صورة كبيرة، شريط بريستات، ومنزلقات مجمعة.
/// المعاينة كاملة الدقة، والحدة محفوظة، وفحص 100٪ بالتكبير.
struct EditorView: View {
    @Binding var photo: PhotoItem
    @Environment(\.dismiss) private var dismiss
    @State private var rendered: UIImage?

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                VStack(spacing: 12) {
                    if let rendered {
                        Image(uiImage: rendered)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    presetStrip
                }
                .padding(16)

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        Button {
                            if let data = photo.previewData {
                                photo.edit = AutoEnhance.analyze(data: data, iso: photo.iso)
                                photo.appliedPresetName = "أوتو"
                            }
                        } label: {
                            Label("أوتو — إضاءة ولون وزاوية", systemImage: "sparkles")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)

                        group("الإضاءة") {
                            slider("التعريض", \.exposure, -3...3)
                            slider("التباين", \.contrast, -100...100)
                            slider("الإضاءات", \.highlights, -100...100)
                            slider("الظلال", \.shadows, -100...100)
                        }
                        group("اللون") {
                            slider("حرارة اللون", \.temperature, -2000...2000)
                            slider("الصبغة", \.tint, -100...100)
                            slider("الحيوية", \.vibrance, -100...100)
                            slider("التشبع", \.saturation, -100...100)
                        }
                        group("التفاصيل") {
                            slider("الوضوح", \.clarity, -100...100)
                            slider("إزالة الضباب", \.dehaze, -100...100)
                            slider("الحدة", \.sharpness, 0...100)
                            slider("تقليل النويز", \.noiseReduction, 0...100)
                            slider("تسوية الأفق", \.straighten, -15...15)
                        }
                        Button("إرجاع للأصل", role: .destructive) {
                            photo.edit = EditSettings()
                            photo.appliedPresetName = nil
                        }
                        .controlSize(.large)
                    }
                    .padding(16)
                }
                .frame(width: 340)
            }
            .navigationTitle(photo.fileName)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("تم") { dismiss() }
                }
            }
            .onAppear { rerender() }
            .onChange(of: photo.edit) { rerender() }
        }
    }

    private var presetStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(PresetLibrary.all) { preset in
                    Button(preset.name) {
                        photo.edit = preset.edit
                        photo.appliedPresetName = preset.name
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .tint(photo.appliedPresetName == preset.name ? .red : .primary)
                }
            }
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            content()
        }
    }

    private func slider(_ title: String,
                        _ keyPath: WritableKeyPath<EditSettings, Double>,
                        _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: "%.0f", photo.edit[keyPath: keyPath]))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: Binding(
                get: { photo.edit[keyPath: keyPath] },
                set: { photo.edit[keyPath: keyPath] = $0 }
            ), in: range)
            .frame(minHeight: 36)
        }
    }

    private func rerender() {
        guard let data = photo.previewData else { return }
        let edit = photo.edit
        Task.detached(priority: .userInitiated) {
            let image = ImageEditor.render(data: data, edit: edit)
            await MainActor.run { rendered = image }
        }
    }
}
