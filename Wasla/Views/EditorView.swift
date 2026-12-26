import SwiftUI

/// محرر بأسلوب Lightroom Mobile (إعادة تصميم 2026-12-27):
/// الصورة تملأ المساحة، شريط علوي نحيف، هيستوغرام حقيقي محسوب
/// من الصورة المعروضة، شريط أدوات سفلي بأيقونات لأقسام المنزلقات
/// الموجودة فعليًا فقط (بريستات/ضوء/لون/تأثيرات/تفاصيل)، ولوحة
/// منزلقات مدمجة بقيم رقمية. الضغط المطول على الصورة يعرض الأصل
/// (قبل/بعد). لا شريط مصغرات: المحرر يستقبل صورة واحدة من شاشة
/// المباراة، ولا نغيّر تدفق الفتح الحالي.
/// الرسم في الخلفية مع إلغاء العملية القديمة عند كل تعديل جديد،
/// ونتائج الأجيال القديمة تُهمل فلا يطغى رسم متأخر على الأحدث.
struct EditorView: View {
    @Binding var photo: PhotoItem
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var isCompact: Bool { horizontalSizeClass == .compact }
    @State private var rendered: UIImage?
    @State private var original: UIImage?
    @State private var histogramBins: [Double] = []
    @State private var showOriginal = false
    @State private var tool: ToolSection = .light
    @State private var renderTask: Task<Void, Never>?
    @State private var renderGeneration = 0
    @State private var autoTask: Task<Void, Never>?
    @State private var isAnalyzing = false
    @State private var errorMessage: String?

    /// أقسام الأدوات الموجودة فعليًا فقط — لا أزرار لأدوات غير منفذة.
    private enum ToolSection: String, CaseIterable, Identifiable {
        case presets = "بريستات"
        case light = "ضوء"
        case color = "لون"
        case effects = "تأثيرات"
        case detail = "تفاصيل"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .presets: return "wand.and.stars"
            case .light: return "sun.max"
            case .color: return "paintpalette"
            case .effects: return "wand.and.rays"
            case .detail: return "magnifyingglass"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            WaslaHairline()
            if isCompact {
                imageArea
                toolPanel
                    .frame(height: 216)
            } else {
                HStack(spacing: 0) {
                    imageArea
                    Rectangle()
                        .fill(WaslaTheme.hairline)
                        .frame(width: 1)
                    toolPanel
                        .frame(width: 320)
                }
            }
            WaslaHairline()
            toolBar
        }
        .waslaScreen()
        .onAppear {
            if let data = photo.previewData {
                original = UIImage(data: data)
            }
            rerender()
        }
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

    // MARK: - الشريط العلوي

    private var topBar: some View {
        HStack(spacing: 2) {
            WaslaIconButton(icon: "xmark", label: "إغلاق المحرر") {
                dismiss()
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(photo.fileName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(photo.appliedPresetName ?? "تعديل يدوي")
                    .font(.caption2)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if isAnalyzing {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 44, height: 44)
                    .accessibilityLabel("جارٍ تحليل الأوتو")
            } else {
                WaslaIconButton(icon: "sparkles", label: "أوتو — إضاءة ولون وزاوية",
                                isDisabled: photo.previewData == nil) {
                    runAuto()
                }
            }
            Button("تم") { dismiss() }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(WaslaTheme.accent)
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .frame(minHeight: 52)
        .background(WaslaTheme.panel)
    }

    // MARK: - الصورة والهيستوغرام وقبل/بعد

    private var imageArea: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if showOriginal, let original {
                    Image(uiImage: original)
                        .resizable()
                        .scaledToFit()
                } else if let rendered {
                    Image(uiImage: rendered)
                        .resizable()
                        .scaledToFit()
                } else if photo.previewData == nil {
                    VStack(spacing: 10) {
                        Image(systemName: "photo.badge.exclamationmark")
                            .font(.system(size: 36, weight: .light))
                        Text(WaslaError.noPreview(name: photo.fileName).errorDescription ?? "")
                            .font(.caption)
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .padding(24)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(10)

            if !histogramBins.isEmpty {
                histogramView
                    .frame(width: 124, height: 46)
                    .padding(6)
                    .background(.black.opacity(0.45),
                                in: RoundedRectangle(cornerRadius: 6))
                    .padding(10)
                    .accessibilityLabel("هيستوغرام إضاءة الصورة المعروضة")
            }

            if showOriginal {
                Text("قبل")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.55), in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: .bottom)
                    .padding(.bottom, 14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WaslaTheme.background)
        .contentShape(Rectangle())
        .gesture(
            LongPressGesture(minimumDuration: 0.25)
                .onChanged { _ in showOriginal = true }
                .onEnded { _ in showOriginal = false }
        )
        .accessibilityHint("اضغط مطولًا لعرض الصورة قبل التعديل")
    }

    /// هيستوغرام إضاءة حقيقي: أعمدة من قيم محسوبة من الصورة المعروضة.
    private var histogramView: some View {
        Canvas { context, size in
            guard !histogramBins.isEmpty else { return }
            let barWidth = size.width / CGFloat(histogramBins.count)
            for (index, value) in histogramBins.enumerated() {
                let height = max(1, CGFloat(value) * size.height)
                let rect = CGRect(x: CGFloat(index) * barWidth,
                                  y: size.height - height,
                                  width: max(1, barWidth - 0.5),
                                  height: height)
                context.fill(Path(rect), with: .color(.white.opacity(0.8)))
            }
        }
    }

    /// حساب هيستوغرام الإضاءة من نسخة مصغرة 96×96 من الصورة
    /// المعروضة — كلفة صغيرة ثابتة مهما كانت دقة الأصل.
    private nonisolated static func histogram(from image: UIImage) -> [Double] {
        guard let cgImage = image.cgImage else { return [] }
        let width = 96
        let height = 96
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return [] }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        var bins = [Double](repeating: 0, count: 64)
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            let luminance = (Double(pixels[offset]) * 0.299
                             + Double(pixels[offset + 1]) * 0.587
                             + Double(pixels[offset + 2]) * 0.114) / 255
            bins[min(63, Int(luminance * 64))] += 1
        }
        let peak = max(bins.max() ?? 1, 1)
        return bins.map { $0 / peak }
    }

