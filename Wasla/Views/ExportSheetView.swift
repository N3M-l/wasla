import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// ورقة «تعديل وتصدير» (المرحلة 08): قالب واحد يلخص كل
/// إعدادات التسليم، وزر واحد ينفذها دفعة واحدة. قوالب محفوظة
/// قابلة للتحرير والحذف، وكل عنصر هنا عامل فعليًا — لا أزرار
/// ميتة، ولا سحابة إطلاقًا.
struct ExportSheetView: View {
    let selectedCount: Int
    let remainingCount: Int
    /// ينفذ الدفعة ويغلق الورقة؛ التقدم يظهر في شريط المكتبة.
    let onRun: (ExportEngine.Job) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var templates: [ExportTemplate] =
        ExportTemplateStore.load()
    @State private var template: ExportTemplate =
        ExportTemplateStore.load().first ?? ExportTemplate(name: "تسليم")
    @State private var editSourceKind = "current"
    @State private var presetName = ""
    @State private var applyNoiseByISO = true
    @State private var showSaveTemplate = false
    @State private var templateName = ""
    @State private var errorMessage: String?
    @State private var logoItem: PhotosPickerItem?

    private var userPresets: [UserPreset] { PresetStore.load() }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("القالب", selection: templateBinding) {
                        ForEach(templates) { item in
                            Text(item.name).tag(item.id)
                        }
                    }
                    HStack {
                        Button("حفظ كقالب") {
                            templateName = template.name
                            showSaveTemplate = true
                        }
                        .frame(minHeight: 44)
                        Spacer()
                        Button("حذف القالب", role: .destructive) {
                            deleteTemplate()
                        }
                        .frame(minHeight: 44)
                        .disabled(templates.count <= 1)
                    }
                } header: {
                    Text("قالب التصدير")
                } footer: {
                    Text("المحدد \(selectedCount) صورة، المتبقي للتصدير \(remainingCount). التصدير محلي فقط — ألبوم أو ملفات أو مشاركة، والرفع عليك.")
                }

                Section("الوصفة") {
                    Picker("التعديل", selection: $editSourceKind) {
                        Text("تعديلاتي الحالية").tag("current")
                        Text("بريست").tag("preset")
                        Text("أوتو لكل صورة").tag("auto")
                    }
                    if editSourceKind == "preset" {
                        Picker("البريست", selection: $presetName) {
                            ForEach(PresetLibrary.all) { preset in
                                Text(preset.name).tag(preset.name)
                            }
                            ForEach(userPresets) { preset in
                                Text(preset.name).tag(preset.name)
                            }
                        }
                        .onAppear {
                            if presetName.isEmpty {
                                presetName = PresetLibrary.all.first?.name ?? ""
                            }
                        }
                    }
                    Toggle("إزالة نويز حسب ISO كل صورة",
                           isOn: $applyNoiseByISO)
                }

                Section("الإخراج") {
                    Picker("الصيغة", selection: $template.format) {
                        ForEach(ExportFormat.allCases, id: \.self) { format in
                            Text(format.rawValue).tag(format)
                        }
                    }
                    if template.format != .original
                        && !ExportEngine.systemCanEncode(template.format) {
                        Label("نظام هذا الجهاز لا يرمّز هذه الصيغة — اختر غيرها",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(WaslaTheme.warning)
                    }
                    if template.format.usesQuality {
                        sliderRow(title: "الجودة",
                                  value: $template.qualityPercent,
                                  range: 40...100, unit: "٪")
                    }
                    Picker("النسبة", selection: $template.aspect) {
                        ForEach(ExportAspect.allCases, id: \.self) { aspect in
                            Text(aspect.rawValue).tag(aspect)
                        }
                    }
                    Picker("أقصى بعد", selection: $template.maxLongEdge) {
                        Text("كامل الدقة").tag(0)
                        Text("3840").tag(3840)
                        Text("2560").tag(2560)
                        Text("2160").tag(2160)
                        Text("1920").tag(1920)
                        Text("1440").tag(1440)
                        Text("1080").tag(1080)
                    }
                    Toggle("تضمين EXIF الالتقاط (بلا GPS أبدًا)",
                           isOn: $template.includeEXIF)
                    Picker("الوجهة", selection: $template.destination) {
                        ForEach(ExportDestination.allCases, id: \.self) {
                            destination in
                            Label(destination.rawValue,
                                  systemImage: destination.icon)
                                .tag(destination)
                        }
                    }
                }

                Section("العلامة المائية / شعار النادي") {
                    Toggle("تفعيل", isOn: $template.watermark.enabled)
                    if template.watermark.enabled {
                        TextField("نص العلامة (اختياري)",
                                  text: $template.watermark.text)
                        PhotosPicker(selection: $logoItem,
                                     matching: .images) {
                            Label(template.watermark.logoData == nil
                                  ? "اختيار صورة شعار"
                                  : "تغيير الشعار",
                                  systemImage: "photo.badge.plus")
                                .frame(minHeight: 44)
                        }
                        if template.watermark.logoData != nil {
                            Button("إزالة الشعار", role: .destructive) {
                                template.watermark.logoData = nil
                                logoItem = nil
                            }
                            .frame(minHeight: 44)
                        }
                        Picker("الموضع",
                               selection: $template.watermark.position) {
                            ForEach(WatermarkPosition.allCases, id: \.self) {
                                position in
                                Text(position.rawValue).tag(position)
                            }
                        }
                        sliderRow(title: "الحجم",
                                  value: $template.watermark.sizePercent,
                                  range: 4...40, unit: "٪")
                        sliderRow(
                            title: "الشفافية",
                            value: $template.watermark.opacityPercent,
                            range: 10...100, unit: "٪")
                    }
                }

                Section {
                    TextField("نمط الاسم", text: $template.renamePattern)
                        .autocorrectionDisabled()
                } header: {
                    Text("إعادة التسمية")
                } footer: {
                    Text("الرموز: {name} الاسم الأصلي، {seq} تسلسل 001، {session} الجلسة، {date} تاريخ الالتقاط، {iso} الأيزو. الأسماء فريدة دائمًا ولا تستبدل ملفًا.")
                }
            }
            .navigationTitle("تعديل وتصدير")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إلغاء") { dismiss() }
                        .frame(minWidth: 44, minHeight: 44)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        run()
                    } label: {
                        Label("تعديل وتصدير \(selectedCount)",
                              systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.bold))
                    }
                    .frame(minHeight: 44)
                    .disabled(selectedCount == 0
                              || (template.format != .original
                                  && !ExportEngine.systemCanEncode(
                                      template.format)))
                    .accessibilityIdentifier("export-run")
                }
            }
            .onChange(of: errorMessage) { _, newValue in
                if let newValue {
                    DiagnosticLog.shared.log(
                        .export, level: .error, source: "قالب تصدير",
                        message: newValue)
                }
            }
            .alert("حفظ القالب", isPresented: $showSaveTemplate) {
                TextField("اسم القالب", text: $templateName)
                Button("حفظ") { saveTemplate() }
                Button("إلغاء", role: .cancel) {}
            } message: {
                Text("يُحفظ بإعداداته الحالية ويمكن تحريره أو حذفه لاحقًا.")
            }
            .alert("حدث خطأ", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("حسنًا", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
            .onChange(of: logoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(
                        type: Data.self) {
                        if data.count > ExportTemplateStore.maxLogoBytes {
                            // تصغير الشعار قبل الحفظ حتى لا يرفضه المخزن
                            if let image = UIImage(data: data),
                               let small = image.resizedLogoData() {
                                template.watermark.logoData = small
                            } else {
                                errorMessage = ExportTemplateStore
                                    .StoreError.logoTooLarge
                                    .errorDescription
                            }
                        } else {
                            template.watermark.logoData = data
                        }
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    private var templateBinding: Binding<UUID> {
        Binding(
            get: { template.id },
            set: { id in
                if let found = templates.first(where: { $0.id == id }) {
                    template = found
                }
            })
    }

    private func sliderRow(title: String,
                           value: Binding<Double>,
                           range: ClosedRange<Double>,
                           unit: String) -> some View {
        HStack(spacing: 10) {
            Text(title).lineLimit(1)
            Slider(value: value, in: range, step: 1)
                .frame(minHeight: 44)
            Text("\(Int(value.wrappedValue.rounded()))\(unit)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(WaslaTheme.textSecondary)
                .frame(minWidth: 44)
                .lineLimit(1)
        }
    }

    private func saveTemplate() {
        var toSave = template
        toSave.name = templateName
        do {
            templates = try ExportTemplateStore.save(toSave)
            if let saved = templates.first(where: { $0.id == toSave.id }) {
                template = saved
            }
        } catch {
            errorMessage = (error as? LocalizedError)?
                .errorDescription ?? error.localizedDescription
        }
    }

    private func deleteTemplate() {
        do {
            templates = try ExportTemplateStore.delete(id: template.id)
            if let first = templates.first { template = first }
        } catch {
            errorMessage = (error as? LocalizedError)?
                .errorDescription ?? error.localizedDescription
        }
    }

    private func run() {
        let source: ExportEditSource
        switch editSourceKind {
        case "preset":
            if let builtIn = PresetLibrary.all
                .first(where: { $0.name == presetName }) {
                source = .preset(name: builtIn.name, edit: builtIn.edit)
            } else if let mine = userPresets
                .first(where: { $0.name == presetName }) {
                source = .preset(name: mine.name, edit: mine.edit)
            } else {
                errorMessage = "اختر بريستًا أولًا."
                return
            }
        case "auto":
            source = .auto
        default:
            source = .current
        }
        onRun(ExportEngine.Job(
            template: template,
            editSource: source,
            applyNoiseByISO: applyNoiseByISO))
        dismiss()
    }
}

private extension UIImage {
    /// تصغير شعار لحد أقصى 512 بكسل وترميز PNG لحفظه في قالب.
    func resizedLogoData(maxDimension: CGFloat = 512) -> Data? {
        let longest = max(size.width, size.height)
        guard longest > 0 else { return nil }
        let scale = min(1, maxDimension / longest)
        let target = CGSize(width: size.width * scale,
                            height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: target)
        let image = renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
        return image.pngData()
    }
}

/// تصدير ملفات جاهزة إلى تطبيق الملفات بمحدد النظام الأصلي —
/// نسخ فعلي يختار المستخدم مكانه، ونجاحه عند إتمام الاختيار.
struct FilesExporter: UIViewControllerRepresentable {
    let urls: [URL]
    let onFinish: (Bool) -> Void

    func makeUIViewController(context: Context)
        -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forExporting: urls, asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(
        _ controller: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    final class Coordinator: NSObject,
                             UIDocumentPickerDelegate {
        let onFinish: (Bool) -> Void
        init(onFinish: @escaping (Bool) -> Void) {
            self.onFinish = onFinish
        }
        func documentPicker(
            _ controller: UIDocumentPickerViewController,
            didPickDocumentsAt urls: [URL]) {
            onFinish(!urls.isEmpty)
        }
        func documentPickerWasCancelled(
            _ controller: UIDocumentPickerViewController) {
            onFinish(false)
        }
    }
}
