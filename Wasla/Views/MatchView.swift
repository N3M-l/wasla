import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// وضع المباراة: يستقبل ← يعدّل ← يرسل.
/// تحديد الكل أو عدد محدد، بريست واحد على الجميع، زر أوتو لكل صورة
/// حسب إضاءتها ولونها وزاويتها، تحقق بعد التطبيق، ثم استخراج ومشاركة.
struct MatchView: View {
    @State private var photos: [PhotoItem] = []
    @State private var selection: Set<UUID> = []
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showImporter = false
    @State private var editingPhoto: PhotoItem?
    @State private var shareURLs: [URL] = []
    @State private var showShare = false
    @State private var statusMessage: String?

    private let columns = [GridItem(.adaptive(minimum: 220), spacing: 16)]

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if photos.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(photos) { photo in
                            cell(photo)
                        }
                    }
                    .padding(16)
                }
            }
            if let statusMessage {
                Text(statusMessage)
                    .font(.callout)
                    .padding(10)
                    .frame(maxWidth: .infinity)
                    .background(.thinMaterial)
            }
        }
        .navigationTitle("المباراة")
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.image, .rawImage],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { importFiles(urls) }
        }
        .sheet(item: $editingPhoto) { photo in
            EditorView(photo: binding(for: photo))
        }
        .sheet(isPresented: $showShare) {
            ShareSheet(items: shareURLs)
        }
    }

    // MARK: - شريط الأدوات: أزرار قليلة وكبيرة

    private var toolbar: some View {
        HStack(spacing: 12) {
            Button { showImporter = true } label: {
                Label("استيراد RAW", systemImage: "square.and.arrow.down")
            }
            Button(selection.count == photos.count && !photos.isEmpty ? "إلغاء التحديد" : "تحديد الكل") {
                selection = selection.count == photos.count ? [] : Set(photos.map(\.id))
            }
            .disabled(photos.isEmpty)

            Menu {
                ForEach(PresetLibrary.all) { preset in
                    Button(preset.name) { applyPresetToSelection(preset) }
                }
            } label: {
                Label("بريست على المحدد (\(selection.count))", systemImage: "wand.and.stars")
            }
            .disabled(selection.isEmpty)

            Button {
                applyAutoToSelection()
            } label: {
                Label("أوتو", systemImage: "sparkles")
            }
            .disabled(selection.isEmpty)

            Spacer()

            Button {
                exportSelection()
            } label: {
                Label("استخراج ومشاركة (\(selection.count))", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.borderedProminent)
            .disabled(selection.isEmpty)
        }
        .font(.title3)
        .controlSize(.large)
        .padding(16)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "sportscourt")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text("استورد صور المباراة أو ملفات RAW لتبدأ")
                .font(.title3)
            Button("استيراد") { showImporter = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func cell(_ photo: PhotoItem) -> some View {
        let isSelected = selection.contains(photo.id)
        return VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                if let data = photo.previewData, let ui = UIImage(data: data) {
                    Image(uiImage: ui)
                        .resizable()
                        .scaledToFill()
                        .frame(height: 170)
                        .clipped()
                } else {
                    Rectangle().fill(.quaternary).frame(height: 170)
                }
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title)
                        .foregroundStyle(.red)
                        .padding(8)
                }
            }
            Text(photo.fileName).font(.headline).lineLimit(1)
            Text("\(photo.format) · \(ByteCountFormatter.string(fromByteCount: photo.fileSize, countStyle: .file))")
                .font(.caption).foregroundStyle(.secondary)
            if let preset = photo.appliedPresetName {
                Label("\(preset) — \(photo.verification.rawValue)",
                      systemImage: photo.verification == .ok ? "checkmark.seal" : "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(photo.verification == .ok ? .green : .orange)
            }
            HStack {
                Button(isSelected ? "إلغاء" : "تحديد") {
                    if isSelected { selection.remove(photo.id) } else { selection.insert(photo.id) }
                }
                Spacer()
                Button("تعديل") { editingPhoto = photo }
            }
            .controlSize(.large)
        }
        .padding(10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .stroke(isSelected ? Color.red : .clear, lineWidth: 3))
        .onTapGesture {
            if isSelected { selection.remove(photo.id) } else { selection.insert(photo.id) }
        }
    }

    // MARK: - الإجراءات الجماعية

    /// بريست واحد على كل المحدد، ثم تحقق من كل صورة:
    /// المعاينة موجودة، التعديل مطبق فعلًا، والأبعاد لم تتغير.
    private func applyPresetToSelection(_ preset: Preset) {
        var ok = 0, review = 0
        for index in photos.indices where selection.contains(photos[index].id) {
            photos[index].edit = preset.edit
            photos[index].appliedPresetName = preset.name
            let verified = verify(photos[index], expected: preset.edit)
            photos[index].verification = verified ? .ok : .needsReview
            if verified { ok += 1 } else { review += 1 }
        }
        statusMessage = "طُبّق «\(preset.name)» على \(ok + review) صورة — تحقق ناجح: \(ok)، يحتاج مراجعة: \(review)"
    }

    /// أوتو: كل صورة تُحلَّل وحدها حسب إضاءتها ولونها وزاويتها وأيزوها.
    private func applyAutoToSelection() {
        var done = 0
        for index in photos.indices where selection.contains(photos[index].id) {
            guard let data = photos[index].previewData else { continue }
            photos[index].edit = AutoEnhance.analyze(data: data, iso: photos[index].iso)
            photos[index].appliedPresetName = "أوتو"
            photos[index].verification = verify(photos[index], expected: photos[index].edit) ? .ok : .needsReview
            done += 1
        }
        statusMessage = "الأوتو عالج \(done) صورة، كل واحدة حسب إضاءتها ولونها وزاويتها"
    }

    private func verify(_ photo: PhotoItem, expected: EditSettings) -> Bool {
        guard photo.previewData != nil, photo.previewSize.width > 0 else { return false }
        guard photo.edit == expected else { return false }
        // التأكد أن المحرك يرسم فعلًا دون فقدان الأبعاد
        guard let data = photo.previewData,
              let rendered = ImageEditor.render(data: data, edit: photo.edit) else { return false }
        return abs(rendered.size.width - photo.previewSize.width) <= 2
    }

    private func exportSelection() {
        shareURLs = photos
            .filter { selection.contains($0.id) }
            .compactMap { ExportService.exportEdited($0) }
        if !shareURLs.isEmpty { showShare = true }
        statusMessage = "استُخرجت \(shareURLs.count) صورة بكامل دقتها للمشاركة"
    }

    // MARK: - الاستيراد

    private func importFiles(_ urls: [URL]) {
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { continue }
            let ext = url.pathExtension.uppercased()
            var item = PhotoItem(fileName: url.lastPathComponent,
                                 format: ext,
                                 fileSize: Int64(data.count),
                                 originalURL: url)
            if RawFormat.isRaw(extension: ext) {
                // RAW من أي ماركة (CR2/CR3/NEF/ARW/RAF/RW2/ORF/DNG...):
                // نستخرج معاينة JPEG المدمجة إن وجدت. وجودها ودقتها
                // يختلفان باختلاف الصيغة والموديل، ويحتاجان عينات
                // حقيقية للتحقق لكل صيغة.
                if let preview = EmbeddedPreviewExtractor.extract(from: data) {
                    item.previewData = preview.data
                    item.previewSize = preview.size
                } else if let ui = UIImage(data: data) {
                    // بعض الصيغ (مثل DNG) قد يفكّها النظام مباشرة.
                    item.previewData = data
                    item.previewSize = ui.size
                }
            } else {
                item.previewData = data
                if let ui = UIImage(data: data) { item.previewSize = ui.size }
            }
            photos.append(item)
        }
        statusMessage = "استُوردت \(urls.count) صورة"
    }

    private func binding(for photo: PhotoItem) -> Binding<PhotoItem> {
        Binding(
            get: { photos.first(where: { $0.id == photo.id }) ?? photo },
            set: { newValue in
                if let i = photos.firstIndex(where: { $0.id == newValue.id }) {
                    photos[i] = newValue
                }
            }
        )
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