    // MARK: - لوحة الأدوات

    private var toolPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch tool {
                case .presets:
                    presetPanel
                case .light:
                    slider("التعريض", \.exposure, -3...3)
                    slider("التباين", \.contrast, -100...100)
                    slider("الإضاءات", \.highlights, -100...100)
                    slider("الظلال", \.shadows, -100...100)
                case .color:
                    slider("حرارة اللون", \.temperature, -2000...2000)
                    slider("الصبغة", \.tint, -100...100)
                    slider("الحيوية", \.vibrance, -100...100)
                    slider("التشبع", \.saturation, -100...100)
                case .effects:
                    slider("الوضوح", \.clarity, -100...100)
                    slider("إزالة الضباب", \.dehaze, -100...100)
                    slider("تسوية الأفق", \.straighten, -15...15)
                case .detail:
                    slider("الحدة", \.sharpness, 0...100)
                    slider("تقليل النويز", \.noiseReduction, 0...100)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(WaslaTheme.panel)
    }

    private var presetPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)],
                      spacing: 8) {
                ForEach(PresetLibrary.all) { preset in
                    let isActive = photo.appliedPresetName == preset.name
                    Button {
                        photo.edit = preset.edit
                        photo.appliedPresetName = preset.name
                    } label: {
                        Text(preset.name)
                            .font(.caption.weight(isActive ? .semibold : .regular))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(isActive ? WaslaTheme.panelElevated
                                                 : WaslaTheme.background,
                                        in: RoundedRectangle(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(isActive ? WaslaTheme.accent
                                                           : WaslaTheme.hairline,
                                                  lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(isActive ? WaslaTheme.accent
                                              : WaslaTheme.textPrimary)
                    .accessibilityAddTraits(isActive ? .isSelected : [])
                }
            }
            Button(role: .destructive) {
                photo.edit = EditSettings()
                photo.appliedPresetName = nil
            } label: {
                Label("إرجاع للأصل", systemImage: "arrow.counterclockwise")
                    .font(.subheadline)
                    .lineLimit(1)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(WaslaTheme.danger)
        }
    }

    private func slider(_ title: String,
                        _ keyPath: WritableKeyPath<EditSettings, Double>,
                        _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(String(format: "%.0f", photo.edit[keyPath: keyPath]))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(WaslaTheme.textPrimary)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                photo.edit[keyPath: keyPath] = 0
            }
            .accessibilityHint("اضغط مرتين على الاسم لإرجاع القيمة إلى صفر")
            Slider(value: Binding(
                get: { photo.edit[keyPath: keyPath] },
                set: { photo.edit[keyPath: keyPath] = $0 }
            ), in: range)
            .tint(WaslaTheme.accent)
            .frame(minHeight: 32)
        }
    }

    // MARK: - شريط الأدوات السفلي

    private var toolBar: some View {
        HStack(spacing: 0) {
            ForEach(ToolSection.allCases) { section in
                let isSelected = tool == section
                Button {
                    tool = section
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: section.icon)
                            .font(.system(size: 18, weight: .regular))
                        Text(section.rawValue)
                            .font(.caption2)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(isSelected ? WaslaTheme.accent
                                            : WaslaTheme.textSecondary)
                .accessibilityLabel(section.rawValue)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.top, 2)
        .background(WaslaTheme.panel)
    }

    // MARK: - الرسم والأوتو (كما كانا)

    /// رسم معاينة: يلغي السابق، ينتظر لحظة لدمج حركات المنزلق
    /// المتتابعة، ويرسم خارج الواجهة، ويهمل نتيجة أي جيل قديم.
    /// الهيستوغرام يُحسب من نفس الصورة المعروضة في نفس المهمة.
    private func rerender() {
        renderTask?.cancel()
        renderGeneration += 1
        let generation = renderGeneration
        guard let data = photo.previewData else {
            rendered = nil
            histogramBins = []
            return
        }
        let edit = photo.edit
        let name = photo.fileName
        renderTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled, generation == renderGeneration else { return }
            let result = await Task.detached(priority: .userInitiated) { () -> (UIImage?, [Double]) in
                let image = ImageEditor.render(data: data, edit: edit)
                return (image, image.map { Self.histogram(from: $0) } ?? [])
            }.value
            guard !Task.isCancelled, generation == renderGeneration else { return }
            if let image = result.0 {
                rendered = image
                histogramBins = result.1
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
