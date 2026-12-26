import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// وضع المباراة بجلسات محفوظة: يستقبل ← يعدّل ← يرسل.
/// الصور والتعديلات والتقييمات في SwiftData، والأصول منسوخة على القرص
/// في تخزين التطبيق المنظم بالجلسة، والمعاينات والمصغرات كاش قرص —
/// لا تحميل لكل شيء بالذاكرة، واستعادة آخر جلسة عند فتح التطبيق.
struct MatchView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var isCompact: Bool { horizontalSizeClass == .compact }
    @Query(sort: \SessionRecord.createdAt) private var sessions: [SessionRecord]
    @Query(sort: \PhotoRecord.importedAt) private var allRecords: [PhotoRecord]
    @AppStorage("wasla.lastSessionID") private var lastSessionID = ""

    @State private var selection: Set<UUID> = []
    @State private var thumbnails: [UUID: Data] = [:]
    @State private var editingPhoto: PhotoItem?
    @State private var shareURLs: [URL] = []
    @State private var showShare = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var isBusy = false
    @State private var progressText = ""
    @State private var operationTask: Task<Void, Never>?
    @State private var operationGeneration = 0

    private enum ImportKind { case files, externalFolder, backup }
    @State private var importKind: ImportKind = .files
    @State private var showImporter = false

    @State private var showNewSession = false
    @State private var newSessionName = ""
    @State private var showRenameSession = false
    @State private var renameText = ""
    @State private var showDeleteSession = false
    @State private var showTrash = false
    @State private var showStorage = false
    @State private var pendingDuplicates: [URL] = []
    @State private var showDuplicateChoice = false
    @State private var showImportChoice = false

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: isCompact ? 150 : 220), spacing: 16)]
    }
    private nonisolated static let imageExtensions: Set<String> = [
        "CR2", "CR3", "NEF", "NRW", "ARW", "RAF", "RW2", "ORF", "DNG",
        "JPG", "JPEG", "HEIC", "HEIF", "PNG", "TIFF", "TIF",
    ]

    private var currentSession: SessionRecord? {
        sessions.first { $0.id.uuidString == lastSessionID } ?? sessions.last
    }

    private var sessionRecords: [PhotoRecord] {
        guard let session = currentSession else { return [] }
        return SessionLogic.records(allRecords, inSession: session.id) { $0.sessionID }
    }

    private var activeRecords: [PhotoRecord] {
        sessionRecords.filter { !$0.isTrashed }
    }

    private var trashedRecords: [PhotoRecord] {
        sessionRecords.filter { $0.isTrashed }
    }

    var body: some View {
        VStack(spacing: 0) {
            sessionBar
            Divider()
            toolbar
            Divider()
            if activeRecords.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(activeRecords) { record in
                            cell(record)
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
        .onAppear { ensureSession() }
        .task(id: activeRecords.map(\.id)) { await loadThumbnails() }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: importKind == .files ? [.image, .rawImage] : [.folder],
                      allowsMultipleSelection: importKind == .files) { result in
            switch result {
            case .success(let urls):
                switch importKind {
                case .files: importFiles(urls, allowDuplicates: false)
                case .externalFolder: if let url = urls.first { importExternalFolder(url) }
                case .backup: if let url = urls.first { restoreBackup(from: url) }
                }
            case .failure(let error):
                errorMessage = WaslaError.importFailed(reason: error.localizedDescription).errorDescription
            }
        }
        .sheet(item: $editingPhoto) { photo in
            EditorView(photo: Binding(
                get: { editingPhoto ?? photo },
                set: { editingPhoto = $0 }
            ))
            .onDisappear { persistEditedPhoto() }
        }
        .sheet(isPresented: $showShare) { ShareSheet(items: shareURLs) }
        .sheet(isPresented: $showTrash) {
            TrashView(records: trashedRecords,
                      onRestore: restoreFromTrash,
                      onDeletePermanently: deletePermanently)
        }
        .sheet(isPresented: $showStorage) { StorageInfoView() }
        .alert("حدث خطأ", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("حسنًا", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .alert("جلسة جديدة", isPresented: $showNewSession) {
            TextField("اسم الجلسة", text: $newSessionName)
            Button("إنشاء") { createSession(name: newSessionName) }
            Button("إلغاء", role: .cancel) {}
        }
        .alert("إعادة تسمية الجلسة", isPresented: $showRenameSession) {
            TextField("الاسم الجديد", text: $renameText)
            Button("حفظ") { renameCurrentSession() }
            Button("إلغاء", role: .cancel) {}
        }
        .confirmationDialog("حذف الجلسة الحالية وكل صورها المنسوخة داخل التطبيق؟ الأصول الخارجية لا تُمس.",
                            isPresented: $showDeleteSession, titleVisibility: .visible) {
            Button("حذف الجلسة نهائيًا", role: .destructive) { deleteCurrentSession() }
            Button("إلغاء", role: .cancel) {}
        }
        .confirmationDialog("وُجدت \(pendingDuplicates.count) صورة مكررة بالبصمة داخل هذه الجلسة. ماذا تريد؟",
                            isPresented: $showDuplicateChoice, titleVisibility: .visible) {
            Button("استيرادها رغم التكرار") {
                let urls = pendingDuplicates
                pendingDuplicates = []
                importFiles(urls, allowDuplicates: true)
            }
            Button("تخطي المكررات", role: .cancel) {
                statusMessage = "تُخطيت \(pendingDuplicates.count) صورة مكررة باختيارك"
                pendingDuplicates = []
            }
        }
        .confirmationDialog("من أين تستورد؟", isPresented: $showImportChoice,
                            titleVisibility: .visible) {
            Button("ملفات صور وRAW") { importKind = .files; showImporter = true }
            Button("مجلد خارجي (SSD / قارئ ذاكرة)") {
                importKind = .externalFolder; showImporter = true
            }
            Button("إلغاء", role: .cancel) {}
        }
        .onDisappear { operationTask?.cancel() }
    }

    // MARK: - شريط الجلسات

    private var sessionBar: some View {
        HStack(spacing: isCompact ? 8 : 12) {
            sessionMenu
            if !isCompact {
                Text("\(activeRecords.count) صورة")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if currentSession?.externalFolderName != nil {
                Button { rescanExternalFolder() } label: {
                    if isCompact {
                        Image(systemName: "externaldrive")
                    } else {
                        Label("إعادة فحص «\(currentSession?.externalFolderName ?? "")»",
                              systemImage: "externaldrive")
                            .lineLimit(1)
                    }
                }
                .frame(minWidth: 44, minHeight: 44)
                .disabled(isBusy)
                .accessibilityLabel("إعادة فحص المجلد الخارجي")
            }
            Button { showTrash = true } label: {
                if isCompact {
                    Label("\(trashedRecords.count)", systemImage: "trash")
                } else {
                    Label("السلة (\(trashedRecords.count))", systemImage: "trash")
                }
            }
            .lineLimit(1)
            .frame(minHeight: 44)
            .accessibilityLabel("سلة المحذوفات")
            Button { showStorage = true } label: {
                if isCompact {
                    Image(systemName: "internaldrive")
                } else {
                    Label("التخزين", systemImage: "internaldrive")
                }
            }
            .lineLimit(1)
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel("التخزين")
            backupMenu
        }
        .controlSize(isCompact ? .regular : .large)
        .padding(.horizontal, isCompact ? 12 : 16)
        .padding(.vertical, 10)
    }

    private var sessionMenu: some View {
        Menu {
            ForEach(sessions) { session in
                Button {
                    switchSession(session)
                } label: {
                    if session.id == currentSession?.id {
                        Label(session.name, systemImage: "checkmark")
                    } else {
                        Text(session.name)
                    }
                }
            }
            Divider()
            Button { newSessionName = ""; showNewSession = true } label: {
                Label("جلسة جديدة", systemImage: "plus")
            }
            Button {
                renameText = currentSession?.name ?? ""
                showRenameSession = true
            } label: { Label("إعادة تسمية الحالية", systemImage: "pencil") }
            Button(role: .destructive) { showDeleteSession = true } label: {
                Label("حذف الجلسة الحالية", systemImage: "trash")
            }
        } label: {
            Label(currentSession?.name ?? "لا جلسة", systemImage: "folder")
                .font(isCompact ? .headline : .title3.bold())
                .lineLimit(1)
                .frame(minWidth: 120, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("match-session-menu")
    }

    private var backupMenu: some View {
        Menu {
            Button { exportBackup() } label: {
                Label("تصدير نسخة احتياطية للجلسة", systemImage: "square.and.arrow.up.on.square")
            }
            .disabled(activeRecords.isEmpty && trashedRecords.isEmpty)
            Button { importKind = .backup; showImporter = true } label: {
                Label("استعادة نسخة احتياطية", systemImage: "square.and.arrow.down.on.square")
            }
        } label: {
            if isCompact {
                Image(systemName: "archivebox")
            } else {
                Label("النسخ الاحتياطي", systemImage: "archivebox")
            }
        }
        .lineLimit(1)
        .frame(minWidth: 44, minHeight: 44)
        .disabled(isBusy)
        .accessibilityLabel("النسخ الاحتياطي")
    }

    private var toolbar: some View {
        Group {
            if isCompact {
                compactToolbar
            } else {
                regularToolbar
            }
        }
        .padding(.horizontal, isCompact ? 12 : 16)
        .padding(.vertical, isCompact ? 8 : 16)
    }

    /// شريط آيفون: أفعال أساسية قصيرة + قائمة فيض للثانوية،
    /// بلا أي التفاف عمودي للنصوص وأهداف لمس لا تقل عن 44.
    private var compactToolbar: some View {
        HStack(spacing: 8) {
            importMenu(short: true)
            Button(selection.count == activeRecords.count && !activeRecords.isEmpty ? "إلغاء" : "الكل") {
                selection = selection.count == activeRecords.count ? [] : Set(activeRecords.map(\.id))
            }
            .lineLimit(1)
            .frame(minHeight: 44)
            .disabled(activeRecords.isEmpty || isBusy)
            .accessibilityIdentifier("match-select-all")
            Menu {
                Menu {
                    ForEach(PresetLibrary.all) { preset in
                        Button(preset.name) { applyPresetToSelection(preset) }
                    }
                } label: {
                    Label("بريست على المحدد (\(selection.count))", systemImage: "wand.and.stars")
                }
                Button { applyAutoToSelection() } label: {
                    Label("أوتو على المحدد", systemImage: "sparkles")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
            }
            .frame(minWidth: 44, minHeight: 44)
            .disabled(selection.isEmpty || isBusy)
            .accessibilityIdentifier("match-overflow")
            .accessibilityLabel("أفعال إضافية: بريست وأوتو")
            Spacer(minLength: 4)
            Button { exportSelection() } label: {
                Label("مشاركة (\(selection.count))", systemImage: "square.and.arrow.up")
                    .lineLimit(1)
            }
            .buttonStyle(.borderedProminent)
            .frame(minHeight: 44)
            .disabled(selection.isEmpty || isBusy)
            .accessibilityIdentifier("match-export")
        }
        .font(.body)
    }

    private var regularToolbar: some View {
        HStack(spacing: 12) {
            importMenu(short: false)
            Button(selection.count == activeRecords.count && !activeRecords.isEmpty ? "إلغاء التحديد" : "تحديد الكل") {
                selection = selection.count == activeRecords.count ? [] : Set(activeRecords.map(\.id))
            }
            .lineLimit(1)
            .disabled(activeRecords.isEmpty || isBusy)
            .accessibilityIdentifier("match-select-all")
            Menu {
                ForEach(PresetLibrary.all) { preset in
                    Button(preset.name) { applyPresetToSelection(preset) }
                }
            } label: {
                Label("بريست على المحدد (\(selection.count))", systemImage: "wand.and.stars")
                    .lineLimit(1)
            }
            .disabled(selection.isEmpty || isBusy)
            Button { applyAutoToSelection() } label: {
                Label("أوتو", systemImage: "sparkles")
                    .lineLimit(1)
            }
            .disabled(selection.isEmpty || isBusy)
            Spacer()
            Button { exportSelection() } label: {
                Label("استخراج ومشاركة (\(selection.count))", systemImage: "square.and.arrow.up")
                    .lineLimit(1)
            }
            .buttonStyle(.borderedProminent)
            .disabled(selection.isEmpty || isBusy)
            .accessibilityIdentifier("match-export")
        }
        .font(.title3)
        .controlSize(.large)
    }

    private func importMenu(short: Bool) -> some View {
        Button { showImportChoice = true } label: {
            Label("استيراد", systemImage: "square.and.arrow.down")
                .lineLimit(1)
                .frame(minHeight: 44)
        }
        .disabled(isBusy || currentSession == nil)
        .accessibilityIdentifier("match-import")
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "sportscourt")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text("استورد صور المباراة أو ملفات RAW إلى هذه الجلسة")
                .font(.title3)
            Text("تُنسخ الصور إلى تخزين التطبيق وتبقى أصولك الخارجية دون أي تعديل أو حذف، وتُستعاد الجلسة كما هي عند فتح التطبيق.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 480)
            Button("استيراد") { importKind = .files; showImporter = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isBusy)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func cell(_ record: PhotoRecord) -> some View {
        let isSelected = selection.contains(record.id)
        return VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                if let data = thumbnails[record.id], let ui = UIImage(data: data) {
                    Image(uiImage: ui)
                        .resizable()
                        .scaledToFill()
                        .frame(height: 170)
                        .clipped()
                } else {
                    ZStack {
                        Rectangle().fill(.quaternary).frame(height: 170)
                        VStack(spacing: 6) {
                            Image(systemName: record.hasPreview ? "photo" : "photo.badge.exclamationmark")
                                .font(.title2)
                            Text(record.hasPreview ? "جارٍ تجهيز المصغرة" : "لا معاينة").font(.caption)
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
            Text(record.fileName).font(.headline).lineLimit(1)
            Text("\(record.format) · \(ByteCountFormatter.string(fromByteCount: record.fileSize, countStyle: .file))")
                .font(.caption).foregroundStyle(.secondary)
            if let preset = record.appliedPresetName {
                Label("\(preset) — \(record.verificationRaw)",
                      systemImage: record.verificationRaw == PhotoItem.Verification.ok.rawValue
                        ? "checkmark.seal" : "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(record.verificationRaw == PhotoItem.Verification.ok.rawValue ? .green : .orange)
            }
            HStack(spacing: isCompact ? 4 : 8) {
                Button(isSelected ? "إلغاء" : "تحديد") {
                    if isSelected { selection.remove(record.id) } else { selection.insert(record.id) }
                }
                .lineLimit(1)
                Button { openEditor(record) } label: { Text("تعديل").lineLimit(1) }
                    .disabled(!record.hasPreview || isBusy)
                Spacer()
                Button {
                    record.isStarred.toggle()
                    saveContext()
                } label: {
                    Image(systemName: record.isStarred ? "star.fill" : "star")
                        .foregroundStyle(record.isStarred ? .yellow : .secondary)
                }
                .accessibilityLabel("نجمة")
                Button {
                    record.isRejected.toggle()
                    saveContext()
                } label: {
                    Image(systemName: record.isRejected ? "xmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(record.isRejected ? .red : .secondary)
                }
                .accessibilityLabel("رفض")
                Menu {
                    ForEach(0...5, id: \.self) { value in
                        Button(value == 0 ? "بدون تقييم" : "تقييم \(value)") {
                            record.rating = SessionLogic.clampedRating(value)
                            saveContext()
                        }
                    }
                } label: {
                    Text(record.rating > 0 ? "★\(record.rating)" : "قيّم")
                        .font(.callout)
                }
                Button(role: .destructive) { moveToTrash(record) } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("نقل إلى السلة")
            }
            .controlSize(.large)
        }
        .padding(10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .stroke(isSelected ? Color.red : .clear, lineWidth: 3))
        .onTapGesture {
            if isSelected { selection.remove(record.id) } else { selection.insert(record.id) }
        }
    }

    // MARK: - الجلسات

    private func ensureSession() {
        if sessions.isEmpty {
            let session = SessionRecord(name: SessionLogic.uniqueSessionName(base: "جلسة", existing: []))
            modelContext.insert(session)
            if saveContext() {
                lastSessionID = session.id.uuidString
            }
        } else if currentSession != nil, lastSessionID != currentSession?.id.uuidString {
            lastSessionID = currentSession?.id.uuidString ?? ""
        }
    }

    private func switchSession(_ session: SessionRecord) {
        lastSessionID = session.id.uuidString
        selection = []
        statusMessage = "الجلسة الحالية: «\(session.name)»"
    }

    private func createSession(name: String) {
        let unique = SessionLogic.uniqueSessionName(base: name, existing: sessions.map(\.name))
        let session = SessionRecord(name: unique)
        modelContext.insert(session)
        if saveContext() {
            switchSession(session)
        }
    }

    private func renameCurrentSession() {
        guard let session = currentSession else { return }
        let clean = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            errorMessage = "اسم الجلسة لا يمكن أن يكون فارغًا."
            return
        }
        session.name = SessionLogic.uniqueSessionName(
            base: clean, existing: sessions.filter { $0.id != session.id }.map(\.name))
        session.updatedAt = Date()
        if saveContext() {
            statusMessage = "صار اسم الجلسة «\(session.name)»"
        }
    }

    private func deleteCurrentSession() {
        guard let session = currentSession else { return }
        let records = sessionRecords
        let sessionID = session.id
        for record in records {
            thumbnails[record.id] = nil
            modelContext.delete(record)
        }
        modelContext.delete(session)
        guard saveContext() else { return }
        selection = []
        lastSessionID = sessions.first { $0.id != sessionID }?.id.uuidString ?? ""
        Task.detached(priority: .utility) {
            // حذف النسخ داخل التطبيق فقط؛ الأصول الخارجية لا تُمس
            let dir = StorageLayout.sessionOriginals(sessionID: sessionID)
                .deletingLastPathComponent()
            try? FileManager.default.removeItem(at: dir)
            for record in records {
                try? FileManager.default.removeItem(at: StorageLayout.previewCacheURL(photoID: record.id))
                try? FileManager.default.removeItem(at: StorageLayout.thumbnailCacheURL(photoID: record.id))
            }
        }
        statusMessage = "حُذفت الجلسة ونسخها داخل التطبيق — أصولك الخارجية كما هي"
        ensureSession()
    }

    @discardableResult
    private func saveContext() -> Bool {
        do {
            try modelContext.save()
            return true
        } catch {
            errorMessage = "تعذّر حفظ البيانات: \(error.localizedDescription). لم يُعرض نجاح وهمي — حاول مجددًا."
            return false
        }
    }

    // MARK: - إدارة العمليات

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
        statusMessage = "أُلغيت العملية — ما اكتمل وحُفظ قبل الإلغاء بقي كما هو"
    }

    private func isCurrent(_ generation: Int) -> Bool {
        generation == operationGeneration && !Task.isCancelled
    }

    // MARK: - الاستيراد إلى القرص

    private struct ImportedFile: Sendable {
        var id: UUID
        var fileName: String
        var format: String
        var fileSize: Int64
        var fingerprint: String
        var relativePath: String
        var previewWidth: Double
        var previewHeight: Double
        var hasPreview: Bool
        var thumbnail: Data?
    }

    private enum ImportOutcome: Sendable {
        case imported(ImportedFile)
        case duplicate(URL)
        case failed
    }

    private func importFiles(_ urls: [URL], allowDuplicates: Bool) {
        guard let session = currentSession else { return }
        let generation = beginOperation()
        let sessionID = session.id
        let existing = Set(sessionRecords.map(\.fingerprint))
        operationTask = Task { @MainActor in
            var tally = OperationTally()
            var duplicates: [URL] = []
            for (index, url) in urls.enumerated() {
                guard isCurrent(generation) else { return }
                progressText = "استيراد \(index + 1) من \(urls.count): \(url.lastPathComponent)"
                let outcome = await Task.detached(priority: .userInitiated) {
                    Self.importOne(url: url, sessionID: sessionID,
                                   existing: existing, allowDuplicates: allowDuplicates)
                }.value
                guard isCurrent(generation) else { return }
                switch outcome {
                case .imported(let file):
                    let record = PhotoRecord(
                        id: file.id, sessionID: sessionID, fileName: file.fileName,
                        format: file.format, fileSize: file.fileSize,
                        fingerprint: file.fingerprint, relativePath: file.relativePath,
                        previewWidth: file.previewWidth, previewHeight: file.previewHeight,
                        hasPreview: file.hasPreview,
                        editJSON: (try? JSONEncoder().encode(EditSettings())) ?? Data())
                    modelContext.insert(record)
                    if saveContext() {
                        if let thumb = file.thumbnail { thumbnails[file.id] = thumb }
                        if file.hasPreview { tally.recordSuccess() } else { tally.recordSkipped() }
                    } else {
                        modelContext.delete(record)
                        tally.recordFailure()
                    }
                case .duplicate(let url):
                    duplicates.append(url)
                case .failed:
                    tally.recordFailure()
                }
            }
            session.updatedAt = Date()
            _ = saveContext()
            statusMessage = tally.summary(action: "الاستيراد")
                + " (المتخطى: بلا معاينة قابلة للعرض)"
            if tally.failed > 0 {
                errorMessage = "تعذّر استيراد \(tally.failed) ملف. تأكد من بقاء المصدر متاحًا ومن المساحة."
            }
            finishOperation(generation: generation)
            if !duplicates.isEmpty {
                pendingDuplicates = duplicates
                showDuplicateChoice = true
            }
            Task.detached(priority: .background) {
                DiskCache.prune(directory: StorageLayout.previewCache(), capBytes: DiskCache.previewCapBytes)
                DiskCache.prune(directory: StorageLayout.thumbnailCache(), capBytes: DiskCache.thumbnailCapBytes)
            }
        }
    }

    /// نسخ ملف واحد إلى تخزين الجلسة وحساب بصمته واستخراج معاينته.
    /// الأصل الخارجي يُقرأ فقط ولا يُعدَّل ولا يُحذف.
    private nonisolated static func importOne(url: URL, sessionID: UUID,
                                              existing: Set<String>,
                                              allowDuplicates: Bool) -> ImportOutcome {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let fingerprint: String
        do {
            fingerprint = try FileFingerprint.fingerprint(ofFileAt: url)
        } catch {
            return .failed
        }
        if !allowDuplicates, existing.contains(fingerprint) {
            return .duplicate(url)
        }
        let photoID = UUID()
        let storedName = "\(photoID.uuidString)-\(BackupService.sanitizedFileName(url.lastPathComponent))"
        do {
            let dir = try StorageLayout.ensureDirectory(
                StorageLayout.sessionOriginals(sessionID: sessionID))
            let destination = dir.appendingPathComponent(storedName)
            try FileManager.default.copyItem(at: url, to: destination)
            StorageLayout.applyFileProtection(destination)
            // المعاينة من النسخة المنسوخة بذاكرة مماباة لا تحميل كامل
            let data = try Data(contentsOf: destination, options: [.mappedIfSafe])
            let ext = url.pathExtension.uppercased()
            var preview: Data?
            var previewSize = CGSize.zero
            if RawFormat.isRaw(extension: ext) {
                if let extracted = EmbeddedPreviewExtractor.extract(from: data) {
                    preview = extracted.data
                    previewSize = extracted.size
                } else if let ui = UIImage(data: data) {
                    preview = data
                    previewSize = ui.size
                }
            } else if let ui = UIImage(data: data) {
                preview = data
                previewSize = ui.size
            }
            var thumbnail: Data?
            if let preview {
                try StorageLayout.ensureDirectory(StorageLayout.previewCache())
                try preview.write(to: StorageLayout.previewCacheURL(photoID: photoID),
                                  options: [.atomic])
                thumbnail = ImageEditor.thumbnailData(data: preview, edit: EditSettings())
                if let thumbnail {
                    try StorageLayout.ensureDirectory(StorageLayout.thumbnailCache())
                    try thumbnail.write(to: StorageLayout.thumbnailCacheURL(photoID: photoID),
                                        options: [.atomic])
                }
            }
            let size = Int64(fingerprint.split(separator: ":").first.flatMap { Int64($0) } ?? 0)
            return .imported(ImportedFile(
                id: photoID, fileName: url.lastPathComponent, format: ext,
                fileSize: size, fingerprint: fingerprint,
                relativePath: StorageLayout.relativePath(sessionID: sessionID, storedFileName: storedName),
                previewWidth: Double(previewSize.width), previewHeight: Double(previewSize.height),
                hasPreview: preview != nil, thumbnail: thumbnail))
        } catch {
            return .failed
        }
    }

    // MARK: - مجلد خارجي (SSD / قارئ ذاكرة)

    private func importExternalFolder(_ folder: URL) {
        guard let session = currentSession else { return }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        do {
            session.externalFolderBookmark = try folder.bookmarkData(
                options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            session.externalFolderName = folder.lastPathComponent
            _ = saveContext()
        } catch {
            statusMessage = "استُورد المجلد، لكن تعذّر حفظ مرجع الوصول الدائم إليه: \(error.localizedDescription)"
        }
        let urls = Self.enumerateImages(in: folder)
        if urls.isEmpty {
            errorMessage = "لا صور مدعومة في المجلد المختار أو مجلداته الفرعية."
            return
        }
        importFiles(urls, allowDuplicates: false)
    }

    private func rescanExternalFolder() {
        guard let session = currentSession, let bookmark = session.externalFolderBookmark else { return }
        var stale = false
        do {
            let folder = try URL(resolvingBookmarkData: bookmark, options: [],
                                 relativeTo: nil, bookmarkDataIsStale: &stale)
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            if stale {
                session.externalFolderBookmark = try? folder.bookmarkData(
                    options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
                _ = saveContext()
            }
            let urls = Self.enumerateImages(in: folder)
            if urls.isEmpty {
                errorMessage = "لا صور مدعومة في المجلد الخارجي الآن. تأكد أن القرص أو القارئ موصّل."
                return
            }
            importFiles(urls, allowDuplicates: false)
        } catch {
            errorMessage = "تعذّر الوصول إلى المجلد الخارجي المحفوظ. وصّل القرص أو القارئ ثم حاول، أو اختر المجلد من جديد."
        }
    }

    private nonisolated static func enumerateImages(in folder: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]) else { return [] }
        var urls: [URL] = []
        for case let file as URL in enumerator {
            if imageExtensions.contains(file.pathExtension.uppercased()) {
                urls.append(file)
            }
        }
        return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    // MARK: - المصغرات والمعاينة عند الطلب

    private func loadThumbnails() async {
        let missing = activeRecords.filter { thumbnails[$0.id] == nil && $0.hasPreview }
        guard !missing.isEmpty else { return }
        let ids = missing.map(\.id)
        let loaded = await Task.detached(priority: .utility) { () -> [UUID: Data] in
            var result: [UUID: Data] = [:]
            for id in ids {
                if let data = try? Data(contentsOf: StorageLayout.thumbnailCacheURL(photoID: id)) {
                    result[id] = data
                }
            }
            return result
        }.value
        for (id, data) in loaded { thumbnails[id] = data }
    }

    /// تحميل معاينة صورة من كاش القرص، أو إعادة استخراجها من الأصل المنسوخ.
    private nonisolated static func loadPreview(recordID: UUID, relativePath: String,
                                                format: String) -> Data? {
        if let cached = try? Data(contentsOf: StorageLayout.previewCacheURL(photoID: recordID)) {
            return cached
        }
        let original = StorageLayout.absoluteURL(relativePath: relativePath)
        guard let data = try? Data(contentsOf: original, options: [.mappedIfSafe]) else { return nil }
        let preview: Data?
        if RawFormat.isRaw(extension: format) {
            preview = EmbeddedPreviewExtractor.extract(from: data)?.data
                ?? (UIImage(data: data) != nil ? data : nil)
        } else {
            preview = UIImage(data: data) != nil ? data : nil
        }
        if let preview {
            _ = try? StorageLayout.ensureDirectory(StorageLayout.previewCache())
            try? preview.write(to: StorageLayout.previewCacheURL(photoID: recordID), options: [.atomic])
        }
        return preview
    }

    private func photoItem(for record: PhotoRecord, preview: Data?) -> PhotoItem {
        var item = PhotoItem(fileName: record.fileName, format: record.format,
                             fileSize: record.fileSize, iso: record.iso,
                             originalURL: StorageLayout.absoluteURL(relativePath: record.relativePath))
        item.id = record.id
        item.previewData = preview
        item.previewSize = CGSize(width: record.previewWidth, height: record.previewHeight)
        item.thumbnailData = thumbnails[record.id]
        item.isStarred = record.isStarred
        item.isRejected = record.isRejected
        item.rating = record.rating
        item.fingerprint = record.fingerprint
        item.relativePath = record.relativePath
        item.hasPreview = record.hasPreview
        item.edit = record.edit
        item.appliedPresetName = record.appliedPresetName
        item.verification = PhotoItem.Verification(rawValue: record.verificationRaw) ?? .pending
        return item
    }

    private func openEditor(_ record: PhotoRecord) {
        let id = record.id
        let path = record.relativePath
        let format = record.format
        Task { @MainActor in
            let preview = await Task.detached(priority: .userInitiated) {
                Self.loadPreview(recordID: id, relativePath: path, format: format)
            }.value
            guard let preview else {
                errorMessage = WaslaError.noPreview(name: record.fileName).errorDescription
                return
            }
            editingPhoto = photoItem(for: record, preview: preview)
        }
    }

    private func persistEditedPhoto() {
        guard let edited = editingPhoto,
              let record = allRecords.first(where: { $0.id == edited.id }) else { return }
        record.edit = edited.edit
        record.appliedPresetName = edited.appliedPresetName
        record.isStarred = edited.isStarred
        record.isRejected = edited.isRejected
        record.rating = SessionLogic.clampedRating(edited.rating)
        currentSession?.updatedAt = Date()
        guard saveContext() else { return }
        regenerateThumbnail(record: record, preview: edited.previewData, edit: edited.edit)
    }

    private func regenerateThumbnail(record: PhotoRecord, preview: Data?, edit: EditSettings) {
        guard let preview else { return }
        let id = record.id
        Task { @MainActor in
            let thumbnail = await Task.detached(priority: .utility) {
                ImageEditor.thumbnailData(data: preview, edit: edit)
            }.value
            guard let thumbnail else { return }
            thumbnails[id] = thumbnail
            Task.detached(priority: .background) {
                _ = try? StorageLayout.ensureDirectory(StorageLayout.thumbnailCache())
                try? thumbnail.write(to: StorageLayout.thumbnailCacheURL(photoID: id), options: [.atomic])
            }
        }
    }

    // MARK: - البريست والأوتو والتصدير

    private func selectedRecords() -> [PhotoRecord] {
        activeRecords.filter { selection.contains($0.id) }
    }

    private func applyPresetToSelection(_ preset: Preset) {
        let generation = beginOperation()
        let targets = selectedRecords()
        operationTask = Task { @MainActor in
            var tally = OperationTally()
            for (index, record) in targets.enumerated() {
                guard isCurrent(generation) else { return }
                progressText = "بريست «\(preset.name)»: \(index + 1) من \(targets.count)"
                let id = record.id, path = record.relativePath, format = record.format
                let thumbnail = await Task.detached(priority: .userInitiated) { () -> Data? in
                    guard let preview = Self.loadPreview(recordID: id, relativePath: path, format: format)
                    else { return nil }
                    return ImageEditor.thumbnailData(data: preview, edit: preset.edit)
                }.value
                guard isCurrent(generation) else { return }
                record.edit = preset.edit
                record.appliedPresetName = preset.name
                record.verificationRaw = (thumbnail != nil
                    ? PhotoItem.Verification.ok : .needsReview).rawValue
                if let thumbnail {
                    thumbnails[record.id] = thumbnail
                    writeThumbnailCache(id: record.id, data: thumbnail)
                }
                if thumbnail != nil { tally.recordSuccess() } else { tally.recordFailure() }
                _ = saveContext()
            }
            statusMessage = tally.summary(action: "بريست «\(preset.name)»")
            finishOperation(generation: generation)
        }
    }

    private func applyAutoToSelection() {
        let generation = beginOperation()
        let targets = selectedRecords()
        operationTask = Task { @MainActor in
            var tally = OperationTally()
            for (index, record) in targets.enumerated() {
                guard isCurrent(generation) else { return }
                progressText = "أوتو: \(index + 1) من \(targets.count)"
                let id = record.id, path = record.relativePath
                let format = record.format, iso = record.iso
                let outcome = await Task.detached(priority: .userInitiated) { () -> (EditSettings, Data?)? in
                    guard let preview = Self.loadPreview(recordID: id, relativePath: path, format: format)
                    else { return nil }
                    let edit = AutoEnhance.analyze(data: preview, iso: iso)
                    return (edit, ImageEditor.thumbnailData(data: preview, edit: edit))
                }.value
                guard isCurrent(generation) else { return }
                guard let outcome else {
                    tally.recordSkipped()
                    continue
                }
                record.edit = outcome.0
                record.appliedPresetName = "أوتو"
                record.verificationRaw = (outcome.1 != nil
                    ? PhotoItem.Verification.ok : .needsReview).rawValue
                if let thumbnail = outcome.1 {
                    thumbnails[record.id] = thumbnail
                    writeThumbnailCache(id: record.id, data: thumbnail)
                    tally.recordSuccess()
                } else {
                    tally.recordFailure()
                }
                _ = saveContext()
            }
            statusMessage = tally.summary(action: "الأوتو")
            finishOperation(generation: generation)
        }
    }

    private func writeThumbnailCache(id: UUID, data: Data) {
        Task.detached(priority: .background) {
            _ = try? StorageLayout.ensureDirectory(StorageLayout.thumbnailCache())
            try? data.write(to: StorageLayout.thumbnailCacheURL(photoID: id), options: [.atomic])
        }
    }

    private func exportSelection() {
        let generation = beginOperation()
        let targets = selectedRecords()
        operationTask = Task { @MainActor in
            var tally = OperationTally()
            var urls: [URL] = []
            var firstError: WaslaError?
            for (index, record) in targets.enumerated() {
                guard isCurrent(generation) else { return }
                progressText = "تصدير \(index + 1) من \(targets.count): \(record.fileName)"
                let id = record.id, path = record.relativePath, format = record.format
                let item = photoItem(for: record, preview: nil)
                let result = await Task.detached(priority: .userInitiated) { () -> Result<URL, WaslaError> in
                    var photo = item
                    photo.previewData = Self.loadPreview(recordID: id, relativePath: path, format: format)
                    return Result { try ExportService.exportEdited(photo) }
                        .mapError { ($0 as? WaslaError) ?? .exportFailed(name: photo.fileName) }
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
            if let firstError { errorMessage = firstError.errorDescription }
            finishOperation(generation: generation)
            if !urls.isEmpty { showShare = true }
        }
    }

    // MARK: - السلة

    private func moveToTrash(_ record: PhotoRecord) {
        record.trashedAt = Date()
        selection.remove(record.id)
        if saveContext() {
            statusMessage = "نُقلت «\(record.fileName)» إلى السلة — يمكن استعادتها"
        }
    }

    private func restoreFromTrash(_ record: PhotoRecord) {
        record.trashedAt = nil
        if saveContext() {
            statusMessage = "استُعيدت «\(record.fileName)» من السلة"
        }
    }

    private func deletePermanently(_ record: PhotoRecord) {
        let id = record.id
        let relativePath = record.relativePath
        modelContext.delete(record)
        guard saveContext() else { return }
        thumbnails[id] = nil
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: StorageLayout.absoluteURL(relativePath: relativePath))
            try? FileManager.default.removeItem(at: StorageLayout.previewCacheURL(photoID: id))
            try? FileManager.default.removeItem(at: StorageLayout.thumbnailCacheURL(photoID: id))
        }
        statusMessage = "حُذفت النسخة داخل التطبيق نهائيًا — الأصل الخارجي لم يُمس"
    }

    // MARK: - النسخ الاحتياطي والاستعادة

    private func exportBackup() {
        guard let session = currentSession else { return }
        let generation = beginOperation()
        progressText = "تجهيز النسخة الاحتياطية…"
        let photos = sessionRecords.map { record in
            BackupService.ManifestPhoto(
                id: record.id, fileName: record.fileName, format: record.format,
                fileSize: record.fileSize, iso: record.iso,
                fingerprint: record.fingerprint,
                storedName: "\(record.id.uuidString)-\(record.fileName)",
                previewWidth: record.previewWidth, previewHeight: record.previewHeight,
                hasPreview: record.hasPreview, edit: record.edit,
                appliedPresetName: record.appliedPresetName,
                verificationRaw: record.verificationRaw,
                isStarred: record.isStarred, isRejected: record.isRejected,
                rating: record.rating, trashed: record.isTrashed)
        }
        let manifest = BackupService.Manifest(
            version: BackupService.currentVersion, sessionName: session.name,
            createdAt: Date(), photos: photos)
        let paths = Dictionary(uniqueKeysWithValues: sessionRecords.map { ($0.id, $0.relativePath) })
        let folderName = "Wasla-Backup-\(session.name)"
        operationTask = Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<URL, WaslaError> in
                let destination = FileManager.default.temporaryDirectory
                    .appendingPathComponent(folderName, isDirectory: true)
                try? FileManager.default.removeItem(at: destination)
                do {
                    let url = try BackupService.writeArchive(
                        manifest: manifest, destination: destination) { photo in
                        paths[photo.id].map { StorageLayout.absoluteURL(relativePath: $0) }
                    }
                    return .success(url)
                } catch let error as WaslaError {
                    return .failure(error)
                } catch {
                    return .failure(.fileWriteFailed(name: folderName))
                }
            }.value
            guard isCurrent(generation) else { return }
            finishOperation(generation: generation)
            switch result {
            case .success(let url):
                shareURLs = [url]
                showShare = true
                statusMessage = "جهزت النسخة الاحتياطية وتحققت من بصمات ملفاتها — اختر مكان حفظها"
            case .failure(let error):
                errorMessage = error.errorDescription
            }
        }
    }

    private func restoreBackup(from folder: URL) {
        let generation = beginOperation()
        progressText = "التحقق من النسخة الاحتياطية…"
        operationTask = Task { @MainActor in
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            let verified = await Task.detached(priority: .userInitiated) { () -> Result<BackupService.Manifest, WaslaError> in
                let inner = folder.startAccessingSecurityScopedResource()
                defer { if inner { folder.stopAccessingSecurityScopedResource() } }
                do {
                    return .success(try BackupService.readAndVerifyArchive(at: folder))
                } catch let error as WaslaError {
                    return .failure(error)
                } catch {
                    return .failure(.importFailed(reason: error.localizedDescription))
                }
            }.value
            guard isCurrent(generation) else { return }
            switch verified {
            case .failure(let error):
                finishOperation(generation: generation)
                errorMessage = error.errorDescription
            case .success(let manifest):
                progressText = "استعادة الجلسة كجلسة جديدة…"
                let name = SessionLogic.uniqueSessionName(
                    base: "\(manifest.sessionName) (مستعادة)", existing: sessions.map(\.name))
                let session = SessionRecord(name: name)
                modelContext.insert(session)
                var inserted: [PhotoRecord] = []
                var failed = false
                for photo in manifest.photos {
                    guard isCurrent(generation) else { return }
                    let newID = UUID()
                    let storedName = "\(newID.uuidString)-\(BackupService.sanitizedFileName(photo.fileName))"
                    let source = folder.appendingPathComponent(BackupService.filesFolder)
                        .appendingPathComponent(photo.storedName)
                    let sessionID = session.id
                    let copied = await Task.detached(priority: .userInitiated) { () -> Bool in
                        let inner = folder.startAccessingSecurityScopedResource()
                        defer { if inner { folder.stopAccessingSecurityScopedResource() } }
                        do {
                            let dir = try StorageLayout.ensureDirectory(
                                StorageLayout.sessionOriginals(sessionID: sessionID))
                            try FileManager.default.copyItem(
                                at: source, to: dir.appendingPathComponent(storedName))
                            return true
                        } catch {
                            return false
                        }
                    }.value
                    guard copied else { failed = true; break }
                    let record = PhotoRecord(
                        id: newID, sessionID: session.id, fileName: photo.fileName,
                        format: photo.format, fileSize: photo.fileSize, iso: photo.iso,
                        fingerprint: photo.fingerprint,
                        relativePath: StorageLayout.relativePath(
                            sessionID: session.id, storedFileName: storedName),
                        previewWidth: photo.previewWidth, previewHeight: photo.previewHeight,
                        hasPreview: photo.hasPreview,
                        editJSON: (try? JSONEncoder().encode(photo.edit)) ?? Data(),
                        appliedPresetName: photo.appliedPresetName,
                        verificationRaw: photo.verificationRaw,
                        isStarred: photo.isStarred, isRejected: photo.isRejected,
                        rating: SessionLogic.clampedRating(photo.rating),
                        trashedAt: photo.trashed ? Date() : nil)
                    modelContext.insert(record)
                    inserted.append(record)
                }
                if failed || !saveContext() {
                    // تراجع كامل: لا جلسة نصف مستعادة
                    for record in inserted { modelContext.delete(record) }
                    modelContext.delete(session)
                    _ = saveContext()
                    let sessionID = session.id
                    Task.detached(priority: .utility) {
                        let dir = StorageLayout.sessionOriginals(sessionID: sessionID)
                            .deletingLastPathComponent()
                        try? FileManager.default.removeItem(at: dir)
                    }
                    finishOperation(generation: generation)
                    errorMessage = "فشلت الاستعادة أثناء النسخ، ولم تُنشأ جلسة ناقصة. جلساتك الحالية كما هي."
                    return
                }
                finishOperation(generation: generation)
                switchSession(session)
                statusMessage = "استُعيدت «\(manifest.sessionName)» كجلسة جديدة بعد التحقق من بصمات \(manifest.photos.count) ملف"
            }
        }
    }
}

/// سلة المحذوفات: استعادة أو حذف نهائي صريح من هنا فقط.
struct TrashView: View {
    let records: [PhotoRecord]
    let onRestore: (PhotoRecord) -> Void
    let onDeletePermanently: (PhotoRecord) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDelete: PhotoRecord?

    var body: some View {
        NavigationStack {
            Group {
                if records.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "trash").font(.system(size: 44))
                        Text("السلة فارغة").font(.title3)
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(records) { record in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(record.fileName).font(.headline).lineLimit(1)
                                Text("\(record.format) · \(ByteCountFormatter.string(fromByteCount: record.fileSize, countStyle: .file))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("استعادة") { onRestore(record) }
                            Button("حذف نهائي", role: .destructive) { pendingDelete = record }
                        }
                        .controlSize(.large)
                    }
                }
            }
            .navigationTitle("سلة المحذوفات")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("تم") { dismiss() }
                }
            }
            .confirmationDialog("حذف نسخة «\(pendingDelete?.fileName ?? "")» داخل التطبيق نهائيًا؟ الأصل الخارجي لا يُمس.",
                                isPresented: Binding(
                                    get: { pendingDelete != nil },
                                    set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible) {
                Button("حذف نهائي", role: .destructive) {
                    if let record = pendingDelete { onDeletePermanently(record) }
                    pendingDelete = nil
                }
                Button("إلغاء", role: .cancel) { pendingDelete = nil }
            }
        }
    }
}

/// عرض مساحة تخزين التطبيق والجهاز بأرقام حقيقية من القرص.
struct StorageInfoView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var appBytes: Int64?
    @State private var cacheBytes: Int64?
    @State private var freeBytes: Int64?

    var body: some View {
        NavigationStack {
            List {
                row("تخزين وَصلة كاملًا", appBytes)
                row("كاش المعاينات والمصغرات", cacheBytes)
                row("المساحة المتاحة على الجهاز", freeBytes)
                Text("الكاش قابل لإعادة التوليد ويُنظَّف تلقائيًا عند تجاوز حده. أصولك المنسوخة داخل الجلسات لا تُحذف إلا بحذفك الصورة نهائيًا من السلة أو حذف الجلسة.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("التخزين")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("تم") { dismiss() }
                }
            }
            .task {
                let sizes = await Task.detached(priority: .utility) { () -> (Int64, Int64, Int64?) in
                    let app = StorageLayout.directorySize(StorageLayout.root)
                    let cache = StorageLayout.directorySize(StorageLayout.previewCache())
                        + StorageLayout.directorySize(StorageLayout.thumbnailCache())
                    return (app, cache, StorageLayout.deviceFreeBytes())
                }.value
                appBytes = sizes.0
                cacheBytes = sizes.1
                freeBytes = sizes.2
            }
        }
    }

    private func row(_ title: String, _ bytes: Int64?) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let bytes {
                Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } else {
                ProgressView()
            }
        }
        .font(.title3)
        .frame(minHeight: 44)
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
