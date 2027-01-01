import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// عنصر شريط مصغرات المحرر: صورة من جلسة المباراة الحالية.
struct EditorFilmstripItem: Identifiable, Equatable {
    let id: UUID
    let fileName: String
    var thumbnailData: Data?
}

/// هيستوغرام RGB حقيقي محسوب من الصورة المعروضة نفسها.
struct HistogramData: Equatable, Sendable {
    var red: [Double] = []
    var green: [Double] = []
    var blue: [Double] = []
    var luminance: [Double] = []
    var isEmpty: Bool { luminance.isEmpty }
}

/// محرر بمرجع بصري ملزم (2026-12-27، صورتا آيفون وآيباد):
/// أسود وألواح ‎#1c1c1e‎ وأحمر مرجاني للتصدير والمفعّل، شريط
/// علوي نحيف (رجوع/تراجع/إعادة/قبل-بعد/تصدير)، تبويبات
/// إضاءة/لون/تأثيرات/تفاصيل بخط نعناعي تحت المفعّل على الآيفون،
/// ولوحة يمين بأقسام قابلة للطي وهيستوغرام RGB وسكة أدوات عمودية
/// على الآيباد، شريط مصغرات الجلسة بإطار نعناعي للحالية وعدّاد
/// موضع ونسخ/لصق تعديلات وEXIF حقيقي إن وُجد في الملف.
/// لا أزرار ميتة: قص/أقنعة/إزالة/سجل/بصريات/منحنى/مزامنة غير
/// منفذة بعد فلا تظهر إطلاقًا؛ الظاهر فقط ما يعمل فعلًا الآن
/// (تعديل/فلاتر/نسخ-لصق/تقييم). الهيكل يستوعب الباقي لاحقًا.
struct EditorView: View {
    /// المحرر يملك صورة العمل: كل تعديل حالة داخلية، والحفظ
    /// للشاشة الأم عند التبديل والاختفاء فقط عبر persistPhoto.
    /// ربطها بحالة الشاشة الأم كان يعيد تقييم جسمها ومحتوى
    /// الورقة مع كل كتابة تعديل.
    @State private var photo: PhotoItem
    /// صور الجلسة الحالية لشريط المصغرات، بترتيب الشبكة نفسه.
    let filmstrip: [EditorFilmstripItem]
    /// تحميل صورة أخرى من الجلسة بمعاينتها عند تبديل المصغرة.
    let loadPhoto: (UUID) async -> PhotoItem?
    /// حفظ تعديل الصورة الحالية قبل تبديلها بأخرى من الشريط.
    let persistPhoto: (PhotoItem) -> Void

