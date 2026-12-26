import SwiftUI

/// محرر هادئ: صورة كبيرة، شريط بريستات، ومنزلقات مجمعة.
/// الرسم في الخلفية مع إلغاء العملية القديمة عند كل تعديل جديد،
/// ونتائج الأجيال القديمة تُهمل فلا يطغى رسم متأخر على الأحدث.
struct EditorView: View {
    @Binding var photo: PhotoItem
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var isCompact: Bool { horizontalSizeClass == .compact }
    @State private var rendered: UIImage?
    @State private var renderTask: Task<Void, Never>?
    @State private var renderGeneration = 0
    @State private var autoTask: Task<Void, Never>?
    @State private var isAnalyzing = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if isCompact {
                    ScrollView {
                        VStack(spacing: 12) {
                            imageArea
                                .frame(height: 300)
                            presetStrip
                            controls
                        }
                        .padding(16)
                    }
                } else {
                    HStack(spacing: 0) {
                        VStack(spacing: 12) {
                            imageArea
                            presetStrip
                        }
                        .padding(16)
                        Divider()
                        ScrollView { controls.padding(16) }
                            .frame(width: 340)
                    }
                }
            }
            .navigationTitle(photo.fileName)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("تم") { dismiss() }
                }
            }
            .onAppear { rerender() }
            .onChange(of: photo.edit) { rerender() }
            .onDisappear {
                renderTask?.cancel()
                autoTask?.cancel()
            }
            .alert("حدث خطأ", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("حسنًا", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }


    private var imageArea: some View {
        Group {
            if let rendered {
                Image(uiImage: rendered)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if photo.previewData == nil {
                VStack(spacing: 10) {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.system(size: 44))
                    Text(WaslaError.noPreview(name: photo.fileName).errorDescription ?? "")
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 20) {
            Button {
                runAuto()
            } label: {
                if isAnalyzing {
                    HStack {
                        ProgressView()
                        Text("جارٍ التحليل…").lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                } else {
                    Label("أوتو — إضاءة ولون وزاوية", systemImage: "sparkles")
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(isAnalyzing || photo.previewData == nil)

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
            .frame(minHeight: 44)
        }
    }

    private var presetStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(PresetLibrary.all) { preset in
                    Button {
                        photo.edit = preset.edit
                        photo.appliedPresetName = preset.name
                    } label: {
                        Text(preset.name).lineLimit(1)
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

    /// رسم معاينة: يلغي السابق، ينتظر لحظة لدمج حركات المنزلق
    /// المتتابعة، ويرسم خارج الواجهة، ويهمل نتيجة أي جيل قديم.
    private func rerender() {
        renderTask?.cancel()
        renderGeneration += 1
        let generation = renderGeneration
        guard let data = photo.previewData else {
            rendered = nil
            return
        }
        let edit = photo.edit
        let name = photo.fileName
        renderTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled, generation == renderGeneration else { return }
            let image = await Task.detached(priority: .userInitiated) {
                ImageEditor.render(data: data, edit: edit)
            }.value
            guard !Task.isCancelled, generation == renderGeneration else { return }
            if let image {
                rendered = image
            } else {
                errorMessage = WaslaError.renderFailed(name: name).errorDescription
            }
        }
    }

    private func runAuto() {
        guard let data = photo.previewData else { return }
        autoTask?.cancel()
        isAnalyzing = true
        let iso = photo.iso
        autoTask = Task { @MainActor in
            let edit = await Task.detached(priority: .userInitiated) {
                AutoEnhance.analyze(data: data, iso: iso)
            }.value
            isAnalyzing = false
            guard !Task.isCancelled else { return }
            photo.edit = edit
            photo.appliedPresetName = "أوتو"
        }
    }
}
