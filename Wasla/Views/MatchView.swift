import SwiftUI
import UniformTypeIdentifiers

/// وضع المباراة: يستقبل ← يعدّل ← يرسل.
/// كل معالجة ثقيلة خارج الواجهة، قابلة للإلغاء، ونتائج العمليات
/// القديمة تُهمل برقم جيل حتى لا تطغى على تعديل أحدث.
struct MatchView: View {
    @State private var photos: [PhotoItem] = []
    @State private var selection: Set<UUID> = []
    @State private var showImporter = false
    @State private var editingPhoto: PhotoItem?
    @State private var shareURLs: [URL] = []
    @State private var showShare = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var isBusy = false
    @State private var progressText = ""
    @State private var operationTask: Task<Void, Never>?
    @State private var operationGeneration = 0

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
            if isBusy {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(progressText).font(.callout).lineLimit(1)
                    Spacer()
                    Button("إلغاء", role: .destructive) { cancelOperation() }
                }
                .padding(10)
                .background(.thinMaterial)
            } else if let statusMessage {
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
            switch result {
            case .success(let urls):
                importFiles(urls)
            case .failure(let error):
                errorMessage = WaslaError.importFailed(reason: error.localizedDescription).errorDescription
            }
        }
        .sheet(item: $editingPhoto) { photo in
            EditorView(photo: binding(for: photo))
                .onDisappear { regenerateThumbnail(id: photo.id) }
        }
        .sheet(isPresented: $showShare) {
            ShareSheet(items: shareURLs)
        }
        .alert("حدث خطأ", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("حسنًا", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .onDisappear { operationTask?.cancel() }
    }

    // MARK: - شريط الأدوات

    private var toolbar: some View {
        HStack(spacing: 12) {
            Button { showImporter = true } label: {
                Label("استيراد RAW", systemImage: "square.and.arrow.down")
            }
            .disabled(isBusy)
            Button(selection.count == photos.count && !photos.isEmpty ? "إلغاء التحديد" : "تحديد الكل") {
                selection = selection.count == photos.count ? [] : Set(photos.map(\.id))
            }
            .disabled(photos.isEmpty || isBusy)

            Menu {
                ForEach(PresetLibrary.all) { preset in
                    Button(preset.name) { applyPresetToSelection(preset) }
                }
            } label: {
                Label("بريست على المحدد (\(selection.count))", systemImage: "wand.and.stars")
            }
            .disabled(selection.isEmpty || isBusy)

            Button {
                applyAutoToSelection()
            } label: {
                Label("أوتو", systemImage: "sparkles")
            }
            .disabled(selection.isEmpty || isBusy)

            Spacer()

            Button {
                exportSelection()
            } label: {
                Label("استخراج ومشاركة (\(selection.count))", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.borderedProminent)
            .disabled(selection.isEmpty || isBusy)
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
                .disabled(isBusy)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func cell(_ photo: PhotoItem) -> some View {
        let isSelected = selection.contains(photo.id)
        return VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                if let data = photo.thumbnailData, let ui = UIImage(data: data) {
                    Image(uiImage: ui)
                        .resizable()
                        .scaledToFill()
                        .frame(height: 170)
                        .clipped()
                } else {
                    ZStack {
                        Rectangle().fill(.quaternary).frame(height: 170)
                        VStack(spacing: 6) {
                            Image(systemName: "photo.badge.exclamationmark")
                                .font(.title2)
                            Text("لا معاينة").font(.caption)
                        }
                        .foregroundStyle(.secondary)
                    }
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
                    .disabled(photo.previewData == nil)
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

    // MARK: - إدارة العمليات: إلغاء وجيل

    private func beginOperation() -> Int {
        operationTask?.cancel()
        operationGeneration += 1
        isBusy = true
        return operationGeneration
    }

    private func finishOperation(generation: Int) {
        guard generation == operationGeneration else { return }
        isBusy = false
        progressText = ""
    }

    private func cancelOperation() {
        operationTask?.cancel()
        operationGeneration += 1
        isBusy = false
        progressText = ""
        statusMessage = "أُلغيت العملية — ما اكتمل قبل الإلغاء بقي كما هو"
    }

    private func isCurrent(_ generation: Int) -> Bool {
        generation == operationGeneration && !Task.isCancelled
    }

    // MARK: - الاستيراد

    private func importFiles(_ urls: [URL]) {
        let generation = beginOperation()
        let existingPaths = Set(photos.compactMap { $0.originalURL?.path })
        operationTask = Task { @MainActor in
            var tally = OperationTally()
            for (index, url) in urls.enumerated() {
                guard isCurrent(generation) else { return }
                progressText = "استيراد \(index + 1) من \(urls.count): \(url.lastPathComponent)"
                if existingPaths.contains(url.path) {
                    tally.recordSkipped()
                    continue
                }
                let result = await Task.detached(priority: .userInitiated) {
                    Self.loadPhoto(url: url)
                }.value
                guard isCurrent(generation) else { return }
                switch result {
                case .success(let item):
                    photos.append(item)
                    if item.previewData == nil {
                        tally.recordSkipped()
                    } else {
                        tally.recordSuccess()
                    }
                case .failure:
                    tally.recordFailure()
                }
            }
            statusMessage = tally.summary(action: "الاستيراد")
                + " (المتخطى: مكرر أو بلا معاينة)"
            if tally.failed > 0 {
                errorMessage = "تعذّرت قراءة \(tally.failed) ملف أثناء الاستيراد."
            }
            finishOperation(generation: generation)
        }
    }

    /// قراءة ملف واستخراج معاينته ومصغرته — تُنفذ خارج الواجهة.
    private nonisolated static func loadPhoto(url: URL) -> Result<PhotoItem, WaslaError> {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return .failure(.fileReadFailed(name: url.lastPathComponent))
        }
        let ext = url.pathExtension.uppercased()
        var item = PhotoItem(fileName: url.lastPathComponent,
                             format: ext,
                             fileSize: Int64(data.count),
                             originalURL: url)
        if RawFormat.isRaw(extension: ext) {
            if let preview = EmbeddedPreviewExtractor.extract(from: data) {
                item.previewData = preview.data
                item.previewSize = preview.size
            } else if let ui = UIImage(data: data) {
                item.previewData = data
                item.previewSize = ui.size
            }
        } else {
            item.previewData = data
            if let ui = UIImage(data: data) { item.previewSize = ui.size }
        }
        if let preview = item.previewData {
            item.thumbnailData = ImageEditor.thumbnailData(data: preview, edit: item.edit)
        }
        return .success(item)
    }

    // MARK: - البريست والأوتو الجماعي

    private func applyPresetToSelection(_ preset: Preset) {
        let generation = beginOperation()
        let targets = photos.filter { selection.contains($0.id) }
        operationTask = Task { @MainActor in
            var tally = OperationTally()
            for (index, target) in targets.enumerated() {
                guard isCurrent(generation) else { return }
                progressText = "بريست «\(preset.name)»: \(index + 1) من \(targets.count)"
                let outcome = await Task.detached(priority: .userInitiated) {
                    Self.process(photo: target, edit: preset.edit)
                }.value
                guard isCurrent(generation) else { return }
                guard let i = photos.firstIndex(where: { $0.id == target.id }) else {
                    tally.recordSkipped()
                    continue
                }
                photos[i].edit = preset.edit
                photos[i].appliedPresetName = preset.name
                photos[i].verification = outcome.verified ? .ok : .needsReview
                if let thumbnail = outcome.thumbnail {
                    photos[i].thumbnailData = thumbnail
                }
                if outcome.verified { tally.recordSuccess() } else { tally.recordFailure() }
            }
            statusMessage = tally.summary(action: "بريست «\(preset.name)»")
            finishOperation(generation: generation)
        }
    }

    private func applyAutoToSelection() {
        let generation = beginOperation()
        let targets = photos.filter { selection.contains($0.id) }
        operationTask = Task { @MainActor in
            var tally = OperationTally()
            for (index, target) in targets.enumerated() {
                guard isCurrent(generation) else { return }
                progressText = "أوتو: \(index + 1) من \(targets.count)"
                guard let data = target.previewData else {
                    tally.recordSkipped()
                    continue
                }
                let iso = target.iso
                let outcome = await Task.detached(priority: .userInitiated) {
                    let edit = AutoEnhance.analyze(data: data, iso: iso)
                    return (edit: edit, result: Self.process(photo: target, edit: edit))
                }.value
                guard isCurrent(generation) else { return }
                guard let i = photos.firstIndex(where: { $0.id == target.id }) else {
                    tally.recordSkipped()
                    continue
                }
                photos[i].edit = outcome.edit
                photos[i].appliedPresetName = "أوتو"
                photos[i].verification = outcome.result.verified ? .ok : .needsReview
                if let thumbnail = outcome.result.thumbnail {
                    photos[i].thumbnailData = thumbnail
                }
                if outcome.result.verified { tally.recordSuccess() } else { tally.recordFailure() }
            }
            statusMessage = tally.summary(action: "الأوتو")
            finishOperation(generation: generation)
        }
    }

    /// تحقق ومصغرة في الخلفية: المعاينة موجودة، أبعادها سليمة،
    /// والمحرك يرسم التعديل فعلًا (المصغرة دليل الرسم وتعكس التعديل).
    private nonisolated static func process(photo: PhotoItem, edit: EditSettings)
        -> (verified: Bool, thumbnail: Data?) {
        guard let data = photo.previewData, photo.previewSize.width > 0 else {
            return (false, nil)
        }
        let thumbnail = ImageEditor.thumbnailData(data: data, edit: edit)
        return (thumbnail != nil, thumbnail)
    }

    // MARK: - التصدير

    private func exportSelection() {
        let generation = beginOperation()
        let targets = photos.filter { selection.contains($0.id) }
        operationTask = Task { @MainActor in
            var tally = OperationTally()
            var urls: [URL] = []
            var firstError: WaslaError?
            for (index, target) in targets.enumerated() {
                guard isCurrent(generation) else { return }
                progressText = "تصدير \(index + 1) من \(targets.count): \(target.fileName)"
                if target.previewData == nil {
                    tally.recordSkipped()
                    continue
                }
                let result = await Task.detached(priority: .userInitiated) {
                    Result { try ExportService.exportEdited(target) }
                        .mapError { ($0 as? WaslaError) ?? .exportFailed(name: target.fileName) }
                }.value
                guard isCurrent(generation) else { return }
                switch result {
                case .success(let url):
                    urls.append(url)
                    tally.recordSuccess()
                case .failure(let error):
                    tally.recordFailure()
                    if firstError == nil { firstError = error }
                }
            }
            shareURLs = urls
            statusMessage = tally.summary(action: "التصدير")
            if let firstError {
                errorMessage = firstError.errorDescription
            }
            finishOperation(generation: generation)
            if !urls.isEmpty { showShare = true }
        }
    }

    // MARK: - المصغرات

    /// إعادة توليد مصغرة صورة بعد تعديلها في المحرر، في الخلفية،
    /// ولا تُطبق النتيجة إن تغيّر التعديل أثناء التوليد.
    private func regenerateThumbnail(id: UUID) {
        guard let photo = photos.first(where: { $0.id == id }),
              let data = photo.previewData else { return }
        let edit = photo.edit
        Task { @MainActor in
            let thumbnail = await Task.detached(priority: .utility) {
                ImageEditor.thumbnailData(data: data, edit: edit)
            }.value
            guard let thumbnail,
                  let i = photos.firstIndex(where: { $0.id == id }),
                  photos[i].edit == edit else { return }
            photos[i].thumbnailData = thumbnail
        }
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