    @EnvironmentObject private var appSettings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private func localizedEditor(_ key: String) -> String {
        EditorLabels.localized(key, appSettings.language.locale)
    }
    private var isCompact: Bool {
        horizontalSizeClass == .compact || verticalSizeClass == .compact
    }
    @State private var compactCollapsed = false
    @State private var showFilmstrip = false
    @State private var livePassActive = false
    // Pay the first Core Image exposure kernel setup cost off the main
    // thread, once per process, before the first slider gesture.
    private nonisolated static let warmPreviewFilters: Void = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let sample = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32), format: format).image { c in
            c.cgContext.setFillColor(gray: 0.4, alpha: 1)
            c.cgContext.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        var edit = EditSettings()
        edit.exposure = 0.25
        if let source = sample.cgImage {
            _ = ImageEditor.renderInteractive(source, edit: edit)
            edit.texture = 10
            edit.clarity = 10
            edit.sharpness = 20
            _ = ImageEditor.renderInteractive(source, edit: edit)
        }
    }()
    @State private var dragSource: CGImage?
    @State private var noisePreview: ImageEditor.NoisePreview?
    @State private var noiseWork: Task<ImageEditor.NoisePreview?, Never>?
    @State private var noiseFailed = false
    #if DEBUG
    @State private var lastLiveEdit: EditSettings?
    @State private var liveSample: Data?
    @State private var photoRect: CGRect = .zero
    @State private var gestureID = UUID()
    @State private var displayedEdit: EditSettings?
    @State private var dragFrameCount = 0
    @State private var diagLog = DiagGestureLog()
    @State private var diagLogText = ""
    private static let recordingUITest = UITestSeed.isRequested
    #if DEBUG
    /// حقول قيم التحرير في سجل التشخيص (بناء 17: أضيف hi/gsh
    /// لالتقاط Highlights وقوة تدرج الظلال الفاشلتين في #113).
    private static func diagFields(_ edit: EditSettings) -> String {
        func f(_ v: Double) -> String { String(format: "%.3f", v) }
        return "exp=\(f(edit.exposure)) con=\(f(edit.contrast)) hi=\(f(edit.highlights)) gsh=\(f(edit.grading.shadows.strength))"
    }
    #endif
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var rendered: UIImage?
    @State private var original: UIImage?
    @State private var histogram = HistogramData()
    @State private var exif: PhotoExif?
    /// مقارنة مقسومة قبل/بعد بمقبض سحب (زر الشريط العلوي).
    @State private var compareSplit = false
    @State private var splitFraction: Double = 0.5
    /// ضغط مطوّل على الصورة: الأصل أثناء الضغط فقط.
    @State private var pressOriginal = false
    /// «قبل» مؤطر بنفس قص/استقامة «بعد» (هندسة فقط).
    @State private var originalFramed: UIImage?
    @State private var originalFramedKey: String?
    @State private var tool: Tool = .edit
    @State private var section: Section = .light
    /// الإعداد المختار داخل القسم (تبويب فرعي بمنزلق واحد
    /// كبير كما لايت روم، بدل قائمة منزلقات مزدحمة).
    @State private var selectedControlID = "exposure"
    /// تكبير المعاينة: 1 = ملاءمة، وأكثر حتى فحص التفاصيل.
    @State private var zoomScale: CGFloat = 1
    @State private var zoomOffset: CGSize = .zero
    @State private var zoomGestureStart: CGFloat = 0
    @State private var panStartOffset: CGSize?
    @State private var expandedSection: Section? = .light
    @State private var history = EditHistory()
    @State private var dragStart: EditSnapshot?
    @State private var copiedSnapshot: EditSnapshot?
    @State private var filmstripItems: [EditorFilmstripItem]
    @State private var isSwitching = false
    @State private var renderTask: Task<Void, Never>?
    /// مهمة الرسم الخلفية نفسها قابلة للإلغاء: إلغاء مهمة
    /// الانتظار وحده كان يترك رسومًا قديمة تتراكم على GPU
    /// أثناء سحب المنزلق فتقطّع التمرير والسحب معًا.
    @State private var renderWorkTask:
        Task<(UIImage?, HistogramData), Never>?
    @State private var renderGeneration = 0
    @State private var isSliderDragging = false
    /// نسخة معاينة مصغرة 1600px تُجهز مرة عند الفتح: الرسم
    /// أثناء السحب لا يفك الملف الكامل كل حركة.
    @State private var previewSourceData: Data?
    /// تقدير نويز من تحليل الصورة عند غياب ISO.
    @State private var noiseEstimate: NoiseCurve.Suggestion?
    @State private var autoTask: Task<Void, Never>?
    @State private var isAnalyzing = false
    @State private var presentedRecipe: EditSettings?
    @State private var isExporting = false
    @State private var shareURLs: [URL] = []
    @State private var showShare = false
    @State private var errorMessage: String?
    /// نتيجة فحص فكّ RAW لهذا الملف بعينه (nil = لم يُفحص بعد)
    @State private var rawDecodable: Bool?
    @State private var showPixelPreview = false
    // المرحلة 06
    @State private var userPresets: [UserPreset] = []
    @State private var showSavePreset = false
    @State private var newPresetName = ""
    @State private var showPresetImporter = false
    @State private var presetShareURL: URL?
    @State private var showCopyGroups = false
    @State private var panelsHidden = false
    // المرحلة 07 — قناع لاعب ومراجعة أوتو
    @State private var maskPersonDetected: Bool?
    // الأقنعة المتعددة والتاريخ الدائم
    @State private var selectedMaskID: UUID?
    @State private var brushMode = false
    @State private var brushStrokeActive = false
    @State private var showRenameMask = false
    @State private var renameMaskText = ""
    @State private var showClearHistory = false
    @State private var historyLoadGeneration = 0
    @State private var historyLoading = false
    /// ترقيم صفحات اللوحات الطويلة بدل تمريرها: تمرير اللوحة
    /// كان يسرق سحب المنزلقات (قيمة ثابتة +0.00 على الجهاز
    /// والمحاكي)، فلا ScrollView حول لوحة المحرر بعد اليوم.
    @State private var presetPage = 0
    @State private var userPresetPage = 0
    @State private var presetPanelTab = 0
    @State private var maskPage = 0
    @State private var maskPanelTab = 0
    @State private var maskControlTab = 0
    @State private var autoGeneration = UUID()

    init(photo: PhotoItem,
         filmstrip: [EditorFilmstripItem] = [],
         loadPhoto: @escaping (UUID) async -> PhotoItem? = { _ in nil },
         persistPhoto: @escaping (PhotoItem) -> Void = { _ in }) {
        _photo = State(initialValue: photo)
        self.filmstrip = filmstrip
        self.loadPhoto = loadPhoto
        self.persistPhoto = persistPhoto
        _filmstripItems = State(initialValue: filmstrip)
    }

    /// الأدوات المنفذة فعليًا فقط — لا قص/أقنعة/إزالة/سجل بعد.
    private enum Tool: String, CaseIterable, Identifiable {
        case edit = "تعديل"
        case crop = "قص"
        case masks = "أقنعة"
        case filters = "أنماط"
        case rating = "تقييم"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .edit: return "slider.horizontal.3"
            case .crop: return "crop"
            case .masks: return "circle.dotted"
            case .filters: return "square.stack.3d.up"
            case .rating: return "star"
            }
        }
    }

    /// أقسام التعديل كما في المرجع زائد «إزالة النويز» (مرحلة 05)
    /// — لا بصريات بعد.
    private enum Section: String, CaseIterable, Identifiable {
        case light = "الإضاءة"
        case color = "اللون"
        case curve = "المنحنى"
        case effects = "التأثيرات"
        case detail = "التفاصيل"
        case noise = "إزالة النويز"
        case optics = "البصريات"
        var id: String { rawValue }
        var key: String {
            switch self {
            case .light: return "light"
            case .color: return "color"
            case .curve: return "curve"
            case .effects: return "effects"
            case .detail: return "detail"
            case .noise: return "noise"
            case .optics: return "optics"
            }
        }
        var icon: String {
            switch self {
            case .light: return "sun.max"
            case .color: return "circle.hexagongrid"
            case .curve: return "chart.xyaxis.line"
            case .effects: return "sparkle"
            case .detail: return "triangle"
            case .noise: return "waveform.path.ecg"
            case .optics: return "camera.aperture"
            }
        }
    }

    /// وسم مصدر العرض/التصدير بصدق: العرض معاينة سريعة،
    /// والتصدير من RAW الأصلي إن فكّه النظام فعلًا.
    private var sourceBadgeText: String {
        if RawFormat.isRaw(extension: photo.format) {
            if rawDecodable == true {
                return "معاينة سريعة — التصدير من RAW الأصلي كامل الدقة"
            }
            if rawDecodable == false {
                return "معاينة JPEG مدمجة فقط — النظام لا يفك هذا RAW"
            }
            return "جارٍ فحص فكّ RAW…"
        }
        return "الملف الأصلي \(photo.format.uppercased()) كامل الدقة"
    }

    private var currentIndex: Int? {
        filmstripItems.firstIndex { $0.id == photo.id }
    }

    private var currentSnapshot: EditSnapshot {
        EditSnapshot(edit: photo.edit, presetName: photo.appliedPresetName)
    }

    private var imageAspect: Double {
        let size = photo.previewSize
        guard size.width > 0, size.height > 0 else { return 1.5 }
        return Double(size.width / size.height)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            WaslaHairline()
            if isCompact {
                compactBody
            } else {
                regularBody
            }
        }
        .waslaScreen()
        #if DEBUG
        .overlay(alignment: .topLeading) {
            if Self.recordingUITest {
                Text("diag")
                    .font(.system(size: 1))
                    .opacity(0.01)
                    .frame(width: 2, height: 2)
                    .accessibilityIdentifier("editor-diag-log")
                    .accessibilityValue(diagLogText)
            }
        }
        #endif
        .environment(\.layoutDirection, appSettings.language.layoutDirection)
        .onChange(of: errorMessage) { _, newValue in
            if let newValue {
                DiagnosticLog.shared.log(
                    .app, level: .error, source: "محرر",
                    message: newValue)
            }
        }
        .onAppear {
            loadCurrentPhoto()
            if copiedSnapshot == nil, let stored = EditClipboard.load() {
                copiedSnapshot = EditSnapshot(edit: stored, presetName: nil)
            }
        }
        .onChange(of: photo.edit) { _, newEdit in
            #if DEBUG
            if Self.recordingUITest && isSliderDragging {
                diagLog.record("value", Self.diagFields(newEdit))
            }
            #endif
            rerender()
        }
        .onDisappear {
            stopRendering()
            autoTask?.cancel()
            // «تم» والمسح للإغلاق على السواء: آخر حالة تعديل
            // تُحفظ هنا مباشرة، لا عبر نسخة عند الشاشة الأم.
            persistHistory(leaving: true)
            persistPhoto(photo)
        }
        .sheet(isPresented: $showShare) { ShareSheet(items: shareURLs) }
        .alert("حفظ بريست", isPresented: $showSavePreset) {
            TextField("اسم البريست", text: $newPresetName)
            Button("حفظ") { saveUserPreset() }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("يُحفظ تعديل هذه الصورة الحالي بريستًا خاصًا بك")
        }
        .alert("إعادة تسمية القناع", isPresented: $showRenameMask) {
            TextField("اسم القناع", text: $renameMaskText)
            Button("حفظ") { renameSelectedMask() }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("اسم يميّز هذا القناع في قائمة الأقنعة")
        }
        .confirmationDialog(
            "مسح تاريخ تحرير هذه الصورة؟",
            isPresented: $showClearHistory,
            titleVisibility: .visible) {
            Button("مسح التاريخ", role: .destructive) {
                clearEditHistory()
            }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("يُحذف سجل التراجع والإعادة المحفوظ لهذه الصورة فقط، وتعديلها الحالي لا يتغير.")
        }
        .fileImporter(isPresented: $showPresetImporter,
                      allowedContentTypes: [.data],
                      allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                importPresetFile(url)
            }
        }
        .sheet(isPresented: $showCopyGroups) {
            CopyGroupsSheet { groups in
                if let copied = copiedSnapshot {
                    performChange {
                        photo.edit = EditClipboard.applying(
                            groups: groups, from: copied.edit,
                            to: photo.edit)
                        photo.appliedPresetName = nil
                        selectedMaskID = photo.edit.masks.first?.id
                    }
                }
            }
        }
        .sheet(isPresented: $showPixelPreview) {
            PixelPreviewView(photo: photo, rawDecodable: rawDecodable)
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

    // MARK: - التخطيطان

    /// آيفون: صورة أعلى، تبويبات أقسام، لوحة منزلقات، مصغرات،
    /// شريط أدوات سفلي — كما مرجع الآيفون.
    private var compactBody: some View {
        GeometryReader { proxy in
            let short = proxy.size.height < 430 && proxy.size.width >= 580
            let showStrip = (showFilmstrip || tool == .rating) && !short && filmstripItems.count > 1
            VStack(spacing: 0) {
                if compactCollapsed {
                    imageArea
                } else if short {
                    HStack(spacing: 0) {
                        compactControls.frame(width: min(350, proxy.size.width * 0.48))
                        verticalHairline
                        imageArea
                    }
                } else {
                    imageArea
                    if let exif, !exif.stripParts.isEmpty {
                        exifStrip(exif)
                    }
                    compactControls.frame(height: min(
                        compactPanelHeight + (tool == .edit ? 45 : 0),
                        max(100, (proxy.size.height - (showStrip ? 158 : 90)) * 0.58)))
                }
                if showStrip && !compactCollapsed {
                    WaslaHairline()
                    filmstripBar(thumbSize: 52)
                }
                WaslaHairline()
                bottomToolBar
            }
        }
    }

    private var compactControls: some View {
        VStack(spacing: 0) {
            if tool == .edit {
                sectionTabs.fixedSize(horizontal: false, vertical: true)
                WaslaHairline()
            }
            compactPanel
        }
    }

    /// آيباد: سكة أدوات أقصى اليمين، لوحة أقسام، صورة كبيرة
    /// تحتها EXIF ومصغرات وشريط نسخ/لصق وعدّاد — كما المرجع.
    private var regularBody: some View {
        HStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) { toolRail }.frame(width: 72)
            if !panelsHidden {
                verticalHairline
                sidePanel
                    .frame(width: 340)
                verticalHairline
            }
            imageColumn
        }
    }

    private var verticalHairline: some View {
        Rectangle()
            .fill(WaslaTheme.hairline)
            .frame(width: 1)
    }

    private var imageColumn: some View {
        VStack(spacing: 0) {
            imageArea
            if !panelsHidden {
                if let exif, !exif.stripParts.isEmpty {
                    exifStrip(exif)
                    WaslaHairline()
                }
                if filmstripItems.count > 1 { filmstripBar(thumbSize: 76) }
                WaslaHairline()
                copyPasteBar
            }
        }
    }

    // MARK: - الشريط العلوي النحيف الأسود

    private var topBar: some View {
        HStack(spacing: 0) {
            backButton(showsTitle: !isCompact)
            VStack(alignment: .leading, spacing: 1) {
                Text(photo.fileName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1).truncationMode(.middle)
    #if DEBUG
                    .accessibilityIdentifier(Self.recordingUITest && dragFrameCount >= 2
                        ? "editor-live-frames-ready" : "editor-file-name")
    #endif
                    .environment(\.layoutDirection, .leftToRight)
                if let currentIndex, !filmstripItems.isEmpty {
                    Text("\(currentIndex + 1) / \(filmstripItems.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(WaslaTheme.textSecondary)
                        .lineLimit(1)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            .frame(maxWidth: .infinity, alignment: isCompact ? .leading : .center)
            undoButton
            redoButton
            beforeAfterButton
            exportButton.fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 56)
        .background(WaslaTheme.background)
    }

    /// الرجوع هو «تم»: الإغلاق يحفظ التعديل كما كان دائمًا
    /// (حفظ شاشة المباراة عند اختفاء المحرر).
    private func backButton(showsTitle: Bool) -> some View {
        Button {
            dismiss()
        } label: {
            HStack(spacing: 2) {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 17, weight: .semibold))
                if showsTitle {
                    Text("وَصلة")
                        .font(.headline)
                        .lineLimit(1)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(WaslaTheme.textPrimary)
        .accessibilityIdentifier("editor-back")
        .accessibilityLabel("تم — إغلاق المحرر وحفظ التعديل")
    }

    private var undoButton: some View {
        WaslaIconButton(icon: "arrow.uturn.backward", label: "تراجع",
                        isDisabled: !history.canUndo) {
            if let snapshot = history.undo(current: currentSnapshot) {
                applySnapshot(snapshot)
                persistHistory()
            }
        }
        .accessibilityIdentifier("editor-undo")
    }

    private var redoButton: some View {
        WaslaIconButton(icon: "arrow.uturn.forward", label: "إعادة",
                        isDisabled: !history.canRedo) {
            if let snapshot = history.redo(current: currentSnapshot) {
                applySnapshot(snapshot)
                persistHistory()
            }
        }
        .accessibilityIdentifier("editor-redo")
    }

    private var beforeAfterButton: some View {
        WaslaIconButton(icon: "rectangle.split.2x1",
                        label: compareSplit
                            ? "إغلاق مقارنة قبل وبعد"
                            : "مقارنة قبل وبعد",
                        isSelected: compareSplit,
                        isDisabled: original == nil) {
            compareSplit.toggle()
            if compareSplit { ensureOriginalFramed() }
        }
        .accessibilityIdentifier("editor-before-after")
    }

    /// تصدير ممتلئ كما المرجع: يصدّر الصورة الحالية المعدّلة
    /// بنفس مسار التصدير الحالي ويفتح المشاركة، دون إغلاق المحرر
    /// ودون كسر حفظ «تم».
    @ViewBuilder
    private var exportButton: some View {
        if isExporting {
            ProgressView()
                .controlSize(.small)
                .tint(WaslaTheme.onAccent)
                .frame(width: 92, height: 38)
                .background(WaslaTheme.accent,
                            in: RoundedRectangle(cornerRadius: 9))
                .accessibilityLabel("جارٍ التصدير")
        } else {
            WaslaPrimaryButton(title: appSettings.t("تصدير", "Export"), icon: isCompact ? nil : "square.and.arrow.up",
                               isDisabled: photo.previewData == nil
                                   && photo.originalURL == nil) {
                exportCurrent()
            }
            .accessibilityIdentifier("editor-export")
        }
    }

    // MARK: - الصورة وقبل/بعد

    /// مفتاح هندسة «قبل»: يتغير فقط مع القص/الاستقامة.
    private var geometryKey: String {
        let c = photo.edit.crop
        return "\(photo.id)|\(c.x)|\(c.y)|\(c.width)|\(c.height)"
            + "|\(c.quarterTurns)|\(c.flipHorizontal)"
            + "|\(c.flipVertical)|\(photo.edit.straighten)"
    }

    /// تجهيز «قبل» بنفس إطار «بعد» (قص/استقامة/قلب فقط،
    /// بلا أي تعديل لون) في الخلفية، مرة لكل هندسة.
    private func ensureOriginalFramed() {
        let key = geometryKey
        guard originalFramedKey != key,
              let data = previewSourceData ?? photo.previewData
        else { return }
        originalFramedKey = key
        let geometry = photo.edit.geometryOnly
        let photoID = photo.id
        Task { @MainActor in
            let image = await Task.detached(priority: .userInitiated) {
                ImageEditor.renderPreview(data: data, edit: geometry,
                                          maxDimension: 1600)
            }.value
            guard photo.id == photoID, geometryKey == key else { return }
            if let image { originalFramed = image }
        }
    }

    private func compareLabel(_ text: String,
                              identifier: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(.black.opacity(0.55), in: Capsule())
            .accessibilityIdentifier(identifier)
            .accessibilityLabel(text)
    }

    /// مستطيل الصورة الملائم داخل المساحة (نفسه لقبل وبعد).
    private func fittedRect(in size: CGSize,
                            aspect: CGFloat) -> CGRect {
        guard aspect > 0, size.width > 0, size.height > 0 else {
            return CGRect(origin: .zero, size: size)
        }
        var width = size.width
        var height = width / aspect
        if height > size.height {
            height = size.height
            width = height * aspect
        }
        return CGRect(x: (size.width - width) / 2,
                      y: (size.height - height) / 2,
                      width: width, height: height)
    }

    /// حدود سحب المكبّرة: لا تخرج الصورة عن المساحة أكثر
    /// مما يسمح به حجمها المكبر.
    private func clampedZoomOffset(_ offset: CGSize, rect: CGRect,
                                   area: CGSize) -> CGSize {
        let maxX = max(0, (rect.width * zoomScale - area.width) / 2)
        let maxY = max(0, (rect.height * zoomScale - area.height) / 2)
        return CGSize(width: min(max(offset.width, -maxX), maxX),
                      height: min(max(offset.height, -maxY), maxY))
    }

    private var imageArea: some View {
        GeometryReader { geometry in
            let pad: CGFloat = isCompact ? 0 : 14
            let area = CGSize(
                width: max(1, geometry.size.width - pad * 2),
                height: max(1, geometry.size.height - pad * 2))
            let reference = rendered ?? originalFramed ?? original
            let aspect = reference.map {
                $0.size.width / max(1, $0.size.height)
            } ?? 1.5
            let rect = fittedRect(in: area, aspect: aspect)
                .offsetBy(dx: pad, dy: pad)
            let splitX = rect.minX + rect.width
                * CGFloat(min(0.95, max(0.05, splitFraction)))
            ZStack(alignment: .topLeading) {
                Color.black
                // طبقات الصورة والمقارنة والشبكة تكبر معًا
                // بالقرص، والشارة والأزرار خارج التكبير.
                Group {
                if let rendered {
                    Image(uiImage: rendered)
                        .resizable()
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                } else if let original {
                    Image(uiImage: original)
                        .resizable()
                        .scaledToFit()
                        .frame(width: area.width, height: area.height)
                        .position(x: geometry.size.width / 2,
                                  y: geometry.size.height / 2)
                } else if photo.previewData == nil {
                    VStack(spacing: 10) {
                        Image(systemName: "photo.badge.exclamationmark")
                            .font(.system(size: 36, weight: .light))
                        Text(WaslaError.noPreview(name: photo.fileName)
                            .errorDescription ?? "")
                            .font(.caption)
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .padding(24)
                    .frame(width: geometry.size.width,
                           height: geometry.size.height)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "photo")
                            .font(.system(size: 36, weight: .light))
                        Text("جارٍ تجهيز المعاينة…")
                            .font(.caption)
                    }
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .frame(width: geometry.size.width,
                           height: geometry.size.height)
                }
                // «قبل» بنفس الإطار تمامًا: مقسومة يسار المقبض
                // في المقارنة، وكاملة أثناء الضغط المطوّل.
                if (compareSplit || pressOriginal),
                   let before = originalFramed {
                    Image(uiImage: before)
                        .resizable()
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        .mask(alignment: .topLeading) {
                            Rectangle()
                                .frame(
                                    width: pressOriginal
                                        ? geometry.size.width
                                        : splitX,
                                    height: geometry.size.height)
                        }
                        .accessibilityIdentifier("editor-compare-before")
                }
                if compareSplit && !pressOriginal {
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: 2, height: rect.height)
                        .position(x: splitX, y: rect.midY)
                        .shadow(color: .black.opacity(0.5), radius: 2)
                    Image(systemName: "arrow.left.and.right")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 34, height: 34)
                        .background(.white, in: Circle())
                        .scaleEffect(1 / max(zoomScale, 1))
                        .position(x: splitX, y: rect.midY)
                        .accessibilityIdentifier("editor-compare-divider")
                        .accessibilityLabel("مقبض مقارنة قبل وبعد")
                    compareLabel("قبل",
                                 identifier: "editor-compare-before-label")
                        .scaleEffect(1 / max(zoomScale, 1))
                        .position(x: rect.minX + 34, y: rect.minY + 20)
                    compareLabel("بعد",
                                 identifier: "editor-compare-after-label")
                        .scaleEffect(1 / max(zoomScale, 1))
                        .position(x: rect.maxX - 34, y: rect.minY + 20)
                } else if pressOriginal {
                    compareLabel("قبل",
                                 identifier: "editor-compare-before-label")
                        .scaleEffect(1 / max(zoomScale, 1))
                        .position(x: rect.minX + 34, y: rect.minY + 20)
                }
                // شبكة القص لا تتداخل مع المقارنة أبدًا.
                if tool == .crop && !compareSplit && !pressOriginal {
                    Path { path in
                        for step in 1...2 {
                            let x = rect.minX + rect.width
                                * CGFloat(step) / 3
                            let y = rect.minY + rect.height
                                * CGFloat(step) / 3
                            path.move(to: CGPoint(x: x, y: rect.minY))
                            path.addLine(to: CGPoint(x: x,
                                                     y: rect.maxY))
                            path.move(to: CGPoint(x: rect.minX, y: y))
                            path.addLine(to: CGPoint(x: rect.maxX,
                                                     y: y))
                        }
                    }
                    .stroke(Color.white.opacity(0.35), lineWidth: 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                // تراكب القناع المحدد (فرشاة/خطي/شعاعي) فوق
                // الصورة نفسها وبإحداثياتها المعروضة
                if tool == .masks, !compareSplit, !pressOriginal {
                    maskOverlay(rect: rect)
                }
                }
                .scaleEffect(zoomScale)
                .offset(zoomOffset)
                // الصورة المكبرة تتجاوز إطارها بصريًا؛ بلا هذا
                // تسرق لمس اللوحة السفلية والأقسام. الإيماءات
                // على حاوية منطقة الصورة نفسها لا على الصورة.
                .allowsHitTesting(false)
                if !compareSplit && !pressOriginal && !compactCollapsed && !panelsHidden {
                    Text(RawFormat.isRaw(extension: photo.format)
                         ? (rawDecodable == false ? "RAW · معاينة JPEG فقط" : "RAW")
                         : photo.format.uppercased())
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .background(.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 5))
                        .padding(10)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("editor-source-badge")
                        .accessibilityLabel(sourceBadgeText)
                    if isCompact && tool == .edit && !histogram.isEmpty && geometry.size.height > 170 {
                        histogramBox
                            .frame(width: 98)
                            .position(x: 62, y: geometry.size.height - 34)
                            .allowsHitTesting(false)
                    }
                }
                if isSwitching {
                    Label("جارٍ تحميل الصورة…", systemImage: "photo")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(12)
                        .background(.black.opacity(0.55),
                                    in: RoundedRectangle(cornerRadius: 10))
                        .position(x: geometry.size.width / 2,
                                  y: geometry.size.height - 34)
                        .accessibilityLabel("جارٍ تحميل الصورة")
                }
                if zoomScale > 1.02 {
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) {
                            zoomScale = 1
                            zoomOffset = .zero
                        }
                        rerender()
                    } label: {
                        Label("ملاءمة \(Int((zoomScale * 100).rounded()))%",
                              systemImage: "arrow.down.right.and.arrow.up.left")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(.black.opacity(0.6), in: Capsule())
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .position(x: geometry.size.width - 76,
                              y: geometry.size.height - 34)
                    .accessibilityIdentifier("editor-zoom-fit")
                    .accessibilityLabel("العودة لملاءمة الصورة")
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("editor-image-area")
            #if DEBUG
            .onChange(of: geometry.frame(in: .global), initial: true) { _, bounds in
                if Self.recordingUITest { photoRect = bounds }
            }
            #endif
            .contentShape(Rectangle())
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.25)
                    .onChanged { _ in
                        if !compareSplit && zoomScale <= 1.02
                            && !isBrushDrawingActive {
                            ensureOriginalFramed()
                            pressOriginal = true
                        }
                    }
                    .onEnded { _ in pressOriginal = false }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        if zoomGestureStart == 0 {
                            zoomGestureStart = zoomScale
                        }
                        zoomScale = min(8, max(1, zoomGestureStart
                                               * value.magnification))
                        zoomOffset = clampedZoomOffset(
                            zoomOffset, rect: rect,
                            area: geometry.size)
                    }
                    .onEnded { _ in
                        zoomGestureStart = 0
                        if zoomScale <= 1.02 {
                            zoomScale = 1
                            zoomOffset = .zero
                        }
                        // معاينة عالية الدقة عند التكبير
                        rerender()
                    }
            )
            .simultaneousGesture(
                TapGesture(count: 2)
                    .onEnded {
                        if zoomScale > 1.02 {
                            withAnimation(.easeOut(duration: 0.2)) {
                                zoomScale = 1
                                zoomOffset = .zero
                            }
                        } else {
                            // نقر مزدوج: ملاءمة <-> 100% تقريبًا
                            let pixelWidth = rendered?.size.width
                                ?? rect.width * 2
                            let hundred = pixelWidth
                                / max(rect.width, 1)
                            withAnimation(.easeOut(duration: 0.2)) {
                                zoomScale = min(8, max(2, hundred))
                                zoomOffset = .zero
                            }
                        }
                        rerender()
                    }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if isBrushDrawingActive && !compareSplit {
                            drawBrushPoint(
                                location: value.location,
                                rect: rect, area: geometry.size)
                        } else if compareSplit {
                            // مقبض المقارنة في إحداثيات ما قبل
                            // التكبير: نعكس التحويل عن موقع اللمس
                            let center = CGPoint(
                                x: geometry.size.width / 2,
                                y: geometry.size.height / 2)
                            let unzoomedX = center.x
                                + (value.location.x - center.x
                                   - zoomOffset.width) / max(zoomScale, 1)
                            let fraction = (unzoomedX - rect.minX)
                                / max(1, rect.width)
                            splitFraction = Double(
                                min(0.95, max(0.05, fraction)))
                        } else if zoomScale > 1.02 {
                            if panStartOffset == nil {
                                panStartOffset = zoomOffset
                            }
                            let start = panStartOffset ?? .zero
                            zoomOffset = clampedZoomOffset(
                                CGSize(
                                    width: start.width
                                        + value.translation.width,
                                    height: start.height
                                        + value.translation.height),
                                rect: rect, area: geometry.size)
                        }
                    }
                    .onEnded { value in
                        panStartOffset = nil
                        if brushStrokeActive {
                            finishBrushStroke()
                            return
                        }
                        // تنقل بالسحب بين صور الجلسة عند
                        // الملاءمة فقط، لا أثناء مقارنة أو تكبير.
                        guard !compareSplit, zoomScale <= 1.02,
                              abs(value.translation.width) > 70,
                              abs(value.translation.height) < 60,
                              let index = currentIndex else { return }
                        let next = value.translation.width < 0
                            ? index + 1 : index - 1
                        guard filmstripItems.indices.contains(next)
                        else { return }
                        switchPhoto(to: filmstripItems[next])
                    }
            )
            .accessibilityHint(
                "اضغط مطولًا لعرض قبل، أو زر قبل وبعد لمقارنة مقسومة")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .clipped()
        .onChange(of: geometryKey) { _, _ in
            if compareSplit || pressOriginal {
                ensureOriginalFramed()
            } else {
                originalFramedKey = nil
            }
        }
    }

    /// شريط EXIF تحت الصورة (آيباد): قيم حقيقية من الملف فقط،
    /// ولا يظهر أصلًا إن لم توجد بيانات.
    private func exifStrip(_ exif: PhotoExif) -> some View {
        HStack(spacing: isCompact ? 7 : 14) {
            ForEach(Array(exif.stripParts.enumerated()), id: \.offset) { pair in
                if pair.offset > 0 {
                    Rectangle()
                        .fill(WaslaTheme.hairline)
                        .frame(width: 1, height: 14)
                }
                Text(pair.element)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(1)
                    .environment(\.layoutDirection, .leftToRight)
            }
            Spacer(minLength: 4)
            if !isCompact, let preset = photo.appliedPresetName {
                Text(preset)
                    .font(.caption2)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 34)
        .background(WaslaTheme.background)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityIdentifier("editor-exif")
        .accessibilityLabel("بيانات التصوير: "
                            + exif.stripParts.joined(separator: "، "))
    }

    // MARK: - شريط مصغرات الجلسة

    /// مصغرات صور الجلسة الحالية، الحالية بإطار نعناعي، والضغط
    /// يحفظ تعديل الحالية ثم يبدّل إليها.
    private func filmstripBar(thumbSize: CGFloat) -> some View {
        EditorFilmstripBar(items: filmstripItems,
                           currentID: photo.id,
                           thumbSize: thumbSize,
                           isSwitching: isSwitching) { item in
            switchPhoto(to: item)
        }
    }

    // MARK: - شريطا الأدوات والنسخ/اللصق

    /// إجراءات التعديل مع قائمة للنسخ واللصق وإظهار المصغرات.
    private var bottomToolBar: some View {
        HStack(spacing: 0) {
            toolBarButton(.edit)
            toolBarButton(.crop)
            toolBarButton(.masks)
            toolBarButton(.filters)
            toolBarButton(.rating)
            Menu {
                Button { copyEdits() } label: { Label("نسخ التعديلات", systemImage: "doc.on.doc") }
                Button { pasteEdits() } label: { Label("لصق التعديلات", systemImage: "doc.on.clipboard") }
                    .disabled(copiedSnapshot == nil)
                Button { runAuto() } label: { Label("تعديل تلقائي", systemImage: "wand.and.stars") }
                    .disabled(photo.previewData == nil || isAnalyzing)
                if filmstripItems.count > 1 && tool != .rating && verticalSizeClass != .compact {
                    Button { showFilmstrip.toggle() } label: {
                        Label(showFilmstrip ? "إخفاء المصغرات" : "إظهار المصغرات", systemImage: "film")
                    }
                }
                Button { compactCollapsed.toggle() } label: {
                    Label(compactCollapsed ? "إظهار الأدوات" : "معاينة كاملة", systemImage: "viewfinder")
                }
                .accessibilityIdentifier("editor-toggle-panels")
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "ellipsis").frame(height: 20)
                    Text(appSettings.t("المزيد", "More")).font(WaslaTheme.studio(11))
                }
                .frame(maxWidth: .infinity, minHeight: 52)
                .contentShape(Rectangle())
            }
            .foregroundStyle(WaslaTheme.textSecondary)
            .accessibilityIdentifier("editor-more")
        }
        .padding(.top, 2)
        .background(WaslaTheme.panel)
    }

    private func toolBarButton(_ item: Tool) -> some View {
        let isSelected = tool == item
        return Button {
            compactCollapsed = false
            tool = item
        } label: {
            VStack(spacing: 3) {
                Image(systemName: item.icon)
                    .font(.system(size: 18, weight: .regular))
                Text(localizedEditor(item.rawValue))
                    .font(WaslaTheme.studio(11))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? WaslaTheme.accent
                                    : WaslaTheme.textSecondary)
        .accessibilityLabel(localizedEditor(item.rawValue))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var toolRail: some View {
        VStack(spacing: 6) {
            railButton(.edit)
            railButton(.crop)
            railButton(.masks)
            railButton(.filters)
            railButton(.rating)
            Spacer(minLength: 4)
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { panelsHidden.toggle() }
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: panelsHidden
                          ? "sidebar.right" : "rectangle.expand.vertical")
                        .font(.system(size: 19, weight: .regular))
                    Text(panelsHidden ? "إظهار" : "معاينة")
                        .font(.caption2)
                        .lineLimit(1)
                }
                .foregroundStyle(WaslaTheme.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 58)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("editor-toggle-panels")
            .accessibilityLabel(panelsHidden ? "إظهار اللوحات"
                                             : "إخفاء اللوحات لمعاينة كاملة")
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .frame(width: 72)
        .background(WaslaTheme.background)
    }

    private func railButton(_ item: Tool) -> some View {
        let isSelected = tool == item
        return Button {
            panelsHidden = false
            tool = item
        } label: {
            VStack(spacing: 4) {
                Image(systemName: item.icon)
                    .font(.system(size: 19, weight: .regular))
                Text(localizedEditor(item.rawValue))
                    .font(WaslaTheme.studio(11))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? WaslaTheme.accent
                                        : WaslaTheme.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(isSelected ? WaslaTheme.accentSoft : Color.clear,
                        in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(localizedEditor(item.rawValue))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var copyPasteBar: some View {
        HStack(spacing: 8) {
            copyPasteButton(title: appSettings.t("نسخ التعديلات", "Copy edits"), icon: "doc.on.doc",
                            isDisabled: false) {
                copyEdits()
            }
            .accessibilityIdentifier("editor-copy")
            copyPasteButton(title: appSettings.t("لصق", "Paste"), icon: "doc.on.clipboard",
                            isDisabled: copiedSnapshot == nil) {
                pasteEdits()
            }
            .accessibilityIdentifier("editor-paste")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    ForEach(1...5, id: \.self) { star in
                        Button { photo.rating = photo.rating == star ? 0 : star } label: {
                            Image(systemName: star <= photo.rating ? "star.fill" : "star")
                                .font(.system(size: 15))
                                .foregroundStyle(star <= photo.rating ? WaslaTheme.accent : WaslaTheme.textSecondary)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("تقييم \(star)")
                    }
                }.fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
            Spacer(minLength: 4)
            if let currentIndex, !filmstripItems.isEmpty {
                Text("\(currentIndex + 1) / \(filmstripItems.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(1)
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityIdentifier("editor-counter")
                    .accessibilityLabel(
                        "الصورة \(currentIndex + 1) من \(filmstripItems.count)")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
        .background(WaslaTheme.panel)
    }

    private func copyPasteButton(title: String, icon: String,
                                 isDisabled: Bool,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline)
                .lineLimit(1)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(WaslaTheme.textPrimary)
        .opacity(isDisabled ? 0.35 : 1)
        .disabled(isDisabled)
    }

    // MARK: - لوحتا الأدوات

    /// الحجم المفضل قبل تقييده بارتفاع النافذة.
    private var compactPanelHeight: CGFloat {
        switch tool {
        case .edit:
            switch section {
            case .noise:
                return photo.edit.aiNoiseEnabled ? 500 : 430
            case .color:
                return (selectedControlID == "hsl"
                        || selectedControlID == "grading") ? 285 : 260
            case .curve:
                return 310
            case .detail:
                return 240
            case .optics:
                return 230
            case .light, .effects:
                return 206
            }
        case .crop:
            return 300
        case .masks:
            return maskPanelTab == 1 ? 500 : 430
        case .filters:
            return 430
        case .rating:
            return 240
        }
    }

    private var compactPanel: some View {
        ScrollView(.vertical) {
            panelContent
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .id(tool.rawValue + section.rawValue + selectedControlID + String(maskPanelTab) + String(maskControlTab))
        .background(WaslaTheme.panel)
    }

    private var sidePanel: some View {
        VStack(spacing: 0) {
            if tool == .edit {
                HStack {
                    Text(appSettings.t("التعديلات", "Adjustments")).font(.custom("IBMPlexSansArabic-SemiBold", size: 18, relativeTo: .headline))
                    Spacer()
                    autoTab
                }
                .padding(.horizontal, 16)
                sectionTabs
                WaslaHairline()
            }
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 4) {
                    if !histogram.isEmpty && tool == .edit { histogramBox }
                    if tool == .edit && section == .light {
                        studioHeading(.light, shortcut: .curve)
                        studioRows(.light)
                        WaslaHairline()
                        studioHeading(.color, shortcut: .color)
                        studioRows(.color)
                    } else {
                        panelContent
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(tool.rawValue + section.rawValue)
        }
        .background(WaslaTheme.panel)
    }

    private func studioHeading(_ item: Section, shortcut: Section) -> some View {
        HStack(spacing: 8) {
            Label(localizedEditor(item.rawValue), systemImage: item.icon).font(WaslaTheme.studio(15))
            Spacer()
            Button(localizedEditor(shortcut == .curve ? "المنحنى" : "مزج الألوان")) {
                section = shortcut
                selectedControlID = shortcut == .color ? "hsl" : "curve"
            }
            .font(WaslaTheme.studio(12))
            .foregroundStyle(WaslaTheme.accent)
            .frame(minHeight: 44)
        }
    }

    private func studioRows(_ item: Section) -> some View {
        VStack(spacing: 2) {
            ForEach(controlTabs(for: item).filter { $0.id != "hsl" && $0.id != "grading" }) { tab in
                controlContent(item, activeID: tab.id)
            }
        }
    }

    /// مبدّل تبويبات صغير للوحات الطويلة (أقنعة/فلاتر)
    /// بدل تمريرها، كل تبويب محتواه ثابت الارتفاع.
    private func panelTabBar(_ titles: [String],
                             selection: Binding<Int>) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(titles.enumerated()), id: \.offset) { pair in
                let isSelected = selection.wrappedValue == pair.offset
                Button {
                    selection.wrappedValue = pair.offset
                } label: {
                    Text(localizedEditor(pair.element))
                        .font(.subheadline.weight(
                            isSelected ? .semibold : .regular))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(isSelected
                                    ? WaslaTheme.accentSoft
                                    : WaslaTheme.background,
                                    in: RoundedRectangle(
                                        cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(isSelected
                                          ? WaslaTheme.accent
                                          : WaslaTheme.hairline,
                                          lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(isSelected ? WaslaTheme.accent
                                            : WaslaTheme.textPrimary)
                .accessibilityIdentifier("editor-page-\(pair.offset)-\(titles.count)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    /// أزرار صفحة سابقة/تالية لقائمة طويلة بدل تمريرها.
    @ViewBuilder
    private func pagerRow(page: Binding<Int>, pageCount: Int,
                          label: String) -> some View {
        if pageCount > 1 {
            HStack(spacing: 8) {
                Button {
                    page.wrappedValue = max(0, page.wrappedValue - 1)
                } label: {
                    Label("السابق", systemImage: "chevron.right")
                        .font(.subheadline)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(WaslaTheme.accent)
                .disabled(page.wrappedValue == 0)
                .opacity(page.wrappedValue == 0 ? 0.35 : 1)
                Spacer(minLength: 4)
                Text("\(label) \(page.wrappedValue + 1) من \(pageCount)")
                    .font(.caption)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    page.wrappedValue = min(pageCount - 1,
                                            page.wrappedValue + 1)
                } label: {
                    Label("التالي", systemImage: "chevron.left")
                        .font(.subheadline)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(WaslaTheme.accent)
                .disabled(page.wrappedValue >= pageCount - 1)
                .opacity(page.wrappedValue >= pageCount - 1 ? 0.35 : 1)
            }
        }
    }

    @ViewBuilder
    private var panelContent: some View {
        switch tool {
        case .edit:
            if section == .light || section == .effects {
                studioRows(section)
            } else {
                sectionSliders(section)
            }
        case .crop:
            CropPanel(crop: $photo.edit.crop,
                      straighten: $photo.edit.straighten,
                      imageAspect: imageAspect,
                      onEditingChanged: sliderEditingChanged)
        case .masks:
            maskPanel
        case .filters:
            presetPanel
        case .rating:
            ratingPanel
        }
    }

    /// أقسام سفلية بأيقونة واسم كما لايت روم (بهوية وَصلة):
    /// تلقائي فعل فوري، ثم الأقسام، والمفعّل بلون التمييز بخلفية.
    private var sectionTabs: some View {
        Group {
            if isCompact {
                HStack(spacing: 0) {
                    autoTab
                    ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach([Section.light, .color, .effects, .detail, .optics, .curve, .noise]) { item in
                            sectionTab(item)
                        }
                    }
                    .padding(.horizontal, 14)
                    }
                }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 1), count: 4), spacing: 0) {
                    ForEach(Section.allCases) { item in sectionTab(item) }
                }
                .padding(.horizontal, 6)
            }
        }
        .background(WaslaTheme.panel)
    }

    private var autoTab: some View {
        Button {
            runAuto()
        } label: {
            VStack(spacing: 3) {
                if isAnalyzing { ProgressView().controlSize(.small) }
                else { Image(systemName: "wand.and.stars").font(.system(size: 16)) }
                Text(appSettings.t("أوتو", "Auto"))
                    .font(.caption2)
                    .lineLimit(1)
            }
            .frame(minWidth: isCompact ? 62 : 0,
                   maxWidth: isCompact ? nil : .infinity,
                   minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(WaslaTheme.accent)
        .background(WaslaTheme.accentSoft, in: RoundedRectangle(cornerRadius: 10))
        .disabled(photo.previewData == nil || isAnalyzing)
        .accessibilityIdentifier("editor-auto")
        .accessibilityLabel(appSettings.t("أوتو، الإضاءة والألوان والنويز والميلان", "Auto light, color, denoise and level"))
        .accessibilityValue(isAnalyzing ? "busy" : (photo.appliedPresetName == "أوتو" && presentedRecipe == photo.edit ? "applied" : "ready"))
    }

    private func sectionTab(_ item: Section) -> some View {
        let selected = section == item
        return Button {
            section = item
            expandedSection = item
            selectedControlID = Self.defaultControlID(for: item)
        } label: {
            HStack(spacing: 4) {
                if selected && isCompact { Image(systemName: item.icon).font(.caption) }
                Text(localizedEditor(item.rawValue))
                    .font(WaslaTheme.studio(13))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(minWidth: 44, minHeight: 44)
            .overlay(alignment: .bottom) {
                Capsule().fill(selected ? WaslaTheme.accent : .clear).frame(height: 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(selected ? WaslaTheme.accent : WaslaTheme.textSecondary)
        .accessibilityIdentifier("editor-section-\(item.key)")
        .accessibilityLabel(localizedEditor(item.rawValue))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private static func defaultControlID(for section: Section) -> String {
        switch section {
        case .light: return "exposure"
        case .color: return "temperature"
        case .curve: return "curve"
        case .effects: return "texture"
        case .detail: return "sharpness"
        case .noise: return "noise-luminance"
        case .optics: return "optics"
        }
    }

    /// تبويبات فرعية فوق منزلق واحد كبير لكل إعداد، كما
    /// لايت روم: القسم يفتح على إعداداته نصوصًا قابلة للتمرير
    /// والمختار تحته خط نعناعي ومنزلقه وحده بقيمة واضحة.
    /// كل الأدوات السابقة باقية (HSL/تدرج/منحنى/نويز/بصريات).
    private struct ControlTab: Identifiable {
        let id: String
        let title: String
    }

    private func controlTabs(for item: Section) -> [ControlTab] {
        switch item {
        case .light:
            return [("exposure", "التعريض"), ("contrast", "التباين"),
                    ("highlights", "الإضاءات"), ("shadows", "الظلال"),
                    ("whites", "الأبيض"), ("blacks", "الأسود")]
                .map { ControlTab(id: $0.0, title: $0.1) }
        case .color:
            return [("temperature", "الحرارة"), ("tint", "الصبغة"),
                    ("vibrance", "الحيوية"), ("saturation", "التشبع"),
                    ("hsl", "مزج الألوان"), ("grading", "تدرج الألوان")]
                .map { ControlTab(id: $0.0, title: $0.1) }
        case .curve:
            return [ControlTab(id: "curve", title: "منحنى الدرجات")]
        case .effects:
            return [("texture", "الملمس"), ("clarity", "الوضوح"),
                    ("dehaze", "إزالة الضباب"),
                    ("vignette", "تظليل الحواف")]
                .map { ControlTab(id: $0.0, title: $0.1) }
        case .detail:
            return [ControlTab(id: "sharpness", title: "الحدة")]
        case .noise:
            if photo.edit.aiNoiseEnabled { return [ControlTab(id: "ai", title: "AI")] }
            return [("noise-luminance", "نويز الإضاءة"),
                    ("noise-color", "نويز اللون"),
                    ("noise-detail", "حفظ التفاصيل")]
                .map { ControlTab(id: $0.0, title: $0.1) }
        case .optics:
            return [ControlTab(id: "optics", title: "البصريات")]
        }
    }

    @ViewBuilder
    private func sectionSliders(_ item: Section) -> some View {
        let tabs = controlTabs(for: item)
        let activeID = tabs.contains { $0.id == selectedControlID }
            ? selectedControlID : (tabs.first?.id ?? "")
        VStack(alignment: .leading, spacing: 8) {
            if tabs.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 18) {
                        ForEach(tabs.filter { item != .color || ["temperature", "hsl", "grading"].contains($0.id) }) { tab in
                            let isSelected = tab.id == activeID
                            Button {
                                selectedControlID = tab.id
                            } label: {
                                VStack(spacing: 5) {
                                    Text(localizedEditor(tab.id == "temperature" ? "توازن اللون" : tab.title))
                                        .font(.subheadline.weight(
                                            isSelected ? .semibold
                                                       : .regular))
                                        .lineLimit(1)
                                    Rectangle()
                                        .fill(isSelected
                                              ? WaslaTheme.accent
                                              : Color.clear)
                                        .frame(height: 2)
                                }
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(isSelected
                                             ? WaslaTheme.textPrimary
                                             : WaslaTheme.textSecondary)
                            .accessibilityIdentifier(
                                "editor-subtab-\(tab.id)")
                            .accessibilityLabel(localizedEditor(tab.title))
                            .accessibilityAddTraits(
                                isSelected ? .isSelected : [])
                        }
                    }
                }
            }
            if item == .color && activeID != "hsl" && activeID != "grading" {
                studioRows(.color)
            } else {
                controlContent(item, activeID: activeID)
            }
        }
    }

    @ViewBuilder
    private func controlContent(_ item: Section,
                                activeID: String) -> some View {
        switch item {
        case .light:
            switch activeID {
            case "contrast":
                sliderRow("التباين", \.contrast, -100...100, format: .signed)
            case "highlights":
                sliderRow("الإضاءات", \.highlights, -100...100,
                          format: .signed)
            case "shadows":
                sliderRow("الظلال", \.shadows, -100...100, format: .signed)
            case "whites":
                sliderRow("الأبيض", \.whites, -100...100, format: .signed)
            case "blacks":
                sliderRow("الأسود", \.blacks, -100...100, format: .signed)
            default:
                sliderRow("التعريض", \.exposure, -3...3, format: .exposure)
            }
        case .curve:
            CurveEditorView(points: $photo.edit.curvePoints,
                            onEditingChanged: sliderEditingChanged)
        case .color:
            switch activeID {
            case "tint":
                sliderRow("الصبغة", \.tint, -100...100, format: .signed,
                          gradient: [.green, .white, .purple])
            case "vibrance":
                sliderRow("الحيوية", \.vibrance, -100...100, format: .signed)
            case "saturation":
                sliderRow("التشبع", \.saturation, -100...100,
                          format: .signed)
            case "hsl":
                HSLPanel(hsl: $photo.edit.hsl,
                         onEditingChanged: sliderEditingChanged)
            case "grading":
                GradingPanel(grading: $photo.edit.grading,
                             onEditingChanged: sliderEditingChanged)
            default:
                sliderRow("الحرارة", \.temperature, -2000...2000,
                          format: .signed,
                          gradient: [.blue, .cyan, .white, .yellow, .orange])
            }
        case .effects:
            switch activeID {
            case "clarity":
                sliderRow("الوضوح", \.clarity, -100...100, format: .signed)
            case "dehaze":
                sliderRow("إزالة الضباب", \.dehaze, -100...100,
                          format: .signed)
            case "vignette":
                sliderRow("تظليل الحواف", \.vignette, -100...100,
                          format: .signed)
            default:
                sliderRow("الملمس", \.texture, -100...100, format: .signed)
            }
        case .optics:
            opticsPanel
        case .detail:
            sliderRow("الحدة", \.sharpness, 0...100, format: .plain)
            pixelPreviewButton
        case .noise:
            if !photo.edit.aiNoiseEnabled {
                switch activeID {
                case "noise-color":
                    sliderRow("ضوضاء اللون", \.colorNoiseReduction, 0...100, format: .plain)
                case "noise-detail":
                    if photo.edit.noiseReduction > 0 {
                        sliderRow("حفظ التفاصيل", \.noiseDetail, 0...100, format: .plain, resetValue: 50)
                    } else {
                        Text(appSettings.t("ارفع تقليل ضوضاء الإضاءة أولاً", "Increase luminance reduction first."))
                    }
                default:
                    sliderRow("ضوضاء الإضاءة", \.noiseReduction, 0...100, format: .plain)
                }
                noiseModeRow
                suggestedNoiseRow
            }
            aiNoiseRow
            pixelPreviewButton
            if let exif, !exif.detailParts.isEmpty {
                Text(exif.detailParts.joined(separator: " • "))
                    .font(.caption2)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(2)
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
    }

    private enum ValueFormat {
        case signed    // ‎+18 / -42‎ كما المرجع
        case plain     // ‎42‎
        case exposure  // ‎+0.35‎
        case degrees   // ‎+1.2°‎

        func text(_ value: Double) -> String {
            switch self {
            case .signed:
                let rounded = value.rounded()
                return String(format: "%+.0f", rounded == 0 ? 0 : rounded)
            case .plain:
                return String(format: "%.0f", value.rounded())
            case .exposure:
                let rounded = (value * 100).rounded() / 100
                return String(format: "%+.2f", rounded == 0 ? 0 : rounded)
            case .degrees:
                let rounded = (value * 10).rounded() / 10
                return String(format: "%+.1f°", rounded == 0 ? 0 : rounded)
            }
        }
    }

    /// صف منزلق كما المرجع: الاسم يمينًا والقيمة الرمادية يسارًا،
    /// مسار رفيع (مدرّج لوني للحرارة/الصبغة) ومقبض أبيض، وضغط
    /// مزدوج على الاسم يصفّر القيمة كما كان.
    /// الحرارة قيمة إزاحة موقعة لا درجة كلفن مطلقة: لا ادعاء K
    /// لأن توازن أبيض الصورة الأصلي غير معروف للمحرر.
    private func sliderRow(_ title: String,
                           _ keyPath: WritableKeyPath<EditSettings, Double>,
                           _ range: ClosedRange<Double>,
                           format: ValueFormat,
                           gradient: [Color]? = nil,
                           resetValue: Double = 0) -> some View {
        PanelSliderRow(title: title,
                       value: Binding(get: { photo.edit[keyPath: keyPath] }, set: { value in
                           var changed = photo
                           changed.edit[keyPath: keyPath] = value
                           photo = changed
                           if isSliderDragging { renderDrag() }
                       }),
                       range: range, gradient: gradient, resetValue: resetValue,
                       format: { format.text($0) }, onEditingChanged: sliderEditingChanged)
    }

    /// بداية السحب تحفظ لقطة، ونهايته تدفعها في مكدس التراجع.
    private func sliderEditingChanged(_ editing: Bool) {
        // المنزلق النظامي وإيماءة السحب المتزامنة قد يبلّغان
        // معًا: بداية واحدة ونهاية واحدة فقط للقطة التراجع.
        if editing == isSliderDragging { return }
        if editing {
    #if DEBUG
            gestureID = UUID()
            if Self.recordingUITest {
                diagLog.begin(gesture: gestureID,
                              exposure: photo.edit.exposure,
                              contrast: photo.edit.contrast,
                              highlights: photo.edit.highlights,
                              gradingShadowsStrength: photo.edit.grading.shadows.strength)
            }
            lastLiveEdit = photo.edit
            liveSample = Self.recordingUITest ? visiblePhotoPixels() : nil
            displayedEdit = nil
            if Self.recordingUITest { captureLivePixels(gesture: gestureID) }
            dragFrameCount = 0
    #endif
            isSliderDragging = true
            dragStart = currentSnapshot
        } else {
            isSliderDragging = false
            #if DEBUG
            if Self.recordingUITest {
                print("LIVE_QA visible=\(dragFrameCount)")
                diagLogText = diagLog.finish(counter: dragFrameCount,
                                             readiness: dragFrameCount >= 2)
            }
            #endif
            if let start = dragStart {
                history.record(before: start, current: currentSnapshot)
                dragStart = nil
                persistHistory()
            }
            // إفلات المنزلق: رسم كامل 1600px بجودة الوصفة
            // بعد معاينة السحب المخفضة.
            rerender()
        }
    }

    // MARK: - إزالة النويز (المرحلة 05)

    /// وضع سريع/جودة — اختيار حقيقي يغيّر طبقات المعالجة.
    private var noiseModeRow: some View {
        HStack(spacing: 8) {
            Text(appSettings.t("الوضع", "Mode"))
                .font(.subheadline)
                .lineLimit(1)
            Spacer(minLength: 4)
            ForEach(NoiseMode.allCases, id: \.self) { mode in
                let isSelected = photo.edit.noiseMode == mode
                Button {
                    performChange { photo.edit.noiseMode = mode }
                } label: {
                    Text(appSettings.t(mode.rawValue, mode == .fast ? "Fast" : "Quality"))
                        .font(.subheadline.weight(isSelected ? .semibold
                                                             : .regular))
                        .lineLimit(1)
                        .frame(minWidth: 64, minHeight: 44)
                        .background(isSelected ? WaslaTheme.accent
                                               : WaslaTheme.background,
                                    in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(isSelected ? .white
                                            : WaslaTheme.textSecondary)
                .accessibilityLabel("وضع إزالة النويز: \(mode.rawValue)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .accessibilityIdentifier("editor-noise-mode")
    }

    /// نويز تلقائي يعمل دائمًا: من ISO الصورة إن عُرف، وإلا
    /// من تحليل ضوضائها نفسها — لا زر معطّل لغياب ISO.
    private var suggestedNoiseRow: some View {
        let suggestion = NoiseCurve.suggested(iso: photo.iso ?? exif?.iso)
            ?? noiseEstimate
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion?.source == .imageAnalysis
                     ? "المقترح من تحليل الصورة" : "المقترح من ISO")
                    .font(.subheadline)
                    .lineLimit(1)
                Text(suggestionText(suggestion))
                    .font(.caption2)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                guard let suggestion else { return }
                performChange {
                    photo.edit = NoiseCurve.applying(suggestion,
                                                     to: photo.edit)
                }
            } label: {
                Text("تطبيق")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .frame(minWidth: 64, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(WaslaTheme.accent)
            .opacity(suggestion == nil ? 0.35 : 1)
            .disabled(suggestion == nil)
            .accessibilityIdentifier("editor-noise-suggested")
            .accessibilityLabel("تطبيق النويز التلقائي المقترح")
        }
    }

    @ViewBuilder
    private var aiNoiseRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(
                get: { photo.edit.aiNoiseEnabled },
                set: { value in
                    performChange {
                        photo.edit.aiNoiseEnabled = value
                        if value && photo.edit.aiNoiseStrength <= 0 { photo.edit.aiNoiseStrength = 70 }
                    }
                })) {
                Text(appSettings.t("نويز AI (محلي)", "AI denoise (on device)"))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .tint(WaslaTheme.accent)
            .frame(minHeight: 44)
            .disabled(!AIDenoiseEngine.isAvailable)
            .accessibilityIdentifier("editor-noise-ai")
            .accessibilityLabel("إزالة النويز بالذكاء الاصطناعي على الجهاز")
            if photo.edit.aiNoiseEnabled {
                if noiseFailed {
                    Text(appSettings.t("تعذرت معاينة النموذج. أوقفه للعودة إلى المعالجة العادية.",
                                       "AI preview failed. Turn it off to resume regular editing."))
                } else if noisePreview != nil {
                    sliderRow("قوة نويز AI", \.aiNoiseStrength, 1...100, format: .plain, resetValue: 70)
                } else {
                    ProgressView(appSettings.t("تجهيز المعاينة محليًا", "Preparing on-device preview"))
                }
            } else if !AIDenoiseEngine.isAvailable {
                Text(appSettings.t("النموذج غير متاح", "Model unavailable"))
            }
        }
    }

    private func suggestionText(_ suggestion: NoiseCurve.Suggestion?) -> String {
        guard let suggestion else {
            return "جارٍ تحليل ضوضاء الصورة…"
        }
        let values = "إضاءة \(Int(suggestion.luminance.rounded()))"
            + "، لون \(Int(suggestion.color.rounded()))"
        switch suggestion.source {
        case .iso(let iso):
            return "ISO \(iso) — \(values)"
        case .imageAnalysis:
            return "لا ISO في الملف — قُدّرت من الصورة: \(values)"
        }
    }

    /// معاينة قصّة بكسلات أصلية 100% لفحص النويز فعليًا.
    private var pixelPreviewButton: some View {
        Button {
            showPixelPreview = true
        } label: {
            Label("معاينة 100%", systemImage: "magnifyingglass")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(WaslaTheme.accent)
        .disabled(photo.previewData == nil && photo.originalURL == nil)
        .accessibilityIdentifier("editor-pixel-preview")
        .accessibilityLabel("معاينة قصّة بكسلات أصلية عند 100 بالمئة")
    }

    // MARK: - الفلاتر والتقييم

    /// بصريات بمفتاحين كما لايت روم، وكلاهما يعمل فعليًا
    /// في المعاينة والتصدير RAW وJPEG (ImageEditor)، زائد
    /// مفاتيح فك RAW النظامية إن عرضها النظام. لا منزلق وهمي.
    private var opticsPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(
                get: { photo.edit.chromaticAberration > 0 },
                set: { value in
                    performChange {
                        photo.edit.chromaticAberration = value ? 100 : 0
                    }
                })) {
                Text(appSettings.t("إزالة الانحراف اللوني", "Remove chromatic aberration"))
                    .font(.subheadline)
                    .lineLimit(1)
            }
            .tint(WaslaTheme.accent)
            .frame(minHeight: 44)
            .accessibilityIdentifier("editor-remove-chromatic")
            Toggle(isOn: Binding(
                get: { photo.edit.lensCorrection },
                set: { value in
                    performChange { photo.edit.lensCorrection = value }
                })) {
                Text(appSettings.t("تصحيح العدسة", "Lens correction"))
                    .font(.subheadline)
                    .lineLimit(1)
            }
            .tint(WaslaTheme.accent)
            .frame(minHeight: 44)
            .accessibilityIdentifier("editor-lens-correction")
            Text("إزالة الانحراف تزيل الهالات اللونية عند الحواف، وتصحيح العدسة يخفف التشوه وتظليل الزوايا بمعالجة على الجهاز في المعاينة والتصدير معًا — ليس ملف عدسة معايرًا لكل عدسة.")
                .font(.caption2)
                .foregroundStyle(WaslaTheme.textSecondary)
                .lineLimit(3)
        }
    }

    private var presetPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            panelTabBar([appSettings.t("الإضاءة", "Lighting"), appSettings.t("جاهزة", "Built-in"),
                         appSettings.t("بريستاتي", "My presets")], selection: $presetPanelTab)
            if presetPanelTab == 0 {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(LightingLook.allCases) { look in
                        let selected = photo.appliedPresetName == look.labels.0
                        Button { runAuto(look: look) } label: {
                            VStack(spacing: 5) {
                                Image(systemName: look.labels.2).font(.system(size: 18))
                                Text(appSettings.t(look.labels.0, look.labels.1)).font(.caption)
                            }
                            .frame(maxWidth: .infinity, minHeight: 58)
                            .foregroundStyle(selected ? WaslaTheme.accent : WaslaTheme.textPrimary)
                            .background(selected ? WaslaTheme.accentSoft : WaslaTheme.background,
                                        in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("lighting-" + look.rawValue)
                        .accessibilityAddTraits(selected && presentedRecipe == photo.edit ? .isSelected : [])
                        .disabled(isAnalyzing || photo.previewData == nil)
                    }
                }
                if isAnalyzing { ProgressView().controlSize(.small) }
            } else if presetPanelTab == 1 {
                let pageSize = 9
                let pageCount = max(1, (PresetLibrary.all.count
                                        + pageSize - 1) / pageSize)
                let page = min(presetPage, pageCount - 1)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104),
                                             spacing: 8)],
                          spacing: 8) {
                    ForEach(Array(PresetLibrary.all
                        .dropFirst(page * pageSize)
                        .prefix(pageSize))) { preset in
                        presetButton(preset)
                    }
                }
                pagerRow(page: $presetPage, pageCount: pageCount,
                         label: "صفحة الفلاتر")
            } else {
                userPresetSection
            }
            Button(role: .destructive) {
                performChange {
                    photo.edit = EditSettings()
                    photo.appliedPresetName = nil
                }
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

    private func presetButton(_ preset: Preset) -> some View {
        let isActive = photo.appliedPresetName == preset.name
        return Button {
            performChange {
                photo.edit = preset.edit
                photo.appliedPresetName = preset.name
            }
        } label: {
            Text(preset.name)
                .font(.caption.weight(isActive ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(isActive ? WaslaTheme.accentSoft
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

    /// تقييم حقيقي محفوظ مع الصورة (0...5) ونجمة — نفس حقول
    /// شبكة المباراة، تُحفظ عند إغلاق المحرر أو تبديل الصورة.
    private var ratingPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("التقييم")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            HStack(spacing: 6) {
                ForEach(1...5, id: \.self) { value in
                    Button {
                        photo.rating = photo.rating == value ? 0 : value
                    } label: {
                        Image(systemName: value <= photo.rating
                              ? "star.fill" : "star")
                            .font(.system(size: 26))
                            .foregroundStyle(value <= photo.rating
                                             ? .yellow
                                             : WaslaTheme.textSecondary)
                            .frame(width: 48, height: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("تقييم \(value)")
                    .accessibilityAddTraits(photo.rating == value
                                            ? .isSelected : [])
                }
                Spacer(minLength: 4)
            }
            HStack(spacing: 10) {
                Button {
                    photo.isStarred.toggle()
                } label: {
                    Label(photo.isStarred ? "مميزة بنجمة" : "نجمة",
                          systemImage: photo.isStarred ? "star.fill"
                                                       : "star")
                        .font(.subheadline)
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(photo.isStarred ? .yellow
                                                 : WaslaTheme.textPrimary)
                Button {
                    photo.isRejected.toggle()
                } label: {
                    Label(photo.isRejected ? "مرفوضة" : "رفض",
                          systemImage: photo.isRejected
                              ? "xmark.circle.fill" : "xmark.circle")
                        .font(.subheadline)
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(photo.isRejected ? WaslaTheme.danger
                                                  : WaslaTheme.textPrimary)
                Spacer(minLength: 4)
            }
        }
    }

    // MARK: - هيستوغرام RGB

    private var histogramBox: some View {
        Canvas { context, size in
            drawChannel(histogram.luminance, color: .white.opacity(0.35),
                        context: context, size: size)
            drawChannel(histogram.red, color: .red.opacity(0.55),
                        context: context, size: size)
            drawChannel(histogram.green, color: .green.opacity(0.50),
                        context: context, size: size)
            drawChannel(histogram.blue, color: .blue.opacity(0.55),
                        context: context, size: size)
        }
        .frame(height: isCompact ? 36 : 76)
        .padding(isCompact ? 4 : 8)
        .background(WaslaTheme.background,
                    in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(WaslaTheme.hairline, lineWidth: 1))
        .accessibilityIdentifier("editor-histogram")
        .accessibilityLabel("هيستوغرام ألوان الصورة المعروضة")
    }

    private func drawChannel(_ bins: [Double], color: Color,
                             context: GraphicsContext, size: CGSize) {
        guard bins.count > 1 else { return }
        var path = Path()
        path.move(to: CGPoint(x: 0, y: size.height))
        for (index, value) in bins.enumerated() {
            let x = size.width * CGFloat(index) / CGFloat(bins.count - 1)
            let y = size.height * (1 - CGFloat(min(max(value, 0), 1)))
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        context.fill(path, with: .color(color))
    }

    /// حساب قنوات RGB والإضاءة من نسخة مصغرة 96×96 من الصورة
    /// المعروضة — كلفة صغيرة ثابتة مهما كانت دقة الأصل.
    private nonisolated static func histogram(
        from image: UIImage) -> HistogramData {
        guard let cgImage = image.cgImage else { return HistogramData() }
        let width = 96
        let height = 96
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return HistogramData() }
        context.draw(cgImage,
                     in: CGRect(x: 0, y: 0, width: width, height: height))
        var red = [Double](repeating: 0, count: 64)
        var green = [Double](repeating: 0, count: 64)
        var blue = [Double](repeating: 0, count: 64)
        var luminance = [Double](repeating: 0, count: 64)
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[offset])
            let g = Double(pixels[offset + 1])
            let b = Double(pixels[offset + 2])
            red[min(63, Int(r / 4))] += 1
            green[min(63, Int(g / 4))] += 1
            blue[min(63, Int(b / 4))] += 1
            let lum = (r * 0.299 + g * 0.587 + b * 0.114) / 255
            luminance[min(63, Int(lum * 64))] += 1
        }
        let peak = max(red.max() ?? 1, green.max() ?? 1,
                       blue.max() ?? 1, luminance.max() ?? 1, 1)
        return HistogramData(red: red.map { $0 / peak },
                             green: green.map { $0 / peak },
                             blue: blue.map { $0 / peak },
                             luminance: luminance.map { $0 / peak })
    }

    // MARK: - أفعال التعديل

    private func applySnapshot(_ snapshot: EditSnapshot) {
        photo.edit = snapshot.edit
        photo.appliedPresetName = snapshot.presetName
    }

    /// تغيير فوري واحد (بريست/تصفير/لصق/أوتو) يدخل مكدس التراجع.
    private func performChange(_ mutate: () -> Void) {
        let before = currentSnapshot
        mutate()
        history.record(before: before, current: currentSnapshot)
        persistHistory()
    }

    /// حفظ تاريخ التحرير دائمًا بجانب الصورة (ملف جانبي
    /// بمعرفها) — كتابة متسلسلة في الخلفية لا تحجب الواجهة.
    private func persistHistory(leaving: Bool = false) {
        if historyLoading {
            // Only the delta is available until load completes.
            if leaving && !history.isEmpty {
                EditHistoryStore.mergeAsync(history, photoID: photo.id)
            }
            return
        }
        EditHistoryStore.saveAsync(history, photoID: photo.id)
    }

    /// مسح التاريخ بطلب المستخدم: ذاكرة وملف معًا، والتعديل
    /// الحالي لا يُمس.
    private func clearEditHistory() {
        historyLoadGeneration += 1
        historyLoading = false
        history.reset()
        dragStart = nil
        EditHistoryStore.clearAsync(photoID: photo.id)
    }

    /// نسخ إعدادات الصورة الحالية إلى حافظة داخلية داخل الجلسة.
    private func copyEdits() {
        copiedSnapshot = currentSnapshot
        EditClipboard.store(photo.edit)
    }

    /// لصق الإعدادات المنسوخة على الصورة الحالية — يدخل التراجع.
    /// لصق انتقائي: اختيار مجموعات الإعدادات قبل التطبيق.
    private func pasteEdits() {
        guard copiedSnapshot != nil else { return }
        showCopyGroups = true
    }

    // MARK: - بريستات المستخدم وXMP (المرحلة 06)

    @ViewBuilder
    private var userPresetSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("بريستاتي")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    newPresetName = ""
                    showSavePreset = true
                } label: {
                    Label("حفظ الحالي", systemImage: "plus")
                        .font(.subheadline)
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(WaslaTheme.accent)
                .accessibilityIdentifier("editor-preset-save")
                Button {
                    showPresetImporter = true
                } label: {
                    Label("استيراد", systemImage: "square.and.arrow.down")
                        .font(.subheadline)
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(WaslaTheme.accent)
                .accessibilityIdentifier("editor-preset-import")
                .accessibilityLabel("استيراد بريست أو XMP")
            }
            if userPresets.isEmpty {
                Text("لا بريستات خاصة بعد — احفظ تعديلك الحالي أو استورد XMP من Lightroom")
                    .font(.caption2)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(2)
            } else {
                let pageSize = 4
                let pageCount = max(1, (userPresets.count
                                        + pageSize - 1) / pageSize)
                let page = min(userPresetPage, pageCount - 1)
                ForEach(Array(userPresets
                    .dropFirst(page * pageSize)
                    .prefix(pageSize))) { preset in
                    userPresetRow(preset)
                }
                pagerRow(page: $userPresetPage,
                         pageCount: pageCount,
                         label: "صفحة بريستاتي")
            }
        }
        .onAppear { userPresets = PresetStore.load() }
    }

    private func userPresetRow(_ preset: UserPreset) -> some View {
        HStack(spacing: 8) {
            Button {
                performChange {
                    photo.edit = preset.edit
                    photo.appliedPresetName = preset.name
                }
            } label: {
                Text(preset.name)
                    .font(.subheadline)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 44,
                           alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(photo.appliedPresetName == preset.name
                             ? WaslaTheme.accent : WaslaTheme.textPrimary)
            Button {
                exportUserPreset(preset)
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(WaslaTheme.textSecondary)
            .accessibilityLabel("تصدير بريست \(preset.name)")
            Button(role: .destructive) {
                deleteUserPreset(preset)
            } label: {
                Image(systemName: "trash")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(WaslaTheme.danger)
            .accessibilityLabel("حذف بريست \(preset.name)")
        }
        .background(WaslaTheme.background,
                    in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 6)
    }

    private func saveUserPreset() {
        let name = newPresetName.trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            _ = try PresetStore.add(name: name, edit: photo.edit)
            userPresets = PresetStore.load()
        } catch {
            errorMessage = (error as? WaslaError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func deleteUserPreset(_ preset: UserPreset) {
        do {
            try PresetStore.delete(id: preset.id)
            userPresets = PresetStore.load()
        } catch {
            errorMessage = (error as? WaslaError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func exportUserPreset(_ preset: UserPreset) {
        do {
            let data = try PresetStore.exportData(preset)
            let url = UniqueFileName.uniqueURL(
                in: FileManager.default.temporaryDirectory,
                baseName: preset.name, pathExtension: "waslapreset")
            try data.write(to: url, options: [.atomic])
            shareURLs = [url]
            showShare = true
        } catch {
            errorMessage = (error as? WaslaError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// استيراد ملف بريست وَصلة أو XMP من Lightroom — يُحفظ
    /// بريستًا خاصًا ويُطبق فورًا، وحدود XMP في XMPParser.
    private func importPresetFile(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let ext = url.pathExtension.lowercased()
            let name: String
            let edit: EditSettings
            if ext == "xmp" {
                let result = try XMPParser.parse(data: data)
                name = result.name
                    ?? url.deletingPathExtension().lastPathComponent
                edit = result.edit
            } else {
                let preset = try PresetStore.importPreset(data: data)
                name = preset.name
                edit = preset.edit
            }
            let saved = try PresetStore.add(name: name, edit: edit)
            userPresets = PresetStore.load()
            performChange {
                photo.edit = saved.edit
                photo.appliedPresetName = saved.name
            }
        } catch {
            errorMessage = (error as? WaslaError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// تبديل الصورة من شريط المصغرات: حفظ تعديل الحالية أولًا،
    /// تحديث مصغرتها محليًا، ثم تحميل التالية بمعاينتها.
    private func switchPhoto(to item: EditorFilmstripItem) {
        guard item.id != photo.id, !isSwitching else { return }
        isSwitching = true
        let outgoing = photo
        persistHistory(leaving: true)
        persistPhoto(outgoing)
        Task { @MainActor in
            if let data = outgoing.previewData {
                let edit = outgoing.edit
                let thumbnail = await Task.detached(priority: .utility) {
                    ImageEditor.thumbnailData(data: data, edit: edit)
                }.value
                if let thumbnail,
                   let index = filmstripItems.firstIndex(
                       where: { $0.id == outgoing.id }) {
                    filmstripItems[index].thumbnailData = thumbnail
                }
            }
            guard let next = await loadPhoto(item.id) else {
                isSwitching = false
                errorMessage = WaslaError.noPreview(name: item.fileName)
                    .errorDescription
                return
            }
            photo = next
            dragStart = nil
            brushMode = false
            brushStrokeActive = false
            compareSplit = false
            pressOriginal = false
            isSwitching = false
            loadCurrentPhoto()
        }
    }

    /// تصدير/مشاركة الصورة الحالية المعدّلة بنفس مسار التصدير
    /// الحالي (ExportService) في الخلفية، دون إغلاق المحرر.
    private func exportCurrent() {
        guard !isExporting,
              photo.previewData != nil || photo.originalURL != nil
        else { return }
        isExporting = true
        let item = photo
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try ExportService.exportEditedDetailed(item).url }
                    .mapError { ($0 as? WaslaError)
                        ?? .exportFailed(name: item.fileName) }
            }.value
            isExporting = false
            switch result {
            case .success(let url):
                shareURLs = [url]
                showShare = true
            case .failure(let error):
                errorMessage = error.errorDescription
            }
        }
    }

    // MARK: - التحميل والرسم والأوتو

    /// تجهيز الصورة الحالية: أصل قبل/بعد، EXIF حقيقي من الملف،
    /// ثم رسم المعاينة المعدّلة.
    private func loadCurrentPhoto() {
        autoTask?.cancel()
        autoGeneration = UUID()
        presentedRecipe = nil
        isAnalyzing = false
        stopRendering()
        dragSource = nil
        noisePreview = nil
        noiseFailed = false
        dragStart = nil
        isSliderDragging = false
        zoomScale = 1
        zoomOffset = .zero
        // تاريخ دائم: يبدأ فارغًا ثم يُستعاد من ملف الصورة
        // الجانبي في الخلفية؛ خطوات جلسة بدأت قبل اكتماله
        // تُدمج بعده ولا تُدهس.
        history.reset()
        historyLoadGeneration += 1
        historyLoading = true
        let historyGeneration = historyLoadGeneration
        let historyPhotoID = photo.id
        selectedMaskID = photo.edit.masks.first?.id
        brushMode = false
        brushStrokeActive = false
        Task { @MainActor in
            let loaded = await EditHistoryStore.loadAsync(
                photoID: historyPhotoID)
            guard photo.id == historyPhotoID,
                  historyGeneration == historyLoadGeneration else { return }
            historyLoading = false
            let editedWhileLoading = !history.isEmpty
            if let loaded { history = loaded.mergingSession(history) }
            if editedWhileLoading && !isSwitching { persistHistory() }
        }
        // لا فك كامل الدقة على الخيط الرئيسي عند الفتح:
        // الأصل المعروض ومصدر رسم المعاينة نسخة 1600px
        // تُجهز في الخلفية، والتصدير من الأصل الكامل دائمًا.
        original = nil
        originalFramed = nil
        originalFramedKey = nil
        previewSourceData = nil
        noiseEstimate = nil
        rendered = nil
        histogram = HistogramData()
        exif = nil
        rawDecodable = nil
        let photoID = photo.id
        let previewData = photo.previewData
        let originalURL = photo.originalURL
        let fallbackISO = photo.iso
        if let previewData {
            Task { @MainActor in
                let prepared = await Task.detached(priority: .userInitiated) {
                    () -> (UIImage?, Data?, NoiseCurve.Suggestion?, CGImage?) in
                    let image = ThumbnailImageCache.decode(
                        data: previewData, maxPixel: 1600)
                    let sourceData = image?.jpegData(
                        compressionQuality: 0.92)
                    let estimate = fallbackISO == nil
                        ? NoiseEstimator.estimate(data: previewData)
                        : nil
                    let fast = ThumbnailImageCache.decode(data: sourceData ?? previewData, maxPixel: 384)?.cgImage
                    return (image, sourceData, estimate, fast)
                }.value
                guard photo.id == photoID else { return }
                original = prepared.0
                previewSourceData = prepared.1
                noiseEstimate = prepared.2
                if dragSource == nil { dragSource = prepared.3 }
                Task.detached(priority: .utility) { _ = Self.warmPreviewFilters }
                if photo.edit.isNeutral, let image = prepared.0 {
                    rendered = image
                }
                // «قبل» المؤطر جاهز قبل أول ضغطة مقارنة.
                ensureOriginalFramed()
            }
        }
        Task { @MainActor in
            let loaded = await Task.detached(priority: .utility) {
                PhotoExif.read(previewData: previewData,
                               originalURL: originalURL,
                               fallbackISO: fallbackISO)
            }.value
            guard photo.id == photoID else { return }
            exif = loaded
            if photo.iso == nil, let iso = loaded?.iso {
                photo.iso = iso
            }
        }
        if RawFormat.isRaw(extension: photo.format),
           let originalURL = photo.originalURL {
            Task { @MainActor in
                let probe = await Task.detached(priority: .utility) {
                    RawEngine.probe(url: originalURL)
                }.value
                guard photo.id == photoID else { return }
                rawDecodable = probe != nil
            }
        } else {
            rawDecodable = false
        }
        rerender()
    }

    private func stopRendering() {
        renderGeneration += 1
        renderTask?.cancel()
        renderWorkTask?.cancel()
        noiseWork?.cancel()
        noiseWork = nil
        livePassActive = false
    }

    // A single in-flight frame, then sample only the most recent settings.
    // Continuous events never cancel a frame for the same gesture.
    private func renderDrag() {
        guard !livePassActive, let data = previewSourceData ?? photo.previewData else { return }
        stopRendering()
        livePassActive = true
        let generation = renderGeneration
        let id = photo.id
        renderTask = Task { @MainActor in
            defer {
                if renderGeneration == generation { livePassActive = false }
            }
            if dragSource == nil {
                let source = await Task.detached(priority: .userInitiated) {
                    ThumbnailImageCache.decode(data: data, maxPixel: 384)?.cgImage
                }.value
                guard !Task.isCancelled, renderGeneration == generation, photo.id == id else { return }
                dragSource = source
            }
            guard let source = dragSource else { return }
            var lastRendered: EditSettings?
            while isSliderDragging && !Task.isCancelled && renderGeneration == generation && photo.id == id {
                if lastRendered == photo.edit {
                    try? await Task.sleep(nanoseconds: 12_000_000)
                    continue
                }
                let edit = photo.edit
                #if DEBUG
                if Self.recordingUITest {
                    diagLog.record("renderStart", Self.diagFields(edit))
                }
                #endif
                let pair = noisePreview
                let work = Task.detached(priority: .userInitiated) { () -> (UIImage?, HistogramData) in
                    if edit.aiNoiseEnabled, let pair, pair.edit == ImageEditor.NoisePreview.key(edit) {
                        return (pair.blend(edit.aiNoiseStrength, interactive: true), HistogramData())
                    }
                    let live = edit.aiNoiseEnabled ? AIDenoiseEngine.editWithoutTraditionalNoise(edit) : edit
                    guard !Task.isCancelled, let frame = ImageEditor.renderInteractive(source, edit: live)
                    else { return (nil, HistogramData()) }
                    return (frame, HistogramData())
                }
                renderWorkTask = work
                let result = await work.value
                guard !Task.isCancelled, generation == renderGeneration, photo.id == id,
                      isSliderDragging, let frame = result.0 else { return }
                rendered = frame // Refresh the histogram with the full render on release.
    #if DEBUG
                if Self.recordingUITest {
                    diagLog.record("renderDone", "\(Self.diagFields(edit)) size=\(Int(frame.size.width))x\(Int(frame.size.height))")
                    if let cg = frame.cgImage, let bytes = cg.dataProvider?.data {
                        let data = bytes as Data
                        let log = diagLog
                        Task.detached(priority: .utility) {
                            let hash = DiagFrameHash.sampledFNV(data)
                            await MainActor.run { log.record("frameHash", hash) }
                        }
                    }
                    if dragFrameCount < 2 { displayedEdit = edit }
                }
    #endif
                lastRendered = edit
            }
        }
    }

    #if DEBUG
    // Only the synthetic UI-test session can sample the visible photo.
    // Never save a window image. Compare a center crop after a display interval.
    private func captureLivePixels(gesture: UUID) {
        // A render may complete before SwiftUI presents it. Keep sampling
        // the visible surface until two different edits have appeared.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            guard gestureID == gesture, isSliderDragging, Self.recordingUITest else { return }
            let shown = displayedEdit
            let shownChanged = shown != nil && shown != lastLiveEdit
            let bytes = shownChanged ? visiblePhotoPixels() : nil
            let diff = (bytes != nil && liveSample != nil)
                ? DiagFrameHash.sampledDiffCount(bytes!, liveSample!) : -1
            diagLog.record("sample",
                "shownChanged=\(shownChanged) bytes=\(bytes?.count ?? -1) diff=\(diff) counter=\(dragFrameCount)")
            if let shown, shownChanged,
               let bytes, bytes != liveSample {
                liveSample = bytes
                lastLiveEdit = shown
                dragFrameCount += 1
                diagLog.record("counted", "counter=\(dragFrameCount)")
            }
            if dragFrameCount < 2 { captureLivePixels(gesture: gesture) }
        }
    }

    private func visiblePhotoPixels() -> Data? {
        guard Self.recordingUITest, photo.fileName.hasPrefix("SEED"),
              let window = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene }).compactMap({ $0.keyWindow }).first,
              !photoRect.isEmpty else { return nil }
        let rect = photoRect.insetBy(dx: photoRect.width * 0.15, dy: photoRect.height * 0.23)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: rect.size, format: format)
        var drawn = false
        let image = renderer.image { ctx in
            ctx.cgContext.translateBy(x: -rect.minX, y: -rect.minY)
            drawn = window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        guard drawn, let pixels = image.cgImage?.dataProvider?.data else { return nil }
        return pixels as Data
    }
    #endif

    private func rerender() {
        if isSliderDragging {
            renderDrag()
            return
        }
        stopRendering()
        let generation = renderGeneration
        let zoomed = zoomScale > 1.05
        guard let data = (zoomed ? photo.previewData : nil)
            ?? previewSourceData ?? photo.previewData else {
            rendered = nil
            histogram = HistogramData()
            return
        }
        let edit = photo.edit
        let name = photo.fileName
        if edit.aiNoiseEnabled {
            let key = ImageEditor.NoisePreview.key(edit)
            if noisePreview?.edit != key || noisePreview?.zoomed != zoomed { noisePreview = nil }
            noiseFailed = false
            renderTask = Task { @MainActor in
                guard generation == renderGeneration, !Task.isCancelled else { return }
                if noisePreview == nil {
                    let work = Task.detached(priority: .userInitiated) {
                        ImageEditor.prepareNoisePreview(data: data, edit: edit, zoomed: zoomed)
                    }
                    noiseWork = work
                    let prepared = await work.value
                    guard !Task.isCancelled, generation == renderGeneration else { return }
                    noiseWork = nil
                    noisePreview = prepared
                }
                guard let pair = noisePreview else {
                    noiseFailed = true
                    return
                }
                let work = Task.detached(priority: .userInitiated) { () -> (UIImage?, HistogramData) in
                    let frame = pair.blend(edit.aiNoiseStrength, interactive: false)
                    return (frame, frame.map { Self.histogram(from: $0) } ?? HistogramData())
                }
                renderWorkTask = work
                let result = await work.value
                guard !Task.isCancelled, generation == renderGeneration else { return }
                if let image = result.0 {
                    rendered = image
                    presentedRecipe = edit
                    histogram = result.1
                } else { noiseFailed = true }
            }
            return
        }
        noisePreview = nil
        noiseFailed = false
        if edit.isNeutral, original != nil, !zoomed {
            // وصفة محايدة: ناتج محرك التعديل هو الأصل نفسه
            // بايتًا ببايت (كل طبقاته محروسة بصفر/تعطيل)، فلا
            // رسم Core Image عند الفتح أصلًا؛ الهيستوغرام وحده
            // يُحسب في الخلفية من الأصل المعروض.
            if let original {
                rendered = original
            }
            renderTask = Task { @MainActor in
                let result = await Task.detached(priority: .utility) {
                    () -> HistogramData in
                    guard let image = UIImage(data: data) else {
                        return HistogramData()
                    }
                    return Self.histogram(from: image)
                }.value
                guard !Task.isCancelled,
                      generation == renderGeneration else { return }
                histogram = result
            }
            return
        }
        renderTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled, generation == renderGeneration
            else { return }
            let work = Task.detached(priority: .userInitiated) {
                () -> (UIImage?, HistogramData) in
                guard !Task.isCancelled else {
                    return (nil, HistogramData())
                }
                let image = ImageEditor.renderPreview(
                    data: data, edit: edit,
                    maxDimension: zoomed ? 3200 : 1600)
                let histogram = image.map { Self.histogram(from: $0) } ?? HistogramData()
                return (image, histogram)
            }
            renderWorkTask = work
            let result = await work.value
            guard !Task.isCancelled, generation == renderGeneration
            else { return }
            if let image = result.0 {
                rendered = image
                presentedRecipe = edit
                histogram = result.1
            } else {
                errorMessage = WaslaError.renderFailed(name: name)
                    .errorDescription
            }
        }
    }

    private func runAuto(look: LightingLook? = nil) {
        guard let data = previewSourceData ?? photo.previewData, !isSliderDragging else { return }
        autoTask?.cancel()
        let token = UUID()
        autoGeneration = token
        let id = photo.id
        let baseline = currentSnapshot
        let iso = photo.iso ?? exif?.iso
        isAnalyzing = true
        autoTask = Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) {
                AutoEnhance.recipe(data: data, iso: iso, current: baseline.edit, look: look)
            }.value
            guard !Task.isCancelled, autoGeneration == token, photo.id == id else { return }
            isAnalyzing = false
            guard currentSnapshot == baseline, !isSliderDragging else { return }
            guard let result else {
                errorMessage = appSettings.t("تعذّر تحليل الصورة، لم تتغير التعديلات.", "Analysis failed. Edits are unchanged.")
                return
            }
            performChange {
                photo.edit = result
                photo.appliedPresetName = look?.labels.0 ?? "أوتو"
            }
        }
    }

    // MARK: - الأقنعة المتعددة وقناع اللاعب القديم

    /// القناع المحدد حاليًا في القائمة إن وُجد.
    private var selectedMask: AdjustmentMask? {
        guard let selectedMaskID else { return nil }
        return photo.edit.masks.first { $0.id == selectedMaskID }
    }

    /// هل رسم الفرشاة باللمس مفعّل الآن على الصورة؟
    private var isBrushDrawingActive: Bool {
        tool == .masks && brushMode && selectedMask?.kind == .brush
    }

    /// قناع اللاعب القديم له قيم فعلية تستحق إبقاء لوحته —
    /// توافق الوصفات القديمة، لا يُفرض على وصفات جديدة.
    private var legacyMaskActive: Bool {
        photo.edit.maskEnabled || photo.edit.maskExposure != 0
            || photo.edit.maskShadows != 0
            || photo.edit.maskClarity != 0
            || photo.edit.maskBackgroundNoise > 0
    }

    /// لوحة الأقنعة: قائمة أقنعة متعددة (فرشاة تُرسم باللمس،
    /// خطي/شعاعي بمنزلقات موضع، شخص/خلفية بتقسيم Vision)،
    /// لكل قناع تفعيل وعكس وحذف وإعادة تسمية ومنزلقات تعديل،
    /// زائد قناع اللاعب القديم إن كان مفعّلًا في الوصفة،
    /// وقص ذكي، وسجل تاريخ التحرير الدائم ومسحه.
    private var maskPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("الأقنعة")
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let detected = maskPersonDetected {
                    Text(detected ? "لاعب مكتشف" : "لا لاعب مكتشف")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(detected
                                         ? Color.green
                                         : WaslaTheme.warning)
                        .lineLimit(1)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            panelTabBar(["الأقنعة", "التحكم", "قص وسجل"],
                        selection: $maskPanelTab)
            switch maskPanelTab {
            case 1:
                if let mask = selectedMask {
                    selectedMaskControls(mask)
                } else {
                    Text("لا قناع مختار بعد — أضف قناعًا من تبويب الأقنعة واختره.")
                        .font(.caption)
                        .foregroundStyle(WaslaTheme.textSecondary)
                }
            case 2:
                if legacyMaskActive {
                    legacyMaskSection
                    WaslaHairline()
                }
                Text("قص ذكي حول اللاعب")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 8) {
                    smartCropButton(title: "3:2", aspect: 3.0 / 2.0)
                    smartCropButton(title: "4:5", aspect: 4.0 / 5.0)
                    smartCropButton(title: "1:1", aspect: 1)
                    smartCropButton(title: "16:9", aspect: 16.0 / 9.0)
                }
                Text("يعتمد على مواضع الأشخاص والبروز؛ موضع الكرة يحتاج نموذجًا مدربًا غير موجود بعد.")
                    .font(.caption)
                    .foregroundStyle(WaslaTheme.textSecondary)
                WaslaHairline()
                historySection
            default:
                addMaskRow
                if photo.edit.masks.isEmpty {
                    Text("لا أقنعة بعد — أضف قناعًا وعدّل داخل منطقته فقط دون بقية الصورة.")
                        .font(.caption)
                        .foregroundStyle(WaslaTheme.textSecondary)
                } else {
                    let pageSize = 4
                    let pageCount = max(1, (photo.edit.masks.count
                                            + pageSize - 1) / pageSize)
                    let page = min(maskPage, pageCount - 1)
                    ForEach(Array(photo.edit.masks
                        .dropFirst(page * pageSize)
                        .prefix(pageSize))) { mask in
                        maskRow(mask)
                    }
                    pagerRow(page: $maskPage, pageCount: pageCount,
                             label: "صفحة الأقنعة")
                    if selectedMask != nil {
                        Button {
                            maskPanelTab = 1
                        } label: {
                            Label("تحكم بالقناع المختار",
                                  systemImage: "slider.horizontal.3")
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(WaslaTheme.accent)
                    }
                }
            }
        }
        .onAppear {
            detectMaskPerson()
            if selectedMaskID == nil {
                selectedMaskID = photo.edit.masks.first?.id
            }
        }
        .onChange(of: photo.id) { _, _ in
            maskPersonDetected = nil
            selectedMaskID = photo.edit.masks.first?.id
            brushMode = false
            detectMaskPerson()
        }
    }

    /// أزرار إضافة قناع جديد من كل نوع.
    private var addMaskRow: some View {
        HStack(spacing: 6) {
            ForEach(AdjustmentMaskKind.allCases, id: \.self) { kind in
                let personKind = kind == .person || kind == .background
                Button {
                    addMask(kind: kind)
                    maskPanelTab = 1
                    maskControlTab = kind == .brush ? 0 : 1
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: kind.icon)
                            .font(.system(size: 16, weight: .regular))
                        Text(kind.arabicLabel)
                            .font(.caption2)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(WaslaTheme.background,
                                in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(WaslaTheme.textPrimary)
                .opacity(personKind && maskPersonDetected == false
                         ? 0.35 : 1)
                .disabled(photo.edit.masks.count
                            >= AdjustmentMask.maxMasksPerPhoto
                          || (personKind
                              && maskPersonDetected == false))
                .accessibilityIdentifier(
                    "editor-mask-add-\(kind.rawValue)")
                .accessibilityLabel("إضافة قناع \(kind.arabicLabel)")
            }
        }
    }

    private func addMask(kind: AdjustmentMaskKind) {
        let mask = AdjustmentMask.make(kind: kind,
                                       existing: photo.edit.masks)
        performChange { photo.edit.masks.append(mask) }
        selectedMaskID = mask.id
        brushMode = kind == .brush
    }

    /// صف قناع في القائمة: اختيار، تفعيل/تعطيل، حذف.
    private func maskRow(_ mask: AdjustmentMask) -> some View {
        let isSelected = mask.id == selectedMaskID
        return HStack(spacing: 6) {
            Button {
                selectedMaskID = mask.id
                if mask.kind != .brush { brushMode = false }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: mask.kind.icon)
                        .font(.system(size: 15))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(mask.name)
                            .font(.subheadline)
                            .lineLimit(1)
                        Text(mask.kind.arabicLabel
                             + (mask.isInverted ? " — معكوس" : ""))
                            .font(.caption2)
                            .foregroundStyle(WaslaTheme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .frame(maxWidth: .infinity, minHeight: 48,
                       alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(mask.isEnabled
                             ? WaslaTheme.textPrimary
                             : WaslaTheme.textSecondary)
            .accessibilityLabel("اختيار \(mask.name)")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            Button {
                performChange {
                    if let index = photo.edit.masks.firstIndex(
                        where: { $0.id == mask.id }) {
                        photo.edit.masks[index].isEnabled.toggle()
                    }
                }
            } label: {
                Image(systemName: mask.isEnabled ? "eye" : "eye.slash")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(mask.isEnabled ? WaslaTheme.accent
                                            : WaslaTheme.textSecondary)
            .accessibilityLabel(mask.isEnabled
                                ? "تعطيل \(mask.name)"
                                : "تفعيل \(mask.name)")
            Button(role: .destructive) {
                deleteMask(mask)
            } label: {
                Image(systemName: "trash")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(WaslaTheme.danger)
            .accessibilityLabel("حذف \(mask.name)")
        }
        .padding(.horizontal, 8)
        .background(isSelected ? WaslaTheme.accentSoft
                               : WaslaTheme.background,
                    in: RoundedRectangle(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(isSelected ? WaslaTheme.accent
                                         : WaslaTheme.hairline,
                              lineWidth: 1))
    }

    private func deleteMask(_ mask: AdjustmentMask) {
        performChange {
            photo.edit.masks.removeAll { $0.id == mask.id }
        }
        if selectedMaskID == mask.id {
            selectedMaskID = photo.edit.masks.first?.id
            brushMode = false
        }
    }

    private func renameSelectedMask() {
        let name = renameMaskText.trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard !name.isEmpty, let id = selectedMaskID else { return }
        performChange {
            if let index = photo.edit.masks.firstIndex(
                where: { $0.id == id }) {
                photo.edit.masks[index].name = String(
                    name.prefix(AdjustmentMask.maxNameLength))
            }
        }
    }

    /// ربط منزلق بحقل قناع بعينه بمعرفه — آمن إن حُذف القناع
    /// أثناء السحب فلا يكتب في قناع آخر.
    private func maskBinding(
        _ id: UUID,
        _ keyPath: WritableKeyPath<AdjustmentMask, Double>)
        -> Binding<Double> {
        Binding(
            get: {
                photo.edit.masks.first { $0.id == id }?[keyPath: keyPath]
                    ?? 0
            },
            set: { value in
                if let index = photo.edit.masks.firstIndex(
                    where: { $0.id == id }) {
                    photo.edit.masks[index][keyPath: keyPath] = value
                }
            })
    }

    private func maskSliderRow(
        _ title: String, mask: AdjustmentMask,
        _ keyPath: WritableKeyPath<AdjustmentMask, Double>,
        _ range: ClosedRange<Double>,
        format: @escaping (Double) -> String) -> some View {
        PanelSliderRow(
            title: title,
            value: maskBinding(mask.id, keyPath),
            range: range,
            format: format,
            onEditingChanged: sliderEditingChanged)
    }

    /// منزلقات القناع المحدد: موضع/شكل حسب النوع ثم التعديلات.
    @ViewBuilder
    private func selectedMaskControls(
        _ mask: AdjustmentMask) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(mask.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    renameMaskText = mask.name
                    showRenameMask = true
                } label: {
                    Label("إعادة تسمية", systemImage: "pencil")
                        .font(.caption)
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(WaslaTheme.accent)
                .accessibilityIdentifier("editor-mask-rename")
            }
            HStack(spacing: 8) {
                Toggle(isOn: Binding(
                    get: { selectedMask?.isEnabled ?? false },
                    set: { value in
                        performChange {
                            if let index = photo.edit.masks.firstIndex(
                                where: { $0.id == mask.id }) {
                                photo.edit.masks[index].isEnabled = value
                            }
                        }
                    })) {
                    Text("مفعّل").font(.subheadline).lineLimit(1)
                }
                .tint(WaslaTheme.accent)
                .frame(minHeight: 44)
                Toggle(isOn: Binding(
                    get: { selectedMask?.isInverted ?? false },
                    set: { value in
                        performChange {
                            if let index = photo.edit.masks.firstIndex(
                                where: { $0.id == mask.id }) {
                                photo.edit.masks[index].isInverted = value
                            }
                        }
                    })) {
                    Text("عكس").font(.subheadline).lineLimit(1)
                }
                .tint(WaslaTheme.accent)
                .frame(minHeight: 44)
                .accessibilityIdentifier("editor-mask-invert")
            }
            panelTabBar(["الشكل", "التعديلات"],
                        selection: $maskControlTab)
            if maskControlTab == 0 {
            switch mask.kind {
            case .brush:
                brushControls(mask)
            case .linear:
                maskSliderRow("نعومة التدرج", mask: mask,
                              \.linearFeather, 0...1,
                              format: Self.percentText)
                maskSliderRow("بداية أفقية", mask: mask,
                              \.linearStart.x, 0...1,
                              format: Self.percentText)
                maskSliderRow("بداية عمودية", mask: mask,
                              \.linearStart.y, 0...1,
                              format: Self.percentText)
                maskSliderRow("نهاية أفقية", mask: mask,
                              \.linearEnd.x, 0...1,
                              format: Self.percentText)
                maskSliderRow("نهاية عمودية", mask: mask,
                              \.linearEnd.y, 0...1,
                              format: Self.percentText)
                Text("التعديل كامل عند البداية ويتلاشى حتى النهاية — الخط مرسوم على الصورة.")
                    .font(.caption2)
                    .foregroundStyle(WaslaTheme.textSecondary)
            case .radial:
                maskSliderRow("مركز أفقي", mask: mask,
                              \.radialCenter.x, 0...1,
                              format: Self.percentText)
                maskSliderRow("مركز عمودي", mask: mask,
                              \.radialCenter.y, 0...1,
                              format: Self.percentText)
                maskSliderRow("نصف قطر أفقي", mask: mask,
                              \.radialRadiusX, 0.02...1,
                              format: Self.percentText)
                maskSliderRow("نصف قطر عمودي", mask: mask,
                              \.radialRadiusY, 0.02...1,
                              format: Self.percentText)
                maskSliderRow("نعومة الحافة", mask: mask,
                              \.radialFeather, 0...1,
                              format: Self.percentText)
            case .person, .background:
                if maskPersonDetected == false {
                    Text("لم يكتشف Vision شخصًا في هذه الصورة، فهذا القناع بلا أثر حتى تختار صورة فيها لاعب واضح.")
                        .font(.caption)
                        .foregroundStyle(WaslaTheme.warning)
                } else {
                    Text(mask.kind == .person
                         ? "التعديل على الشخص المكتشف بتقسيم Vision على الجهاز."
                         : "التعديل على الخلفية حول الشخص المكتشف بتقسيم Vision على الجهاز.")
                        .font(.caption2)
                        .foregroundStyle(WaslaTheme.textSecondary)
                }
            }
            } else {
            Text("تعديلات القناع")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            maskSliderRow("التعريض", mask: mask,
                          \.adjustments.exposure, -2...2,
                          format: Self.exposureText)
            maskSliderRow("الظلال", mask: mask,
                          \.adjustments.shadows, -100...100,
                          format: Self.signedText)
            maskSliderRow("الوضوح", mask: mask,
                          \.adjustments.clarity, -100...100,
                          format: Self.signedText)
            maskSliderRow("التشبع", mask: mask,
                          \.adjustments.saturation, -100...100,
                          format: Self.signedText)
            maskSliderRow("تقليل النويز", mask: mask,
                          \.adjustments.noiseReduction, 0...100,
                          format: Self.plainText)
            }
        }
    }

    @ViewBuilder
    private func brushControls(_ mask: AdjustmentMask) -> some View {
        Toggle(isOn: $brushMode) {
            Text("الرسم باللمس على الصورة")
                .font(.subheadline)
                .lineLimit(1)
        }
        .tint(WaslaTheme.accent)
        .frame(minHeight: 44)
        .accessibilityIdentifier("editor-mask-brush-draw")
        maskSliderRow("حجم الفرشاة", mask: mask,
                      \.brushSize, 0.01...0.6,
                      format: Self.percentText)
        maskSliderRow("نعومة الحافة", mask: mask,
                      \.brushFeather, 0...1,
                      format: Self.percentText)
        HStack(spacing: 8) {
            Text(mask.brushStrokes.isEmpty
                 ? "لا ضربات بعد — فعّل الرسم ومرّر إصبعك على المنطقة"
                 : "ضربات مرسومة: \(mask.brushStrokes.count)")
                .font(.caption2)
                .foregroundStyle(WaslaTheme.textSecondary)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button(role: .destructive) {
                performChange {
                    if let index = photo.edit.masks.firstIndex(
                        where: { $0.id == mask.id }) {
                        photo.edit.masks[index].brushStrokes = []
                    }
                }
            } label: {
                Text("مسح الضربات")
                    .font(.caption)
                    .lineLimit(1)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(WaslaTheme.danger)
            .disabled(mask.brushStrokes.isEmpty)
            .opacity(mask.brushStrokes.isEmpty ? 0.35 : 1)
            .accessibilityIdentifier("editor-mask-brush-clear")
        }
    }

    private static func signedText(_ value: Double) -> String {
        let rounded = value.rounded()
        return String(format: "%+.0f", rounded == 0 ? 0 : rounded)
    }

    private static func plainText(_ value: Double) -> String {
        String(format: "%.0f", value.rounded())
    }

    private static func exposureText(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        return String(format: "%+.2f", rounded == 0 ? 0 : rounded)
    }

    private static func percentText(_ value: Double) -> String {
        String(format: "%.0f٪", (value * 100).rounded())
    }

    /// قسم قناع اللاعب القديم كما كان، لوصفات تحمله مفعّلًا.
    private var legacyMaskSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("قناع اللاعب القديم")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Toggle(isOn: Binding(
                get: { photo.edit.maskEnabled },
                set: { value in
                    performChange { photo.edit.maskEnabled = value }
                })) {
                Text("تفعيل القناع القديم")
                    .font(.subheadline)
                    .lineLimit(1)
            }
            .tint(WaslaTheme.accent)
            .disabled(maskPersonDetected != true)
            .accessibilityIdentifier("editor-mask-toggle")
            if maskPersonDetected == false {
                Text("لم يكتشف Vision شخصًا في هذه الصورة، فلا قناع يُطبق. جرّب صورة فيها لاعب واضح.")
                    .font(.caption)
                    .foregroundStyle(WaslaTheme.textSecondary)
            }
            HStack(spacing: 8) {
                maskModeButton(title: "إضافة — على اللاعب",
                               inverted: false)
                maskModeButton(title: "طرح — على الخلفية",
                               inverted: true)
            }
            .disabled(!photo.edit.maskEnabled)
            sliderRow("التعريض", \.maskExposure, -2...2,
                      format: .exposure)
            sliderRow("الظلال", \.maskShadows, -100...100,
                      format: .signed)
            sliderRow("الوضوح", \.maskClarity, -100...100,
                      format: .signed)
            sliderRow("نويز الخلفية", \.maskBackgroundNoise,
                      0...100, format: .plain)
        }
    }

    /// سجل تاريخ التحرير الدائم لهذه الصورة ومسحه بطلب صريح.
    private var historySection: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("تاريخ التحرير")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(history.isEmpty
                     ? "لا خطوات محفوظة — التراجع يبدأ من أول تعديل"
                     : "خطوات تراجع محفوظة مع الصورة: \(history.undoCount)")
                    .font(.caption2)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            Button(role: .destructive) {
                showClearHistory = true
            } label: {
                Text("مسح التاريخ")
                    .font(.subheadline)
                    .lineLimit(1)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(WaslaTheme.danger)
            .disabled(history.isEmpty)
            .opacity(history.isEmpty ? 0.35 : 1)
            .accessibilityIdentifier("editor-history-clear")
        }
    }

    // MARK: - رسم الفرشاة وتراكب القناع

    /// تراكب بصري للقناع المحدد فوق الصورة المعروضة: ضربات
    /// الفرشاة وخط التدرج وبيضاوي الشعاعي بإحداثيات العرض
    /// بعد القص والقلب والتدوير. شخص/خلفية بلا تراكب مرسوم
    /// حتى لا ندّعي حدودًا غير حدود Vision الفعلية.
    @ViewBuilder
    private func maskOverlay(rect: CGRect) -> some View {
        if let mask = selectedMask, mask.isEnabled {
            switch mask.kind {
            case .brush:
                ForEach(Array(mask.brushStrokes.enumerated()),
                        id: \.offset) { stroke in
                    if stroke.element.count == 1,
                       let only = stroke.element.first {
                        Circle()
                            .fill(WaslaTheme.accent.opacity(0.45))
                            .frame(
                                width: brushOverlayWidth(mask, rect),
                                height: brushOverlayWidth(mask, rect))
                            .position(maskDisplayPoint(only, rect: rect))
                    } else {
                        Path { path in
                            for (index, point)
                                in stroke.element.enumerated() {
                                let location = maskDisplayPoint(point, rect: rect)
                                if index == 0 {
                                    path.move(to: location)
                                } else {
                                    path.addLine(to: location)
                                }
                            }
                        }
                        .stroke(
                            WaslaTheme.accent.opacity(0.45),
                            style: StrokeStyle(
                                lineWidth: brushOverlayWidth(mask, rect),
                                lineCap: .round, lineJoin: .round))
                    }
                }
            case .linear:
                let start = maskDisplayPoint(mask.linearStart, rect: rect)
                let end = maskDisplayPoint(mask.linearEnd, rect: rect)
                Path { path in
                    path.move(to: start)
                    path.addLine(to: end)
                }
                .stroke(Color.white.opacity(0.8), lineWidth: 2)
                Circle().fill(WaslaTheme.accent)
                    .frame(width: 14, height: 14)
                    .position(start)
                Circle().fill(Color.white)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().strokeBorder(
                        Color.black.opacity(0.5), lineWidth: 1))
                    .position(end)
            case .radial:
                let center = maskDisplayPoint(mask.radialCenter, rect: rect)
                let edgeX = maskDisplayPoint(MaskPoint(
                    x: mask.radialCenter.x + mask.radialRadiusX,
                    y: mask.radialCenter.y), rect: rect)
                let edgeY = maskDisplayPoint(MaskPoint(
                    x: mask.radialCenter.x,
                    y: mask.radialCenter.y + mask.radialRadiusY),
                    rect: rect)
                Ellipse()
                    .stroke(Color.white.opacity(0.8), lineWidth: 2)
                    .frame(width: abs(edgeX.x - center.x) * 2,
                           height: abs(edgeY.y - center.y) * 2)
                    .position(center)
                Circle().fill(WaslaTheme.accent)
                    .frame(width: 12, height: 12)
                    .position(center)
            case .person, .background:
                EmptyView()
            }
        }
    }

    /// نقطة قناع إلى موضعها على الصورة المعروضة داخل rect.
    private func maskDisplayPoint(_ point: MaskPoint,
                                  rect: CGRect) -> CGPoint {
        let displayed = MaskGeometry.displayedPoint(
            fromMask: point, crop: photo.edit.crop)
        return CGPoint(
            x: rect.minX + CGFloat(displayed.x) * rect.width,
            y: rect.minY + CGFloat(displayed.y) * rect.height)
    }

    private func brushOverlayWidth(_ mask: AdjustmentMask,
                                   _ rect: CGRect) -> CGFloat {
        max(2, CGFloat(mask.brushSize)
            * min(rect.width, rect.height))
    }

    /// نقطة لمس أثناء رسم الفرشاة: تُعكس عن التكبير ثم عن
    /// القص/القلب/التدوير إلى إطار القناع، وتُضاف لضربة
    /// الحالية بتخفيف نقاط يحفظ شكلها بلا تضخم الوصفة.
    private func drawBrushPoint(location: CGPoint, rect: CGRect,
                                area: CGSize) {
        guard let mask = selectedMask, mask.kind == .brush,
              rect.width > 0, rect.height > 0 else { return }
        let center = CGPoint(x: area.width / 2, y: area.height / 2)
        let unzoomed = CGPoint(
            x: center.x + (location.x - center.x
                           - zoomOffset.width) / max(zoomScale, 1),
            y: center.y + (location.y - center.y
                           - zoomOffset.height) / max(zoomScale, 1))
        let displayed = MaskPoint(
            x: Double((unzoomed.x - rect.minX) / rect.width),
            y: Double((unzoomed.y - rect.minY) / rect.height))
        guard displayed.x >= -0.05, displayed.x <= 1.05,
              displayed.y >= -0.05, displayed.y <= 1.05 else { return }
        let point = MaskGeometry.maskPoint(fromDisplayed: displayed,
                                           crop: photo.edit.crop)
        guard let index = photo.edit.masks.firstIndex(
            where: { $0.id == mask.id }) else { return }
        if !brushStrokeActive {
            brushStrokeActive = true
            dragStart = currentSnapshot
            photo.edit.masks[index].brushStrokes.append([point])
            return
        }
        guard photo.edit.masks[index].brushPointCount
                < AdjustmentMask.maxBrushPointsPerMask,
              let last = photo.edit.masks[index].brushStrokes
                .last?.last
        else { return }
        let minDistance = max(0.002, mask.brushSize / 8)
        let dx = point.x - last.x
        let dy = point.y - last.y
        guard dx * dx + dy * dy >= minDistance * minDistance
        else { return }
        photo.edit.masks[index].brushStrokes[
            photo.edit.masks[index].brushStrokes.count - 1].append(point)
    }

    /// نهاية ضربة فرشاة: تدخل مكدس التراجع والتاريخ الدائم.
    private func finishBrushStroke() {
        brushStrokeActive = false
        if let start = dragStart {
            history.record(before: start, current: currentSnapshot)
            dragStart = nil
            persistHistory()
        }
        rerender()
    }
    private func maskModeButton(title: String,
                                inverted: Bool) -> some View {
        let isSelected = photo.edit.maskInverted == inverted
        return Button {
            performChange { photo.edit.maskInverted = inverted }
        } label: {
            Text(title)
                .font(.subheadline.weight(isSelected
                                          ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(isSelected ? WaslaTheme.accent
                                       : WaslaTheme.background,
                            in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? .white
                                    : WaslaTheme.textPrimary)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func smartCropButton(title: String,
                                 aspect: Double) -> some View {
        Button {
            runSmartCrop(aspect: aspect)
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(WaslaTheme.background,
                            in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(maskPersonDetected != true)
        .accessibilityLabel("قص ذكي بنسبة \(title) حول اللاعب")
    }

    private func detectMaskPerson() {
        guard let data = photo.previewData else {
            maskPersonDetected = false
            return
        }
        let photoID = photo.id
        Task { @MainActor in
            let detected = await Task.detached(
                priority: .userInitiated) {
                PersonMaskEngine.detectsPerson(data: data)
            }.value
            guard photo.id == photoID else { return }
            maskPersonDetected = detected
            if !detected, photo.edit.maskEnabled {
                photo.edit.maskEnabled = false
            }
        }
    }

    private func runSmartCrop(aspect: Double) {
        guard let data = photo.previewData else { return }
        let iso = photo.iso
        let imageAspect = imageAspect
        Task { @MainActor in
            let crop = await Task.detached(
                priority: .userInitiated) { () -> CropSettings? in
                guard let analysis = VisionSmartAnalyzer.analyze(
                    data: data, iso: iso) else { return nil }
                return SmartSortLogic.smartCrop(
                    subjects: analysis.personBoxes, aspect: aspect,
                    imageAspect: imageAspect)
            }.value
            guard let crop else {
                errorMessage = "تعذر القص الذكي: لا موضوع واضح في الصورة."
                return
            }
            performChange { photo.edit.crop = crop }
            tool = .crop
        }
    }
}

/// شريط مصغرات المحرر كمكوّن مستقل: موضع تمريره حالة داخلية
/// فلا يعيد تمريره تقييم جسم المحرر كله، ولا يعيد تقييم المحرر
/// بناء خلاياه إلا عند تغير الصور أو الحالية فعلًا.
///
/// الموضع معلن لا إلزامي: كان الشريط يستدعي
/// ‎proxy.scrollTo(currentID, anchor: .center)‎ عند الظهور وعند
/// كل تبديل، على ‎LazyHStack‎ أعرض من الشاشة (18 مصغرة فأكثر).
/// التمرير الإلزامي لقائمة كسولة يتطلب تحقيق خلايا خارج الشاشة
/// وإعادة تقدير عرض المحتوى، فيتحرك موضع الهدف فيُعاد التمرير
/// والتخطيط بلا نهاية على الخيط الرئيسي — تعليق فتح المحرر في
/// اختبارات الواجهة (لا خمول أبدًا) رغم أن كل عمل البيانات
/// والرسم خلفي أو محايد. تأجيل الاستدعاء لم يغيّر شيئًا لأن
/// العلة في آلية التمرير نفسها لا توقيتها. البديل المعلن
/// ‎scrollPosition(id:anchor:)‎ مع ‎scrollTargetLayout‎ يديره
/// النظام بهندسة أهداف معروفة: يبدأ الشريط متمركزًا على الصورة
/// الحالية، ويتبعها عند التبديل، وتمرّير المستخدم اليدوي يحدّث
/// الموضع دون أي كتابة راجعة إلى حالة المحرر فلا حلقة.
private struct EditorFilmstripBar: View {
    let items: [EditorFilmstripItem]
    let currentID: UUID
    let thumbSize: CGFloat
    let isSwitching: Bool
    let onSelect: (EditorFilmstripItem) -> Void

    init(items: [EditorFilmstripItem], currentID: UUID,
         thumbSize: CGFloat, isSwitching: Bool,
         onSelect: @escaping (EditorFilmstripItem) -> Void) {
        self.items = items
        self.currentID = currentID
        self.thumbSize = thumbSize
        self.isSwitching = isSwitching
        self.onSelect = onSelect
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 6) {
                ForEach(items) { item in
                    cell(item)
                }
            }
        }
        .contentMargins(.horizontal, 10, for: .scrollContent)
        .contentMargins(.vertical, 8, for: .scrollContent)
        .background(WaslaTheme.background)
        .accessibilityIdentifier("editor-filmstrip")
        .frame(height: thumbSize + 16)
    }

    private func cell(_ item: EditorFilmstripItem) -> some View {
        let isCurrent = item.id == currentID
        return Button {
            onSelect(item)
        } label: {
            ZStack {
                WaslaTheme.panelElevated
                if let data = item.thumbnailData,
                   let image = ThumbnailImageCache.image(
                       id: item.id, data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 16, weight: .light))
                        .foregroundStyle(WaslaTheme.textSecondary)
                }
            }
            .frame(width: thumbSize * 1.2, height: thumbSize)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isCurrent ? WaslaTheme.accent
                                            : WaslaTheme.hairline,
                                  lineWidth: isCurrent ? 2.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isSwitching)
        .accessibilityLabel(item.fileName
                            + (isCurrent ? " — الصورة الحالية" : ""))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// منزلق المرجع: مسار رفيع (مدرّج لوني اختياري للحرارة/الصبغة،
/// أزرق→أصفر وأخضر→بنفسجي من اليسار لليمين كما المرجع) ومقبض
/// أبيض وعلامة مركز للقيم ثنائية الاتجاه. اتجاه المسار يسار→يمين
/// دائمًا كما في المرجع رغم واجهة RTL، والأسماء والقيم حوله RTL.
struct EditorSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var gradient: [Color]? = nil
    var accessibilityLabel: String
    var accessibilityValue: String
    var onEditingChanged: (Bool) -> Void

    // UISlider مباشرة عبر UIViewRepresentable: أربع محاولات
    // بإيماءات SwiftUI (مخصص، أولوية قصوى، Slider نظامي،
    // متزامن) وبعد إلغاء تمرير اللوحة بقيت القيمة +0.00
    // بسحب فعلي على الجهاز والمحاكي، فلا تحكيم إيماءات
    // SwiftUI حول المنزلق بعد اليوم — تتبّع لمس UIKit
    // نفسه يحرّك المقبض ويبلّغ كل قيمة. التدرج اللوني
    // يبقى خلف المسار للحرارة/الصبغة.
    var body: some View {
        ZStack {
            GeometryReader { proxy in
                let width = max(0, proxy.size.width - 16)
                let span = max(0.0001, range.upperBound - range.lowerBound)
                let current = width * CGFloat(min(1, max(0, (value - range.lowerBound) / span)))
                let zero = width * CGFloat(min(1, max(0, -range.lowerBound / span)))
                ZStack(alignment: .leading) {
                    if let gradient {
                        Capsule().fill(LinearGradient(colors: gradient, startPoint: .leading, endPoint: .trailing))
                            .frame(height: 3)
                    } else {
                        Capsule().fill(WaslaTheme.textSecondary.opacity(0.40)).frame(height: 3)
                        Capsule().fill(WaslaTheme.accent).frame(width: abs(current - zero), height: 3)
                            .offset(x: min(current, zero))
                    }
                    if zero > 0 && zero < width {
                        Rectangle().fill(WaslaTheme.textSecondary).frame(width: 1, height: 9).offset(x: zero)
                    }
                }
                .frame(width: width, height: 44)
                .padding(.horizontal, 8)
            }
            .allowsHitTesting(false)
            NativeEditorSlider(
                value: $value,
                range: range,
                accessibilityLabel: accessibilityLabel,
                accessibilityValue: accessibilityValue,
                onEditingChanged: onEditingChanged)
                // ارتفاع المسار نفسه 44 قسرًا: بلا هذا يتمدد
                // عنصر UIKit عموديًا داخل اللوحة (قيس إطاره
                // 89) فيصير منتصف إطاره فوق المسار، ولمس
                // المنتصف لا يحرّك شيئًا على الجهاز والاختبار.
                .frame(height: 44)
        }
        .frame(height: 44)
        .environment(\.layoutDirection, .leftToRight)
    }
}

/// مغلّف UISlider: قيمة ومدى واتجاه يسار→يمين قسرًا،
/// وبداية/نهاية تحرير من أحداث اللمس نفسها للتراجع.
private struct NativeEditorSlider: UIViewRepresentable {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let accessibilityLabel: String
    let accessibilityValue: String
    let onEditingChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    /// الحجم المقترح للمسار فقط: عرض كامل وارتفاع 44،
    /// فلا يتمدد العنصر ليملأ فراغ اللوحة عموديًا.
    func sizeThatFits(_ proposal: ProposedViewSize,
                      uiView: FullAreaSlider,
                      context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 320, height: 44)
    }

    func makeUIView(context: Context) -> FullAreaSlider {
        let slider = FullAreaSlider()
        slider.semanticContentAttribute = .forceLeftToRight
        slider.minimumTrackTintColor = .clear
        slider.maximumTrackTintColor = .clear
        slider.isContinuous = true
        let thumb = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { _ in
            UIColor.white.setFill()
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: 16, height: 16)).fill()
        }.withRenderingMode(.alwaysOriginal)
        slider.setThumbImage(thumb, for: .normal)
        slider.setThumbImage(thumb, for: .highlighted)
        slider.accessibilityIdentifier = "editor-slider"
        slider.addTarget(context.coordinator,
                         action: #selector(Coordinator.valueChanged(_:)),
                         for: .valueChanged)
        slider.trackingBegan = { [weak coordinator = context.coordinator] control in
            coordinator?.editingBegan(control)
        }
        slider.addTarget(context.coordinator,
                         action: #selector(Coordinator.editingEnded(_:)),
                         for: [.touchUpInside, .touchUpOutside,
                               .touchCancel])
        return slider
    }

    func updateUIView(_ slider: FullAreaSlider, context: Context) {
        context.coordinator.parent = self
        slider.minimumValue = Float(range.lowerBound)
        slider.maximumValue = Float(range.upperBound)
        // أثناء التتبّع لا ندهس موضع المقبض بقيمة الواجهة:
        // المقبض مصدر الحقيقة حتى الإفلات.
        if !slider.isTracking {
            slider.value = Float(value)
        }
        slider.accessibilityLabel = accessibilityLabel
        slider.accessibilityValue = accessibilityValue
    }

    final class Coordinator: NSObject {
        var parent: NativeEditorSlider

        init(parent: NativeEditorSlider) {
            self.parent = parent
        }

        @objc func valueChanged(_ slider: UISlider) {
            parent.value = Double(slider.value)
        }

        @objc func editingBegan(_ slider: UISlider) {
            parent.onEditingChanged(true)
        }

        @objc func editingEnded(_ slider: UISlider) {
            parent.value = Double(slider.value)
            parent.onEditingChanged(false)
        }
    }
}

/// منزلق بمنطقة لمس كاملة: لمس أي نقطة في صف المسار
/// (ارتفاعه 44) يضع المقبض عندها ويتتبّع السحب، لا
/// المقبض وحده كما افتراضي UISlider. المسار متمركز
/// عموديًا في الإطار دائمًا فيطابق التدرج خلفه ومنتصف
/// عنصر إمكانية الوصول.
private final class FullAreaSlider: UISlider {
    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: 44)
    }

    override func trackRect(forBounds bounds: CGRect) -> CGRect {
        CGRect(x: bounds.minX, y: bounds.midY - 1.5, width: bounds.width, height: 3)
    }

    override func point(inside point: CGPoint,
                        with event: UIEvent?) -> Bool {
        bounds.contains(point)
    }

    private func updateValue(for touch: UITouch) {
        let track = trackRect(forBounds: bounds)
        let thumbWidth = thumbRect(forBounds: bounds,
                                   trackRect: track,
                                   value: value).width
        let minX = track.minX + thumbWidth / 2
        let maxX = track.maxX - thumbWidth / 2
        guard maxX > minX else { return }
        let x = min(max(touch.location(in: self).x, minX), maxX)
        let ratio = Float((x - minX) / (maxX - minX))
        let newValue = minimumValue
            + ratio * (maximumValue - minimumValue)
        if newValue != value {
            value = newValue
            sendActions(for: .valueChanged)
        }
    }

    var trackingBegan: ((UISlider) -> Void)?

    override func beginTracking(_ touch: UITouch,
                                with event: UIEvent?) -> Bool {
        // Capture the undo snapshot before a tap moves the thumb.
        trackingBegan?(self)
        updateValue(for: touch)
        return true
    }

    override func continueTracking(_ touch: UITouch,
                                   with event: UIEvent?) -> Bool {
        updateValue(for: touch)
        return true
    }
}

/// معاينة 100% (المرحلة 05): قصّة مركزية ببكسلات أصلية من
/// RAW نفسه إن فكّه النظام، وإلا من المعاينة المدمجة موسومة
/// بذلك. قبل/بعد بتبديل فوري لفحص أثر النويز على التفاصيل.
struct PixelPreviewView: View {
    let photo: PhotoItem
    let rawDecodable: Bool?

    @Environment(\.dismiss) private var dismiss
    @State private var afterImage: UIImage?
    @State private var beforeImage: UIImage?
    @State private var sourceLabel = "جارٍ تجهيز القصّة…"
    @State private var showBefore = false
    @State private var failed = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("معاينة 100%")
                        .font(.headline)
                        .lineLimit(1)
                    Text(sourceLabel)
                        .font(.caption2)
                        .foregroundStyle(WaslaTheme.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                Button(showBefore ? "بعد" : "قبل") {
                    showBefore.toggle()
                }
                .font(.subheadline.weight(.semibold))
                .frame(minWidth: 56, minHeight: 44)
                .disabled(beforeImage == nil)
                .accessibilityIdentifier("pixel-before-after")
                Button("تم") { dismiss() }
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 48, minHeight: 44)
                    .accessibilityIdentifier("pixel-close")
            }
            .padding(.horizontal, 14)
            .background(WaslaTheme.panel)
            WaslaHairline()
            Group {
                if let image = showBefore ? beforeImage : afterImage {
                    ScrollView([.horizontal, .vertical],
                               showsIndicators: true) {
                        Image(uiImage: image)
                            .resizable()
                            .frame(width: image.size.width,
                                   height: image.size.height)
                    }
                    .background(Color.black)
                } else if failed {
                    VStack(spacing: 10) {
                        Image(systemName: "photo.badge.exclamationmark")
                            .font(.system(size: 34, weight: .light))
                        Text(WaslaError.noPreview(name: photo.fileName)
                            .errorDescription ?? "")
                            .font(.caption)
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
                    .padding(24)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.black)
                }
            }
        }
        .waslaScreen()
        .onAppear { load() }
    }

    private func load() {
        let item = photo
        let decodable = rawDecodable
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) {
                () -> (after: UIImage?, before: UIImage?, label: String) in
                let cropSize = CGSize(width: 1400, height: 1000)
                if RawFormat.isRaw(extension: item.format),
                   decodable == true, let url = item.originalURL,
                   let after = try? RawEngine.render(
                       url: url, edit: item.edit, centerCropSize: cropSize),
                   let before = try? RawEngine.render(
                       url: url, edit: EditSettings(),
                       centerCropSize: cropSize) {
                    let label = "قصّة \(after.cgImage.width)×\(after.cgImage.height)"
                        + " من RAW الأصلي — بكسلات أصلية"
                    return (UIImage(cgImage: after.cgImage),
                            UIImage(cgImage: before.cgImage), label)
                }
                guard let data = item.previewData,
                      let afterFull = ImageEditor.render(
                          data: data, edit: item.edit),
                      let beforeFull = ImageEditor.render(
                          data: data, edit: EditSettings())
                else { return (nil, nil, "") }
                let label = RawFormat.isRaw(extension: item.format)
                    ? "قصّة من معاينة JPEG المدمجة — النظام لا يفك هذا RAW"
                    : "قصّة بكسلات أصلية من الملف"
                return (Self.centerCrop(afterFull, size: cropSize),
                        Self.centerCrop(beforeFull, size: cropSize), label)
            }.value
            afterImage = result.after
            beforeImage = result.before
            failed = result.after == nil
            sourceLabel = result.label.isEmpty
                ? (WaslaError.noPreview(name: photo.fileName)
                    .errorDescription ?? "")
                : result.label
        }
    }

    private nonisolated static func centerCrop(_ image: UIImage,
                                               size: CGSize) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let width = min(size.width, CGFloat(cgImage.width))
        let height = min(size.height, CGFloat(cgImage.height))
        let rect = CGRect(x: (CGFloat(cgImage.width) - width) / 2,
                          y: (CGFloat(cgImage.height) - height) / 2,
                          width: width, height: height)
        guard let cropped = cgImage.cropping(to: rect) else { return nil }
        return UIImage(cgImage: cropped)
    }
}
