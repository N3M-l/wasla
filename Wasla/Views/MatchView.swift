import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import Photos
import PhotosUI
import CoreTransferable

/// وضع المباراة بجلسات محفوظة: يستقبل ← يعدّل ← يرسل.
/// الصور والتعديلات والتقييمات في SwiftData، والأصول منسوخة على القرص
/// في تخزين التطبيق المنظم بالجلسة، والمعاينات والمصغرات كاش قرص —
/// لا تحميل لكل شيء بالذاكرة، واستعادة آخر جلسة عند فتح التطبيق.
///
/// الواجهة بمرجع المحرر البصري (2026-12-27): أسود وأحمر مرجاني،
/// شبكة مصغرات مربعة كثيفة حافة لحافة، شريط علوي نحيف (جلسة وعدد
/// وأيقونات)، وشريط أفعال سفلي عند التحديد. ضغط الصورة يفتح المحرر،
/// وفي وضع التحديد يبدّل تحديدها، والضغط المطول لخيارات الصورة
/// (تعديل/تحديد/نجمة/رفض/تقييم/سلة). كل الوظائف السابقة محفوظة.
struct MatchView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var isCompact: Bool { horizontalSizeClass == .compact }
    @Query(sort: \SessionRecord.createdAt) private var sessions: [SessionRecord]
    @Query(sort: \PhotoRecord.importedAt) private var allRecords: [PhotoRecord]
    @AppStorage("wasla.lastSessionID") private var lastSessionID = ""

    @Environment(\.locale) private var displayLocale
    private var englishUI: Bool { displayLocale.language.languageCode?.identifier == "en" }
    private struct AutoUndoItem {
        let before: Data
        let name: String?
        let verification: String
        let after: Data
        let appliedName: String
    }
    @State private var autoUndo: [UUID: AutoUndoItem] = [:]
    @State private var undoSession = ""
    @State private var selection: Set<UUID> = []
    @State private var isSelecting = false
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
    @State private var showGalleryPicker = false
    @State private var gallerySelection: [PhotosPickerItem] = []
    @StateObject private var receiveCoordinator = ReceiveCoordinator()
    @State private var showReceive = false
    @State private var showMatchInfo = false
    @State private var showPasteGroups = false
    @State private var showSmartSort = false
    @State private var showExportSheet = false
    @State private var showFilesExporter = false
    /// دفعة تصدير توقفت بالإلغاء: المتبقي قابل للاستئناف بنفس الإعدادات.
    @State private var pendingExport: (job: ExportEngine.Job,
                                      ids: [UUID])?

    /// شبكة كثيفة حافة لحافة: مصغرات مربعة بفواصل 2pt.
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: isCompact ? 112 : 160), spacing: 2)]
    }
    private nonisolated static let imageExtensions: Set<String> = [
        "CR2", "CR3", "NEF", "NRW", "ARW", "RAF", "RW2", "ORF", "PEF", "DNG",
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
        ReceiveLogic.sortedByCaptureOrder(
            sessionRecords.filter { !$0.isTrashed },
            captureDate: { $0.captureDate },
            receivedAt: { $0.importedAt },
            fileName: { $0.fileName })
    }

    private var trashedRecords: [PhotoRecord] {
        sessionRecords.filter { $0.isTrashed }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            WaslaHairline()
            if receiveCoordinator.isRunning || receiveCoordinator.pendingCount > 0 {
                receiveStrip
                WaslaHairline()
            }
            if activeRecords.isEmpty {
                emptyState
            } else {
                GeometryReader { geo in
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 2) {
                            ForEach(activeRecords) { record in
                                cell(record)
                            }
                        }
                    }
                    // إيماءة التحديد بالسحب في وضع التحديد فقط:
                    // وجودها دائمًا ينافس تمرير الشبكة فيقطّعه.
                    .modifier(DragSelectionModifier(
                        isSelecting: isSelecting,
                        gesture: dragSelectionGesture(width: geo.size.width)))
                }
            }
        }
        // شريط التحديد في منطقة آمنة سفلية: داخل VStack كانت
        // الشبكة تأخذ كامل الارتفاع على الآيفون فيُدفع الشريط
        // أسفل الشاشة ولا يظهر رغم تفعيل وضع التحديد.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if isBusy {
                    busyBar
                } else if let statusMessage {
                    statusBar(statusMessage)
                }
                if !isBusy && !autoUndo.isEmpty && undoSession == lastSessionID {
                    Button { undoAutomaticBatch() } label: {
                        Label((englishUI ? "Undo last Auto batch" : "تراجع عن آخر دفعة أوتو") + " (\(autoUndo.count))",
                              systemImage: "arrow.uturn.backward")
                            .font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .foregroundStyle(WaslaTheme.accent)
                    .background(WaslaTheme.panel)
                    .accessibilityIdentifier("match-undo-auto")
                }
                if isSelecting || !selection.isEmpty {
                    selectionBar
                }
            }
        }
        .waslaScreen()
        .onChange(of: errorMessage) { _, newValue in
            if let newValue {
                let isExport = newValue.contains("تصدير")
                    || newValue.contains("ألبوم")
                DiagnosticLog.shared.log(
                    isExport ? .export : .session, level: .error,
                    source: isExport ? "تصدير" : "مباراة",
                    message: newValue)
            }
        }
        .onAppear {
            ensureSession()
            configureReceive()
        }
        .onChange(of: lastSessionID) { _, _ in configureReceive() }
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
        .photosPicker(isPresented: $showGalleryPicker,
                      selection: $gallerySelection,
                      maxSelectionCount: nil,
                      matching: .images)
        .onChange(of: gallerySelection) { _, items in
            guard !items.isEmpty else { return }
            gallerySelection = []
            importFromGallery(items)
        }
        // ورقة بعنصر لا بربط isPresented يدوي: المحرر يملك حالة
        // صورته داخليًا ويحفظ عند اختفائه، فلا تُكتب حالة هذه
        // الشاشة مع كل تعديل ولا يُعاد بناء محتوى الورقة أثناء
        // العرض — كان الربط السابق (isPresented مخصص + if let +
        // Binding يكتب حالتين) يعيد تقييم جسم الشاشة والورقة مع
        // كل كتابة من المحرر.
        // آيباد: محرر كامل الشاشة بلوحته الجانبية (BRIEF-UI)،
        // لا ورقة صغيرة وسط المكتبة. آيفون: ورقة كبيرة كما هي.
        .modifier(EditorPresentation(item: $editingPhoto) { photo in
            EditorView(
                photo: photo,
                filmstrip: activeRecords.map { record in
                    EditorFilmstripItem(id: record.id,
                                        fileName: record.fileName,
                                        thumbnailData: thumbnails[record.id])
                },
                loadPhoto: { id in await loadEditorPhoto(id: id) },
                persistPhoto: { item in persist(item) }
            )
        })
        .sheet(isPresented: $showShare) { ShareSheet(items: shareURLs) }
        .sheet(isPresented: $showExportSheet) {
            ExportSheetView(
                selectedCount: selection.count,
                remainingCount: remainingExportCount,
                onRun: { job in runExport(job: job) })
        }
        .sheet(isPresented: $showFilesExporter) {
            FilesExporter(urls: shareURLs) { saved in
                statusMessage = saved
                    ? "حُفظت الملفات في المكان الذي اخترته"
                    : "أُلغي الحفظ في الملفات — الملفات المجهزة لم تُحفظ"
            }
        }
        .sheet(isPresented: $showPasteGroups) {
            CopyGroupsSheet(targetCount: selectedRecords().count) { groups in
                applyClipboardToSelection(groups: groups)
            }
        }
        .sheet(isPresented: $showSmartSort) {
            SmartSortView(
                items: activeRecords.map { record in
                    SmartSortItem(id: record.id,
                                  fileName: record.fileName,
                                  iso: record.iso,
                                  captureDate: record.captureDate,
                                  thumbnailData: thumbnails[record.id],
                                  savedAnalysis: record.smartAnalysis)
                },
                loadPreview: { [paths = Dictionary(
                    uniqueKeysWithValues: activeRecords.map {
                        ($0.id, ($0.relativePath, $0.format))
                    })] id in
                    guard let entry = paths[id] else { return nil }
                    return await Task.detached(priority: .userInitiated) {
                        Self.loadPreview(recordID: id,
                                         relativePath: entry.0,
                                         format: entry.1)
                    }.value
                },
                onSaveAnalysis: { id, analysis in
                    if let record = allRecords
                        .first(where: { $0.id == id }) {
                        record.smartAnalysis = analysis
                        _ = saveContext()
                    }
                },
                onApplyAuto: { chosen in
                    applyReviewedAuto(chosen)
                },
                onSelectBest: { ids in
                    selection = Set(ids)
                    isSelecting = true
                    showSmartSort = false
                    statusMessage = "حُددت \(ids.count) لقطة مرشحة — راجعها قبل أي إجراء"
                })
            .presentationDetents([.large])
            .presentationDragIndicator(.hidden)
        }
        .sheet(isPresented: $showTrash) {
            TrashView(records: trashedRecords,
                      onRestore: restoreFromTrash,
                      onDeletePermanently: deletePermanently)
        }
        .sheet(isPresented: $showStorage) { StorageInfoView() }
        .sheet(isPresented: $showReceive) {
            ReceiveView(coordinator: receiveCoordinator,
                        sessionName: currentSession?.name ?? "جلسة")
        }
        .sheet(isPresented: $showMatchInfo) {
            if let session = currentSession {
                MatchInfoView(session: session, onSave: { saveContext() })
            }
        }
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
            Button("المعرض") { presentAfterDialog { showGalleryPicker = true } }
            Button("الملفات (صور وRAW)") {
                importKind = .files
                presentAfterDialog { showImporter = true }
            }
            Button("مجلد خارجي (SSD / قارئ ذاكرة)") {
                importKind = .externalFolder
                presentAfterDialog { showImporter = true }
            }
            Button("إلغاء", role: .cancel) {}
        }
        .onDisappear { operationTask?.cancel() }
    }

    // MARK: - الشريط العلوي النحيف

    private var topBar: some View {
        HStack(spacing: 2) {
            sessionMenu
            Spacer(minLength: 4)
            WaslaIconButton(icon: "antenna.radiowaves.left.and.right",
                            label: "الاستقبال الفوري",
                            isSelected: receiveCoordinator.isRunning) {
                configureReceive()
                showReceive = true
            }
            .accessibilityIdentifier("match-receive")
            WaslaIconButton(icon: "square.and.arrow.down", label: "استيراد",
                            isDisabled: isBusy || currentSession == nil) {
                showImportChoice = true
            }
            .accessibilityIdentifier("match-import")
            WaslaIconButton(icon: isSelecting ? "xmark.circle" : "checkmark.circle",
                            label: isSelecting ? "إنهاء التحديد" : "تحديد",
                            isSelected: isSelecting,
                            isDisabled: activeRecords.isEmpty) {
                toggleSelecting()
            }
            .accessibilityIdentifier("match-select")
            // على الآيفون يفيض الشريط بستة أزرار 44 مع قائمة الجلسة
            // فيُقصّ طرفاه. الفرز الذكي يبقى ظاهرًا (فعل ميداني
            // أساسي)، والمشاركة تنتقل لقائمة الفيض هناك لأنها
            // مكررة أصلًا في شريط التحديد السفلي.
            if !isCompact {
                WaslaIconButton(icon: "square.and.arrow.up",
                                label: "مشاركة المحدد",
                                isDisabled: selection.isEmpty || isBusy) {
                    exportSelection()
                }
                .accessibilityIdentifier("match-export")
            }
            WaslaIconButton(icon: "sparkles", label: "فرز ذكي",
                            isDisabled: activeRecords.isEmpty || isBusy) {
                showSmartSort = true
            }
            .accessibilityIdentifier("match-smart-sort")
            overflowMenu
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 52)
        .background(WaslaTheme.panel)
    }

    private func configureReceive() {
        receiveCoordinator.configure(
            session: currentSession, modelContext: modelContext,
            knownFingerprints: Set(sessionRecords.map(\.fingerprint)))
    }

    private var receiveStrip: some View {
        Button {
            configureReceive()
            showReceive = true
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(receiveCoordinator.isRunning ? Color.green
                                                       : WaslaTheme.warning)
                    .frame(width: 8, height: 8)
                Text(receiveCoordinator.isRunning
                     ? "الاستقبال يعمل — الصور تصل إلى هذه الجلسة"
                     : "في الطابور صور لم تكتمل")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if receiveCoordinator.pendingCount > 0 {
                    Text("متبقٍ \(receiveCoordinator.pendingCount)")
                        .font(.caption.monospacedDigit())
                        .lineLimit(1)
                }
                if !receiveCoordinator.speedText.isEmpty {
                    Text(receiveCoordinator.speedText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(WaslaTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(WaslaTheme.textPrimary)
        .background(WaslaTheme.panel)
        .accessibilityIdentifier("match-receive-strip")
    }

    /// تحديد بالسحب فوق الشبكة في وضع التحديد: يحدد كل خلية
    /// يمر عليها الإصبع. خارج وضع التحديد لا يتدخل في التمرير.
    /// لقطة معرفات عند بدء سحب التحديد: لا فرز ولا بحث في
    /// كل حدث حركة، ولا كتابة حالة إن الصورة محددة أصلًا —
    /// كان كل حدث يعيد فرز السجلات ويكتب مجموعة التحديد
    /// فيعيد تقييم الشبكة كلها أثناء التمرير.
    @State private var dragSelectionIDs: [UUID] = []

    private func dragSelectionGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                guard isSelecting, width > 0 else { return }
                if dragSelectionIDs.isEmpty {
                    dragSelectionIDs = activeRecords.map(\.id)
                }
                let ids = dragSelectionIDs
                guard !ids.isEmpty else { return }
                let minCell: CGFloat = isCompact ? 112 : 160
                let columnCount = max(1, Int((width + 2) / (minCell + 2)))
                let cellSize = (width - CGFloat(columnCount - 1) * 2)
                    / CGFloat(columnCount)
                guard cellSize > 0 else { return }
                let column = min(columnCount - 1,
                                 max(0, Int(value.location.x / (cellSize + 2))))
                let row = max(0, Int(value.location.y / (cellSize + 2)))
                let index = row * columnCount + column
                guard ids.indices.contains(index) else { return }
                if !selection.contains(ids[index]) {
                    selection.insert(ids[index])
                }
            }
            .onEnded { _ in dragSelectionIDs = [] }
    }

    private func toggleSelecting() {
        if isSelecting {
            isSelecting = false
            selection = []
        } else {
            isSelecting = true
        }
    }

    /// قائمة الجلسة: الاسم وعدد الصور، وتبديل/إنشاء/تسمية/حذف.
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
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(currentSession?.name ?? "لا جلسة")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(isCompact
                         ? "\(activeRecords.count) صورة · متبقٍ \(activeRecords.filter { $0.exportedAt == nil }.count)"
                         : "\(activeRecords.count) صورة — متبقٍ للتصدير \(activeRecords.filter { $0.exportedAt == nil }.count)")
                        .font(.caption2)
                        .foregroundStyle(WaslaTheme.textSecondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(WaslaTheme.textSecondary)
            }
            .frame(maxWidth: isCompact ? 118 : 240, minHeight: 44,
                   alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(WaslaTheme.textPrimary)
        .accessibilityIdentifier("match-session-menu")
        .accessibilityLabel("الجلسة الحالية: \(currentSession?.name ?? "لا جلسة")")
    }

    /// أفعال ثانوية في قائمة مدمجة: مجلد خارجي، سلة، تخزين، نسخ احتياطي.
    private var overflowMenu: some View {
        Menu {
            if isCompact {
                Button { exportSelection() } label: {
                    Label("مشاركة المحدد", systemImage: "square.and.arrow.up")
                }
                .disabled(selection.isEmpty || isBusy)
                .accessibilityIdentifier("match-export")
            }
            if currentSession?.externalFolderName != nil {
                Button { rescanExternalFolder() } label: {
                    Label("إعادة فحص «\(currentSession?.externalFolderName ?? "")»",
                          systemImage: "externaldrive")
                }
                .disabled(isBusy)
            }
            Button { showMatchInfo = true } label: {
                Label("بيانات المباراة", systemImage: "sportscourt")
            }
            Button { showTrash = true } label: {
                Label("سلة المحذوفات (\(trashedRecords.count))", systemImage: "trash")
            }
            Button { showStorage = true } label: {
                Label("التخزين", systemImage: "internaldrive")
            }
            Divider()
            Button { exportBackup() } label: {
                Label("تصدير نسخة احتياطية للجلسة",
                      systemImage: "square.and.arrow.up.on.square")
            }
            .disabled((activeRecords.isEmpty && trashedRecords.isEmpty) || isBusy)
            Button { importKind = .backup; presentAfterDialog { showImporter = true } } label: {
                Label("استعادة نسخة احتياطية",
                      systemImage: "square.and.arrow.down.on.square")
            }
            .disabled(isBusy)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 18))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(WaslaTheme.textPrimary)
        .accessibilityIdentifier("match-overflow")
        .accessibilityLabel("أفعال إضافية: سلة وتخزين ونسخ احتياطي")
    }

    // MARK: - شريط أفعال التحديد السفلي

    private var selectionBar: some View {
        VStack(spacing: 0) {
            WaslaHairline()
            HStack(spacing: 6) {
                Button(selection.count == activeRecords.count && !activeRecords.isEmpty
                       ? "إلغاء الكل" : "الكل") {
                    selection = selection.count == activeRecords.count
                        ? [] : Set(activeRecords.map(\.id))
                }
                .font(.subheadline)
                .lineLimit(1)
                .frame(minWidth: 44, minHeight: 44)
                .disabled(activeRecords.isEmpty || isBusy)
                .accessibilityIdentifier("match-select-all")
                Text("\(selection.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(1)
                    .accessibilityLabel("\(selection.count) صورة محددة")
                Spacer(minLength: 4)
                Menu {
                    Section(englishUI ? "Adaptive lighting" : "إضاءة حسب كل صورة") {
                        ForEach(LightingLook.allCases) { look in
                            Button { applyAutoToSelection(look: look) } label: {
                                Label(englishUI ? look.labels.1 : look.labels.0, systemImage: look.labels.2)
                            }
                        }
                    }
                    ForEach(PresetLibrary.all) { preset in
                        Button(preset.name) { applyPresetToSelection(preset) }
                    }
                    let mine = PresetStore.load()
                    if !mine.isEmpty {
                        Divider()
                        ForEach(mine) { preset in
                            Button(preset.name) {
                                applyPresetToSelection(
                                    Preset(name: preset.name,
                                           edit: preset.edit))
                            }
                        }
                    }
                } label: {
                    selectionLabel("بريست", icon: "wand.and.stars")
                        .font(.subheadline)
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(selection.isEmpty || isBusy)
                .accessibilityLabel("تطبيق بريست على المحدد")
                Menu {
                    Button("نويز تقليدي تلقائي") {
                        applyNoiseToSelection()
                    }
                    Button("نويز AI محلي (ثوانٍ للصورة)") {
                        applyNoiseToSelection(ai: true)
                    }
                    .disabled(!AIDenoiseEngine.isAvailable)
                } label: {
                    selectionLabel("نويز", icon: "waveform.path.ecg")
                        .font(.subheadline)
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(selection.isEmpty || isBusy)
                .accessibilityIdentifier("match-noise-iso")
                .accessibilityLabel("نويز جماعي: تقليدي تلقائي أو AI محلي، كل صورة حسب ISO أو تحليلها")
                Button { applyAutoToSelection() } label: {
                    selectionLabel(englishUI ? "Auto selection" : "أوتو للكل",
                                   icon: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(WaslaTheme.accent)
                .disabled(selection.isEmpty || isBusy)
                .accessibilityIdentifier("match-auto-all")
                .accessibilityLabel(englishUI ? "Auto for each selected photo" : "أوتو لكل صورة محددة مع تسوية الأفق")
                Button { showPasteGroups = true } label: {
                    selectionLabel("لصق", icon: "doc.on.clipboard")
                        .font(.subheadline)
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(selection.isEmpty || isBusy
                          || EditClipboard.load() == nil)
                .accessibilityIdentifier("match-paste-edits")
                .accessibilityLabel("لصق إعدادات منسوخة مختارة على المحدد")
                Button { showExportSheet = true } label: {
                    selectionLabel(isCompact ? "تصدير" : "تعديل وتصدير",
                                   icon: "square.and.arrow.up")
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(WaslaTheme.accent)
                .disabled(selection.isEmpty || isBusy)
                .accessibilityIdentifier("match-edit-export")
                .accessibilityLabel("تعديل وتصدير المحدد دفعة واحدة")
            }
            .buttonStyle(.plain)
            .foregroundStyle(WaslaTheme.textPrimary)
            .padding(.horizontal, 12)
            .frame(minHeight: 52)
            .background(WaslaTheme.panel)
        }
    }

    /// عنوان فعل التحديد: أيقونة وعنوان على الآيباد، عنوان فقط
    /// على الآيفون حتى لا ينكسر الشريط مع أربعة أفعال.
    @ViewBuilder
    private func selectionLabel(_ title: String, icon: String) -> some View {
        if isCompact {
            Label(title, systemImage: icon).labelStyle(.titleOnly)
        } else {
            Label(title, systemImage: icon).labelStyle(.titleAndIcon)
        }
    }

    // MARK: - تقدم وحالة

    private var busyBar: some View {
        VStack(spacing: 0) {
            WaslaHairline()
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text(progressText)
                    .font(.caption)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("إلغاء", role: .destructive) { cancelOperation() }
                    .font(.subheadline)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(WaslaTheme.panel)
        }
    }

    private func statusBar(_ message: String) -> some View {
        VStack(spacing: 0) {
            WaslaHairline()
            HStack(spacing: 8) {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(2)
                Spacer(minLength: 4)
                if let pending = pendingExport {
                    Button("استئناف") {
                        runExport(job: pending.job,
                                  resumeIDs: pending.ids)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WaslaTheme.accent)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("match-export-resume")
                }
                WaslaIconButton(icon: "xmark", label: "إخفاء الحالة") {
                    statusMessage = nil
                    pendingExport = nil
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 4)
            .frame(minHeight: 48)
            .background(WaslaTheme.panel)
        }
    }

    // MARK: - الحالة الفارغة المدمجة

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(WaslaTheme.textSecondary)
            Text("لا صور في هذه الجلسة بعد")
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
            Text("استورد صور المباراة أو ملفات RAW إلى هذه الجلسة. تُنسخ الصور إلى تخزين التطبيق وتبقى أصولك الخارجية دون أي تعديل أو حذف، وتُستعاد الجلسة كما هي عند فتح التطبيق.")
                .font(.caption)
                .foregroundStyle(WaslaTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            WaslaPrimaryButton(title: "استيراد الصور",
                               icon: "square.and.arrow.down",
                               isDisabled: isBusy || currentSession == nil) {
                showImportChoice = true
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - خلية الشبكة

    private func cell(_ record: PhotoRecord) -> some View {
        let isSelected = selection.contains(record.id)
        return cellBody(record, isSelected: isSelected)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("match-photo-\(record.fileName)")
            .accessibilityLabel(cellAccessibilityLabel(record, isSelected: isSelected))
            .accessibilityHint(isSelecting
                               ? "اضغط للتحديد أو إلغاء التحديد"
                               : "اضغط للتعديل، واضغط مطولًا لخيارات الصورة")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "تعديل") { openEditor(record) }
            .accessibilityAction(named: isSelected ? "إلغاء التحديد" : "تحديد") {
                toggleSelection(record, isSelected: isSelected)
            }
            .accessibilityAction(named: record.isStarred ? "إزالة النجمة" : "نجمة") {
                record.isStarred.toggle()
                saveContext()
            }
            .accessibilityAction(named: record.isRejected ? "إلغاء الرفض" : "رفض") {
                record.isRejected.toggle()
                saveContext()
            }
            .accessibilityAction(named: "نقل إلى السلة") { moveToTrash(record) }
            .accessibilityAdjustableAction { direction in
                if direction == .increment {
                    record.rating = SessionLogic.clampedRating(record.rating + 1)
                    saveContext()
                } else if direction == .decrement {
                    record.rating = SessionLogic.clampedRating(record.rating - 1)
                    saveContext()
                }
            }
    }

    private func cellBody(_ record: PhotoRecord,
                          isSelected: Bool) -> some View {
        Rectangle()
            .fill(WaslaTheme.panelElevated)
            .aspectRatio(1, contentMode: .fit)
            .overlay { cellThumbnail(record) }
            .overlay(alignment: .topLeading) { selectionMark(isSelected: isSelected) }
            .overlay(alignment: .bottomLeading) { cellBadges(record) }
            .overlay {
                if isSelected {
                    Rectangle().strokeBorder(WaslaTheme.accent, lineWidth: 3)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { cellTapped(record, isSelected: isSelected) }
            .contextMenu { cellContextMenu(record, isSelected: isSelected) }
    }

    private func toggleSelection(_ record: PhotoRecord, isSelected: Bool) {
        if isSelected { selection.remove(record.id) }
        else { selection.insert(record.id) }
    }

    private func cellTapped(_ record: PhotoRecord, isSelected: Bool) {
        if isSelecting {
            toggleSelection(record, isSelected: isSelected)
        } else if !isBusy {
            openEditor(record)
        }
    }

    @ViewBuilder
    private func cellThumbnail(_ record: PhotoRecord) -> some View {
        if let data = thumbnails[record.id],
           let ui = ThumbnailImageCache.image(id: record.id, data: data) {
            Image(uiImage: ui)
                .resizable()
                .scaledToFill()
        } else {
            VStack(spacing: 5) {
                Image(systemName: record.hasPreview
                      ? "photo" : "photo.badge.exclamationmark")
                    .font(.system(size: 20, weight: .light))
                Text(record.hasPreview ? "جارٍ تجهيز المصغرة" : "لا معاينة")
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(WaslaTheme.textSecondary)
            .padding(6)
        }
    }

    @ViewBuilder
    private func selectionMark(isSelected: Bool) -> some View {
        if isSelected {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(.white, WaslaTheme.accent)
                .padding(6)
        } else if isSelecting {
            Image(systemName: "circle")
                .font(.system(size: 22))
                .foregroundStyle(.white.opacity(0.85))
                .shadow(color: .black.opacity(0.5), radius: 2)
                .padding(6)
        }
    }

    @ViewBuilder
    private func cellContextMenu(_ record: PhotoRecord,
                                 isSelected: Bool) -> some View {
        Button { openEditor(record) } label: {
            Label("تعديل", systemImage: "slider.horizontal.3")
        }
        .disabled(!record.hasPreview || isBusy)
        Button {
            toggleSelection(record, isSelected: isSelected)
        } label: {
            Label(isSelected ? "إلغاء التحديد" : "تحديد",
                  systemImage: isSelected ? "xmark.circle" : "checkmark.circle")
        }
        Button {
            record.isStarred.toggle()
            saveContext()
        } label: {
            Label(record.isStarred ? "إزالة النجمة" : "نجمة",
                  systemImage: record.isStarred ? "star.slash" : "star")
        }
        Button {
            record.isRejected.toggle()
            saveContext()
        } label: {
            Label(record.isRejected ? "إلغاء الرفض" : "رفض",
                  systemImage: record.isRejected ? "xmark.circle.fill" : "xmark.circle")
        }
        Menu {
            ForEach(0...5, id: \.self) { value in
                Button(value == 0 ? "بدون تقييم" : "تقييم \(value)") {
                    record.rating = SessionLogic.clampedRating(value)
                    saveContext()
                }
            }
        } label: {
            Label(record.rating > 0 ? "التقييم \(record.rating)" : "قيّم",
                  systemImage: "star.leadinghalf.filled")
        }
        Divider()
        Button(role: .destructive) { moveToTrash(record) } label: {
            Label("نقل إلى السلة", systemImage: "trash")
        }
    }

    /// شارات صغيرة أسفل المصغرة: نجمة/تقييم/رفض/صيغة RAW/يحتاج مراجعة.
    @ViewBuilder
    private func cellBadges(_ record: PhotoRecord) -> some View {
        let showFormat = !["JPG", "JPEG", "HEIC", "HEIF", "PNG"]
            .contains(record.format.uppercased())
        let needsReview = record.appliedPresetName != nil
            && record.verificationRaw != PhotoItem.Verification.ok.rawValue
        let isPair = record.pairKey != nil && activeRecords.contains {
            $0.id != record.id && $0.pairKey == record.pairKey
        }
        let smart = record.smartAnalysis
        if record.isStarred || record.rating > 0 || record.isRejected
            || showFormat || needsReview || isPair || smart != nil
            || record.exportedAt != nil {
            HStack(spacing: 5) {
                if record.exportedAt != nil {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                if record.isStarred {
                    Image(systemName: "star.fill")
                        .foregroundStyle(.yellow)
                }
                if record.rating > 0 {
                    Text("★\(record.rating)")
                }
                if record.isRejected {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(WaslaTheme.danger)
                }
                if needsReview {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(WaslaTheme.warning)
                }
                if showFormat {
                    Text(record.format.uppercased())
                }
                if isPair {
                    Text("زوج")
                }
                if let smart {
                    if smart.isBlurry {
                        Image(systemName: "camera.metering.unknown")
                            .foregroundStyle(WaslaTheme.warning)
                    }
                    Text("\(Int(smart.qualityScore.rounded()))")
                }
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(.black.opacity(0.55), in: Capsule())
            .padding(5)
        }
    }

    private func cellAccessibilityLabel(_ record: PhotoRecord,
                                        isSelected: Bool) -> String {
        var parts = [record.fileName, record.format,
                     ByteCountFormatter.string(fromByteCount: record.fileSize,
                                               countStyle: .file)]
        if let preset = record.appliedPresetName {
            parts.append("بريست \(preset) — \(record.verificationRaw)")
        }
        if record.isStarred { parts.append("مميزة بنجمة") }
        if record.rating > 0 { parts.append("تقييم \(record.rating)") }
        if record.isRejected { parts.append("مرفوضة") }
        if isSelected { parts.append("محددة") }
        return parts.joined(separator: "، ")
    }

    // MARK: - الجلسات

    private func ensureSession() {
        #if DEBUG
        if let seeded = UITestSeed.seedIfRequested(
            modelContext: modelContext, sessions: sessions) {
            lastSessionID = seeded.uuidString
            return
        }
        #endif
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
        isSelecting = false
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


    /// فتح منتقي (معرض/ملفات) أثناء إغلاق حوار الخيارات يتعارض
    /// في SwiftUI فلا يظهر المنتقي أصلًا — سبب «إضافة الصور لا
    /// تعمل». ننتظر اكتمال إغلاق الحوار ثم نقدّم المنتقي.
    private func presentAfterDialog(_ present: @escaping () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            present()
        }
    }

    /// استيراد من معرض الصور: كل عنصر يُنسخ ملفًا أصليًا (بامتداده،
    /// RAW إن أتاحه النظام) إلى مجلد مؤقت ثم يدخل نفس مسار
    /// importFiles: نسخ للجلسة وبصمة ومكررات وترتيب، والأصل في
    /// المعرض لا يُمس.
    private func importFromGallery(_ items: [PhotosPickerItem]) {
        let generation = beginOperation()
        operationTask = Task { @MainActor in
            var urls: [URL] = []
            var failed = 0
            for (index, item) in items.enumerated() {
                guard isCurrent(generation) else { return }
                progressText = "جلب من المعرض \(index + 1) من \(items.count)"
                do {
                    if let file = try await item.loadTransferable(
                        type: GalleryImportFile.self) {
                        urls.append(file.url)
                    } else {
                        failed += 1
                    }
                } catch {
                    failed += 1
                }
            }
            guard isCurrent(generation) else { return }
            if urls.isEmpty {
                finishOperation(generation: generation)
                errorMessage = "تعذّر جلب أي صورة من المعرض. جرّب مرة أخرى أو استورد من الملفات."
                return
            }
            if failed > 0 {
                statusMessage = "تعذّر جلب \(failed) صورة من المعرض، ويُستورد الباقي"
            }
            importFiles(urls, allowDuplicates: false)
        }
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
                    SessionImporter.importOne(url: url, sessionID: sessionID,
                                   existing: existing, allowDuplicates: allowDuplicates)
                }.value
                guard isCurrent(generation) else { return }
                switch outcome {
                case .imported(let file):
                    let record = PhotoRecord(
                        id: file.id, sessionID: sessionID, fileName: file.fileName,
                        format: file.format, fileSize: file.fileSize, iso: file.iso,
                        fingerprint: file.fingerprint, relativePath: file.relativePath,
                        previewWidth: file.previewWidth, previewHeight: file.previewHeight,
                        hasPreview: file.hasPreview,
                        editJSON: (try? JSONEncoder().encode(EditSettings())) ?? Data())
                    modelContext.insert(record)
                    if saveContext() {
                        if let thumb = file.thumbnail { setThumbnail(id: file.id, data: thumb) }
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
                    // فك مصغر هنا في الخلفية حتى لا تفك الخلية
                    // شيئًا أثناء التمرير.
                    ThumbnailImageCache.store(id: id, data: data)
                }
            }
            return result
        }.value
        // إسناد واحد مدمج بدل كتابة لكل مصغرة: كل كتابة في قاموس
        // الحالة تعيد تقييم جسم الشاشة ومحتوى أي ورقة معروضة.
        if !loaded.isEmpty {
            thumbnails.merge(loaded) { _, new in new }
        }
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
            // معاينة مدمجة للعرض السريع، أو مولدة من RAW نفسه
            // مصغرة إن غابت — التصدير من الأصل كامل الدقة دائمًا.
            preview = EmbeddedPreviewExtractor.extract(from: data)?.data
                ?? RawEngine.generatedPreview(url: original)?.data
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

    /// حفظ تعديل صورة واحدة في سجلها وتجديد مصغرتها — عند إغلاق
    /// المحرر («تم») وعند تبديل الصورة من شريط مصغراته على السواء.
    private func persist(_ edited: PhotoItem) {
        guard let record = allRecords.first(where: { $0.id == edited.id })
        else { return }
        if record.edit != edited.edit { record.exportedAt = nil }
        record.edit = edited.edit
        record.appliedPresetName = edited.appliedPresetName
        record.isStarred = edited.isStarred
        record.isRejected = edited.isRejected
        record.rating = SessionLogic.clampedRating(edited.rating)
        if record.iso == nil, let iso = edited.iso {
            record.iso = iso
        }
        currentSession?.updatedAt = Date()
        guard saveContext() else { return }
        regenerateThumbnail(record: record, preview: edited.previewData,
                            edit: edited.edit)
    }

    /// تحميل صورة من جلسة المحرر الحالية بمعاينتها لشريط المصغرات.
    private func loadEditorPhoto(id: UUID) async -> PhotoItem? {
        guard let record = activeRecords.first(where: { $0.id == id })
        else { return nil }
        let path = record.relativePath
        let format = record.format
        let preview = await Task.detached(priority: .userInitiated) {
            Self.loadPreview(recordID: id, relativePath: path, format: format)
        }.value
        guard let preview else { return nil }
        return photoItem(for: record, preview: preview)
    }

    private func regenerateThumbnail(record: PhotoRecord, preview: Data?, edit: EditSettings) {
        guard let preview else { return }
        let id = record.id
        Task { @MainActor in
            let thumbnail = await Task.detached(priority: .utility) {
                ImageEditor.thumbnailData(data: preview, edit: edit)
            }.value
            guard let thumbnail else { return }
            setThumbnail(id: id, data: thumbnail)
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
                    setThumbnail(id: record.id, data: thumbnail)
                    writeThumbnailCache(id: record.id, data: thumbnail)
                }
                if thumbnail != nil { tally.recordSuccess() } else { tally.recordFailure() }
                _ = saveContext()
            }
            statusMessage = tally.summary(action: "بريست «\(preset.name)»")
            finishOperation(generation: generation)
        }
    }

    private func applyAutoToSelection(look: LightingLook? = nil) {
        let targets = selectedRecords()
        guard !targets.isEmpty, !isBusy else { return }
        let generation = beginOperation()
        let session = lastSessionID
        let title = look?.labels.0 ?? "أوتو"
        operationTask = Task { @MainActor in
            defer { finishOperation(generation: generation) }
            var tally = OperationTally()
            var started = false
            for (index, record) in targets.enumerated() {
                guard isCurrent(generation), lastSessionID == session else { return }
                progressText = "\(title) · \(index + 1) / \(targets.count)"
                let id = record.id, path = record.relativePath
                let format = record.format, iso = record.iso
                let before = record.editJSON
                let oldName = record.appliedPresetName, oldVerification = record.verificationRaw
                guard let current = try? JSONDecoder().decode(EditSettings.self, from: before) else {
                    tally.recordSkipped()
                    continue
                }
                let result = await Task.detached(priority: .userInitiated) { () -> (Data, Data)? in
                    autoreleasepool {
                        guard let data = Self.loadPreview(recordID: id, relativePath: path, format: format),
                              let edit = AutoEnhance.recipe(data: data, iso: iso, current: current, look: look),
                              let encoded = try? JSONEncoder().encode(edit),
                              let thumbnail = ImageEditor.thumbnailData(data: data, edit: edit) else { return nil }
                        return (encoded, thumbnail)
                    }
                }.value
                guard isCurrent(generation), lastSessionID == session else { return }
                guard let result, !record.isTrashed, record.editJSON == before,
                      record.appliedPresetName == oldName else { tally.recordSkipped(); continue }
                record.editJSON = result.0
                record.appliedPresetName = title
                record.verificationRaw = PhotoItem.Verification.ok.rawValue
                guard saveContext() else {
                    record.editJSON = before
                    record.appliedPresetName = oldName
                    record.verificationRaw = oldVerification
                    return
                }
                if !started { autoUndo.removeAll(); undoSession = session; started = true }
                autoUndo[id] = AutoUndoItem(before: before, name: oldName, verification: oldVerification,
                                           after: result.0, appliedName: title)
                setThumbnail(id: id, data: result.1)
                writeThumbnailCache(id: id, data: result.1)
                tally.recordSuccess()
            }
            statusMessage = tally.summary(action: title)
        }
    }

    private func undoAutomaticBatch() {
        guard !isBusy, lastSessionID == undoSession else { return }
        let targets = activeRecords.filter { autoUndo[$0.id] != nil }
        let generation = beginOperation()
        operationTask = Task { @MainActor in
            defer { finishOperation(generation: generation) }
            var tally = OperationTally()
            for record in targets {
                guard isCurrent(generation), lastSessionID == undoSession else { return }
                let id = record.id, path = record.relativePath, format = record.format
                guard let item = autoUndo[id], record.editJSON == item.after,
                      record.appliedPresetName == item.appliedName,
                      let edit = try? JSONDecoder().decode(EditSettings.self, from: item.before)
                else { autoUndo[id] = nil; tally.recordSkipped(); continue }
                let thumbnail = await Task.detached(priority: .userInitiated) {
                    Self.loadPreview(recordID: id, relativePath: path, format: format)
                        .flatMap { ImageEditor.thumbnailData(data: $0, edit: edit) }
                }.value
                guard isCurrent(generation), lastSessionID == undoSession else { return }
                guard let thumbnail, record.editJSON == item.after,
                      record.appliedPresetName == item.appliedName, !record.isTrashed else {
                    tally.recordSkipped()
                    continue
                }
                let verification = record.verificationRaw
                record.editJSON = item.before
                record.appliedPresetName = item.name
                record.verificationRaw = item.verification
                guard saveContext() else {
                    record.editJSON = item.after
                    record.appliedPresetName = item.appliedName
                    record.verificationRaw = verification
                    return
                }
                setThumbnail(id: id, data: thumbnail)
                writeThumbnailCache(id: id, data: thumbnail)
                autoUndo[id] = nil
                tally.recordSuccess()
            }
            statusMessage = tally.summary(action: englishUI ? "Undo Auto" : "تراجع أوتو")
        }
    }

    /// تطبيق أوتو راجعه المصور في شاشة الفرز الذكي (المرحلة
    /// 07) على صور اختارها صراحة — لا تطبيق تلقائي بلا مراجعة.
    private func applyReviewedAuto(
        _ chosen: [(UUID, EditSettings)]) {
        let generation = beginOperation()
        operationTask = Task { @MainActor in
            var tally = OperationTally()
            for (index, pair) in chosen.enumerated() {
                guard isCurrent(generation) else { return }
                progressText = "أوتو مراجَع: \(index + 1) من \(chosen.count)"
                guard let record = activeRecords
                    .first(where: { $0.id == pair.0 }) else {
                    tally.recordSkipped()
                    continue
                }
                let id = record.id, path = record.relativePath
                let format = record.format, edit = pair.1
                let thumbnail = await Task.detached(
                    priority: .userInitiated) { () -> Data? in
                    guard let preview = Self.loadPreview(
                        recordID: id, relativePath: path, format: format)
                    else { return nil }
                    return ImageEditor.thumbnailData(data: preview,
                                                     edit: edit)
                }.value
                guard isCurrent(generation) else { return }
                record.edit = edit
                record.appliedPresetName = "أوتو ذكي"
                record.verificationRaw = (thumbnail != nil
                    ? PhotoItem.Verification.ok : .needsReview).rawValue
                if let thumbnail {
                    setThumbnail(id: record.id, data: thumbnail)
                    writeThumbnailCache(id: record.id, data: thumbnail)
                    tally.recordSuccess()
                } else {
                    tally.recordFailure()
                }
                _ = saveContext()
            }
            statusMessage = tally.summary(action: "الأوتو المراجَع")
            finishOperation(generation: generation)
        }
    }

    /// نويز تلقائي جماعي لكل صورة على حدة: قوة من ISO الصورة
    /// نفسها (يُقرأ من EXIF إن غاب من السجل)، ومن لا ISO له
    /// يُقدَّر نويزه من تحليل صورته — لا تخطي ولا تعطيل.
    /// بقية تعديلات كل صورة محفوظة — تُمس قيم النويز فقط.
    /// مع ai=true تُفعَّل وصفة نويز AI المحلي لكل صورة بقوة
    /// من اقتراحها، ويُنفَّذ النموذج فعليًا عند المعاينة
    /// والتصدير (ثوانٍ للصورة) لا عند الضغط هنا.
    private func applyNoiseToSelection(ai: Bool = false) {
        let generation = beginOperation()
        let targets = selectedRecords()
        operationTask = Task { @MainActor in
            var tally = OperationTally()
            for (index, record) in targets.enumerated() {
                guard isCurrent(generation) else { return }
                progressText = ai ? "نويز AI: \(index + 1) من \(targets.count)" : "نويز تلقائي: \(index + 1) من \(targets.count)"
                let id = record.id, path = record.relativePath
                let format = record.format, knownISO = record.iso
                let currentEdit = record.edit
                let outcome = await Task.detached(priority: .userInitiated) { () -> (edit: EditSettings, iso: Int?, thumbnail: Data?)? in
                    let preview = Self.loadPreview(recordID: id, relativePath: path, format: format)
                    var iso = knownISO
                    if iso == nil {
                        iso = PhotoExif.read(
                            previewData: preview,
                            originalURL: StorageLayout.absoluteURL(relativePath: path),
                            fallbackISO: nil)?.iso
                    }
                    guard let suggestion = NoiseEstimator.suggestion(
                        iso: iso, data: preview) else { return nil }
                    var edit = NoiseCurve.applying(suggestion, to: currentEdit)
                    if ai {
                        edit.aiNoiseEnabled = true
                        edit.aiNoiseStrength = AIDenoiseEngine
                            .suggestedStrength(from: suggestion)
                    }
                    let thumbnail = preview.flatMap {
                        ImageEditor.thumbnailData(data: $0, edit: edit)
                    }
                    return (edit, iso, thumbnail)
                }.value
                guard isCurrent(generation) else { return }
                guard let outcome else {
                    tally.recordSkipped()
                    continue
                }
                record.edit = outcome.edit
                if record.iso == nil, let iso = outcome.iso {
                    record.iso = iso
                }
                record.verificationRaw = (outcome.thumbnail != nil
                    ? PhotoItem.Verification.ok : .needsReview).rawValue
                if let thumbnail = outcome.thumbnail {
                    setThumbnail(id: record.id, data: thumbnail)
                    writeThumbnailCache(id: record.id, data: thumbnail)
                    tally.recordSuccess()
                } else {
                    tally.recordFailure()
                }
                _ = saveContext()
            }
            statusMessage = tally.summary(action: ai ? "نويز AI المحلي" : "النويز التلقائي")
            finishOperation(generation: generation)
        }
    }

    /// لصق جماعي انتقائي (المرحلة 06): مجموعات مختارة من
    /// وصفة منسوخة في المحرر فوق كل صورة محددة، مع إبقاء بقية
    /// تعديلات كل صورة، ومصغرات محدثة وعدّاد صادق.
    private func applyClipboardToSelection(groups: Set<EditGroup>) {
        guard let source = EditClipboard.load(), !groups.isEmpty else {
            statusMessage = "لا إعدادات منسوخة — انسخ من المحرر أولًا"
            return
        }
        let generation = beginOperation()
        let targets = selectedRecords()
        operationTask = Task { @MainActor in
            var tally = OperationTally()
            for (index, record) in targets.enumerated() {
                guard isCurrent(generation) else { return }
                progressText = "لصق إعدادات: \(index + 1) من \(targets.count)"
                let edit = EditClipboard.applying(groups: groups,
                                                 from: source,
                                                 to: record.edit)
                let id = record.id, path = record.relativePath
                let format = record.format
                let thumbnail = await Task.detached(
                    priority: .userInitiated) { () -> Data? in
                    guard let preview = Self.loadPreview(
                        recordID: id, relativePath: path, format: format)
                    else { return nil }
                    return ImageEditor.thumbnailData(data: preview,
                                                     edit: edit)
                }.value
                guard isCurrent(generation) else { return }
                guard let thumbnail else {
                    tally.recordFailure()
                    continue
                }
                let before = EditSnapshot(edit: record.edit,
                                          presetName: record.appliedPresetName)
                guard edit != before.edit else {
                    tally.recordSuccess()
                    continue
                }
                let stamp = record.exportedAt
                let verification = record.verificationRaw
                record.edit = edit
                record.appliedPresetName = nil
                record.exportedAt = nil
                record.verificationRaw = PhotoItem.Verification.ok.rawValue
                guard saveContext() else {
                    record.edit = before.edit
                    record.appliedPresetName = before.presetName
                    record.exportedAt = stamp
                    record.verificationRaw = verification
                    tally.recordFailure()
                    break
                }
                EditHistoryStore.appendAsync(before: before,
                    current: EditSnapshot(edit: edit, presetName: nil), photoID: id)
                setThumbnail(id: id, data: thumbnail)
                writeThumbnailCache(id: id, data: thumbnail)
                tally.recordSuccess()
            }
            statusMessage = tally.summary(action: "لصق الإعدادات")
            finishOperation(generation: generation)
        }
    }

    /// تعيين مصغرة مع تحديث كاش الصور المفكوكة أولًا حتى
    /// تعرض الخلية الجديدة فورًا دون فك على الخيط الرئيسي.
    private func setThumbnail(id: UUID, data: Data) {
        ThumbnailImageCache.store(id: id, data: data)
        thumbnails[id] = data
    }

    private func writeThumbnailCache(id: UUID, data: Data) {
        Task.detached(priority: .background) {
            _ = try? StorageLayout.ensureDirectory(StorageLayout.thumbnailCache())
            try? data.write(to: StorageLayout.thumbnailCacheURL(photoID: id), options: [.atomic])
        }
    }

    /// المتبقي للتصدير من المحدد: لم يُصدّر بنجاح بعد.
    private var remainingExportCount: Int {
        selectedRecords().filter { $0.exportedAt == nil }.count
    }

    /// «تعديل وتصدير» دفعة واحدة (المرحلة 08): وصفة القالب على
    /// كل محدد تسلسليًا في الخلفية (ذاكرة صورة واحدة)، تقدم
    /// وسرعة ومتبقٍ، عدّ نجاح/فشل/تخطي، إلغاء يحفظ المتبقي
    /// للاستئناف، ووجهة محلية فقط. الواجهة لا تُحجب أبدًا.
    private func runExport(job: ExportEngine.Job,
                           resumeIDs: [UUID]? = nil) {
        let targets = resumeIDs.map { ids in
            activeRecords.filter { ids.contains($0.id) }
        } ?? selectedRecords()
        guard !targets.isEmpty else { return }
        pendingExport = nil
        let generation = beginOperation()
        var fullJob = job
        fullJob.sessionName = currentSession?.name ?? ""
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("wasla-export-\(UUID().uuidString)",
                                    isDirectory: true)
        operationTask = Task { @MainActor in
            var tally = OperationTally()
            var urls: [URL] = []
            var failures: [String] = []
            var rawCount = 0
            var previewCount = 0
            var completedBytes: Int64 = 0
            let startedAt = Date()
            try? FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            for (index, record) in targets.enumerated() {
                guard isCurrent(generation) else {
                    // إلغاء: المتبقي محفوظ للاستئناف بنفس الإعدادات
                    pendingExport = (fullJob,
                                     targets[index...].map(\.id))
                    statusMessage = "توقف التصدير — متبقٍ \(targets.count - index) صورة، استأنف من شريط الحالة"
                    return
                }
                let remaining = targets.count - index
                let speed = ExportSpeed.measure(
                    completedItems: tally.succeeded,
                    completedBytes: completedBytes,
                    elapsedSeconds: Date().timeIntervalSince(startedAt))
                progressText = "تصدير \(index + 1)/\(targets.count) — متبقٍ \(remaining)"
                    + (speed.map { " — \($0.arabicText)" } ?? "")
                    + ": \(record.fileName)"
                let id = record.id, path = record.relativePath
                let format = record.format
                let item = photoItem(for: record, preview: nil)
                let sequence = index + 1
                let result = await Task.detached(
                    priority: .userInitiated
                ) { () -> Result<ExportEngine.Outcome, WaslaError> in
                    var photo = item
                    photo.previewData = Self.loadPreview(
                        recordID: id, relativePath: path, format: format)
                    return Result {
                        try ExportEngine.exportOne(
                            photo: photo, sequence: sequence,
                            job: fullJob, directory: directory)
                    }.mapError {
                        ($0 as? WaslaError)
                            ?? .exportFailed(name: photo.fileName)
                    }
                }.value
                guard isCurrent(generation) else {
                    pendingExport = (fullJob,
                                     targets[index...].map(\.id))
                    statusMessage = "توقف التصدير — متبقٍ \(targets.count - index) صورة، استأنف من شريط الحالة"
                    return
                }
                switch result {
                case .success(let outcome):
                    urls.append(outcome.url)
                    completedBytes += outcome.byteCount
                    if outcome.path.isRaw { rawCount += 1 }
                    else if outcome.path == .embeddedPreview
                                || outcome.path == .previewOnly {
                        previewCount += 1
                    }
                    // الوصفة المنفذة تُحفظ على السجل، والتصدير
                    // يُعلّم ناجحًا بعد كتابة موثقة فقط
                    record.edit = outcome.appliedEdit
                    if let name = outcome.appliedPresetName {
                        record.appliedPresetName = name
                    }
                    record.exportedAt = Date()
                    _ = saveContext()
                    tally.recordSuccess()
                case .failure(let error):
                    tally.recordFailure()
                    failures.append(error.errorDescription
                                    ?? record.fileName)
                }
            }
            finishOperation(generation: generation)
            var summary = tally.summary(action: "تعديل وتصدير")
            if rawCount > 0 { summary += " — RAW أصلي: \(rawCount)" }
            if previewCount > 0 {
                summary += " — معاينة مدمجة فقط: \(previewCount)"
            }
            if let speed = ExportSpeed.measure(
                completedItems: tally.succeeded,
                completedBytes: completedBytes,
                elapsedSeconds: Date().timeIntervalSince(startedAt)) {
                summary += " — \(speed.arabicText)"
            }
            statusMessage = summary
            if let first = failures.first {
                errorMessage = failures.count > 1
                    ? "\(first) (وفشل \(failures.count - 1) غيرها)"
                    : first
            }
            guard !urls.isEmpty else { return }
            shareURLs = urls
            switch fullJob.template.destination {
            case .share:
                showShare = true
            case .files:
                showFilesExporter = true
            case .photos:
                await saveExportedToPhotos(urls: urls)
            }
        }
    }

    /// حفظ المجهز في ألبوم الصور بإذن إضافة فقط، وخطأ صريح
    /// عند الرفض — لا ادعاء حفظ لم يحدث.
    private func saveExportedToPhotos(urls: [URL]) async {
        let status = await PHPhotoLibrary.requestAuthorization(
            for: .addOnly)
        guard status == .authorized || status == .limited else {
            errorMessage = "لا إذن لإضافة الصور إلى الألبوم. فعّله من إعدادات iOS ثم أعد التصدير، أو اختر وجهة الملفات/المشاركة."
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for url in urls {
                    PHAssetChangeRequest
                        .creationRequestForAssetFromImage(atFileURL: url)
                }
            }
            statusMessage = "حُفظت \(urls.count) صورة في ألبوم الصور"
        } catch {
            errorMessage = "تعذر الحفظ في ألبوم الصور: \(error.localizedDescription)"
        }
    }

    private func exportSelection() {
        let generation = beginOperation()
        let targets = selectedRecords()
        operationTask = Task { @MainActor in
            var tally = OperationTally()
            var urls: [URL] = []
            var rawCount = 0
            var previewCount = 0
            var firstError: WaslaError?
            for (index, record) in targets.enumerated() {
                guard isCurrent(generation) else { return }
                progressText = "تصدير \(index + 1) من \(targets.count): \(record.fileName)"
                let id = record.id, path = record.relativePath, format = record.format
                let item = photoItem(for: record, preview: nil)
                let result = await Task.detached(priority: .userInitiated) { () -> Result<ExportService.ExportResult, WaslaError> in
                    var photo = item
                    photo.previewData = Self.loadPreview(recordID: id, relativePath: path, format: format)
                    return Result { try ExportService.exportEditedDetailed(photo) }
                        .mapError { ($0 as? WaslaError) ?? .exportFailed(name: photo.fileName) }
                }.value
                guard isCurrent(generation) else { return }
                switch result {
                case .success(let exported):
                    urls.append(exported.url)
                    if exported.path.isRaw { rawCount += 1 }
                    else if exported.path == .embeddedPreview
                                || exported.path == .previewOnly {
                        previewCount += 1
                    }
                    tally.recordSuccess()
                case .failure(let error):
                    tally.recordFailure()
                    if firstError == nil { firstError = error }
                }
            }
            shareURLs = urls
            var summary = tally.summary(action: "التصدير")
            if rawCount > 0 { summary += " — RAW أصلي: \(rawCount)" }
            if previewCount > 0 {
                summary += " — معاينة مدمجة فقط: \(previewCount)"
            }
            statusMessage = summary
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
                    VStack(spacing: 10) {
                        Image(systemName: "trash")
                            .font(.system(size: 36, weight: .light))
                        Text("السلة فارغة").font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(records) { record in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(record.fileName)
                                    .font(.subheadline).lineLimit(1)
                                Text("\(record.format) · \(ByteCountFormatter.string(fromByteCount: record.fileSize, countStyle: .file))")
                                    .font(.caption)
                                    .foregroundStyle(WaslaTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button("استعادة") { onRestore(record) }
                                .frame(minWidth: 44, minHeight: 44)
                            Button("حذف نهائي", role: .destructive) { pendingDelete = record }
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .font(.subheadline)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(WaslaTheme.background)
            .foregroundStyle(WaslaTheme.textPrimary)
            .navigationTitle("سلة المحذوفات")
            .navigationBarTitleDisplayMode(.inline)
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
                    .font(.caption)
                    .foregroundStyle(WaslaTheme.textSecondary)
            }
            .scrollContentBackground(.hidden)
            .background(WaslaTheme.background)
            .foregroundStyle(WaslaTheme.textPrimary)
            .navigationTitle("التخزين")
            .navigationBarTitleDisplayMode(.inline)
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
        .font(.subheadline)
        .frame(minHeight: 44)
    }
}

// Keep the same presentation and editing session across rotations.
private struct EditorPresentation<EditorContent: View>: ViewModifier {
    @Binding var item: PhotoItem?
    @ViewBuilder let editor: (PhotoItem) -> EditorContent
    func body(content: Content) -> some View {
        content.fullScreenCover(item: $item) { photo in editor(photo) }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}


/// ملف صورة منقول من معرض الصور بامتداده الأصلي (JPEG/HEIC/RAW
/// إن أتاحه النظام)، منسوخ إلى مجلد مؤقت خاص بالتطبيق حتى
/// يستورده مسار الجلسة المعتاد. الأصل في المعرض لا يُمس.
struct GalleryImportFile: Transferable {
    let url: URL

    // FileRepresentation يقبل نوعًا واحدًا في كل تمثيل
    // (importedContentType بالمفرد)؛ تمثيلان بنفس النسخ:
    // صورة عامة وRAW.
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            try copyToTemporary(received)
        }
        FileRepresentation(importedContentType: .rawImage) { received in
            try copyToTemporary(received)
        }
    }

    private static func copyToTemporary(
        _ received: ReceivedTransferredFile) throws -> GalleryImportFile {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("gallery-import", isDirectory: true)
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        let destination = dir.appendingPathComponent(
            "\(UUID().uuidString)-\(received.file.lastPathComponent)")
        try FileManager.default.copyItem(at: received.file, to: destination)
        return GalleryImportFile(url: destination)
    }
}


/// يركّب إيماءة تحديد بالسحب في وضع التحديد فقط حتى لا
/// تنافس تمرير الشبكة في الوضع العادي.
private struct DragSelectionModifier<G: Gesture>: ViewModifier {
    let isSelecting: Bool
    let gesture: G

    func body(content: Content) -> some View {
        if isSelecting {
            content.simultaneousGesture(gesture)
        } else {
            content
        }
    }
}
