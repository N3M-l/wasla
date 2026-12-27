import SwiftUI

/// عنصر فرز ذكي: صورة جلسة ببياناتها الخفيفة فقط.
struct SmartSortItem: Identifiable, Sendable {
    let id: UUID
    let fileName: String
    let iso: Int?
    let captureDate: Date?
    let thumbnailData: Data?
    let savedAnalysis: SmartAnalysis?
}

/// شاشة الفرز الذكي (المرحلة 07) بمرجع المحرر: تحليل محلي
/// لكل صورة، نتائج بثقة ظاهرة، مراجعة قبل أي تطبيق، ولا حذف
/// ولا رفض تلقائي أبدًا — الترشيح والتحديد والأوتو باختيار
/// المصور فقط. الكرة لا تُكتشف بنموذج نظامي موثوق بعد،
/// والقص الذكي يعتمد على الأشخاص والبروز.
struct SmartSortView: View {
    let items: [SmartSortItem]
    /// تحميل معاينة صورة للتحليل (كاش قرص أو استخراج).
    let loadPreview: @Sendable (UUID) async -> Data?
    /// حفظ تحليل في سجل الصورة.
    let onSaveAnalysis: (UUID, SmartAnalysis) -> Void
    /// تطبيق أوتو مراجَع على صور مختارة صراحة.
    let onApplyAuto: ([(UUID, EditSettings)]) -> Void
    /// تحديد أفضل اللقطات المرشحة في شبكة المكتبة.
    let onSelectBest: ([UUID]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var analyses: [UUID: SmartAnalysis] = [:]
    @State private var isAnalyzing = false
    @State private var progressText = ""
    @State private var analysisTask: Task<Void, Never>?
    @State private var autoSelection: Set<UUID> = []
    @State private var statusText: String?

    private var analyzedItems: [(item: SmartSortItem,
                                 analysis: SmartAnalysis)] {
        items.compactMap { item in
            analyses[item.id].map { (item, $0) }
        }
    }

    private var bestIDs: [UUID] {
        var ids: [UUID] = []
        for group in burstGroups {
            if let best = SmartSortLogic.bestInGroup(
                group, quality: { $0.analysis.qualityScore }) {
                ids.append(best.best.item.id)
            }
        }
        // بلا دفعات: أعلى ثلاث درجات جودة ترشيحًا صريحًا
        if ids.isEmpty {
            ids = analyzedItems
                .sorted { $0.analysis.qualityScore
                          > $1.analysis.qualityScore }
                .prefix(3).map { $0.item.id }
        }
        return ids
    }

    private var burstGroups: [[(item: SmartSortItem,
                                analysis: SmartAnalysis)]] {
        SmartSortLogic.burstGroups(
            analyzedItems, captureDate: { $0.item.captureDate })
    }

    private var similarGroups: [[(item: SmartSortItem,
                                  analysis: SmartAnalysis)]] {
        SmartSortLogic.similarityGroups(
            analyzedItems, hash: { $0.analysis.perceptualHash })
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            WaslaHairline()
            if analyzedItems.isEmpty && !isAnalyzing {
                emptyState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        summaryStrip
                        if !bestIDs.isEmpty {
                            sectionTitle("أفضل اللقطات المرشحة",
                                         icon: "star")
                            ForEach(bestIDs, id: \.self) { id in
                                if let entry = analyzedItems
                                    .first(where: { $0.item.id == id }) {
                                    row(entry, badge: "مرشحة")
                                }
                            }
                        }
                        findingsSection(
                            title: "مهزوزة أو ضعيفة التركيز",
                            icon: "camera.metering.unknown",
                            kind: .blurry)
                        findingsSection(title: "عيون مغلقة محتملة",
                                        icon: "eye.slash",
                                        kind: .closedEyes)
                        findingsSection(title: "مظلمة أو إضاءة قوية",
                                        icon: "sun.max",
                                        kinds: [.dark, .bright,
                                                .clippedHighlights,
                                                .clippedShadows])
                        if !similarGroups.isEmpty {
                            sectionTitle("مكررة أو متشابهة",
                                         icon: "square.on.square")
                            ForEach(Array(similarGroups.enumerated()),
                                    id: \.offset) { _, group in
                                groupBlock(group)
                            }
                        }
                        if !burstGroups.isEmpty {
                            sectionTitle("دفعات متتالية",
                                         icon: "bolt")
                            ForEach(Array(burstGroups.enumerated()),
                                    id: \.offset) { _, group in
                                groupBlock(group)
                            }
                        }
                        sectionTitle("كل الصور المحللة",
                                     icon: "photo.stack")
                        ForEach(analyzedItems
                            .sorted { $0.analysis.qualityScore
                                      > $1.analysis.qualityScore },
                                id: \.item.id) { entry in
                            row(entry, badge: nil)
                        }
                        limitsNote
                    }
                    .padding(16)
                }
            }
            WaslaHairline()
            footer
        }
        .waslaScreen()
        .onAppear {
            for item in items {
                if let saved = item.savedAnalysis {
                    analyses[item.id] = saved
                }
            }
        }
        .onDisappear { analysisTask?.cancel() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("فرز ذكي")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(isAnalyzing ? progressText
                     : "\(analyzedItems.count) من \(items.count) محللة — على الجهاز فقط")
                    .font(.caption2)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if isAnalyzing {
                ProgressView().controlSize(.small)
                Button("إلغاء", role: .destructive) {
                    analysisTask?.cancel()
                    isAnalyzing = false
                }
                .font(.subheadline)
                .frame(minWidth: 44, minHeight: 44)
            } else {
                Button {
                    runAnalysis()
                } label: {
                    Label(analyzedItems.isEmpty ? "حلّل الكل"
                          : "إعادة التحليل",
                          systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(WaslaTheme.accent)
                .disabled(items.isEmpty)
                .accessibilityIdentifier("smart-analyze-all")
            }
            WaslaIconButton(icon: "xmark", label: "إغلاق") {
                dismiss()
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
        .background(WaslaTheme.panel)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(WaslaTheme.textSecondary)
            Text("حلّل صور الجلسة على الجهاز")
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
            Text("إضاءة ولون وحدة وتشابه ودفعات وعيون مغلقة، بنتائج وثقة ظاهرة للمراجعة. لا حذف ولا رفض تلقائي أبدًا.")
                .font(.caption)
                .foregroundStyle(WaslaTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var summaryStrip: some View {
        HStack(spacing: 14) {
            summaryValue("\(analyzedItems.count)", "محللة")
            summaryValue("\(bestIDs.count)", "مرشحة")
            summaryValue(
                "\(analyzedItems.filter { $0.analysis.isBlurry }.count)",
                "مهزوزة")
            summaryValue("\(similarGroups.count)", "مجموعات تشابه")
            Spacer(minLength: 4)
        }
    }

    private func summaryValue(_ value: String,
                              _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.headline.monospacedDigit())
                .lineLimit(1)
            Text(label)
                .font(.caption2)
                .foregroundStyle(WaslaTheme.textSecondary)
                .lineLimit(1)
        }
    }

    private func sectionTitle(_ title: String,
                              icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.headline)
            .lineLimit(1)
    }

    @ViewBuilder
    private func findingsSection(title: String, icon: String,
                                 kind: SmartFindingKind) -> some View {
        findingsSection(title: title, icon: icon, kinds: [kind])
    }

    @ViewBuilder
    private func findingsSection(title: String, icon: String,
                                 kinds: [SmartFindingKind]) -> some View {
        let entries = analyzedItems.filter { entry in
            entry.analysis.findings.contains { kinds.contains($0.kind) }
        }
        if !entries.isEmpty {
            sectionTitle(title, icon: icon)
            ForEach(entries, id: \.item.id) { entry in
                row(entry, badge: nil)
            }
        }
    }

    private func groupBlock(
        _ group: [(item: SmartSortItem, analysis: SmartAnalysis)]
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(group, id: \.item.id) { entry in
                row(entry,
                    badge: bestIDs.contains(entry.item.id)
                        ? "الأفضل" : nil)
            }
        }
        .padding(10)
        .background(WaslaTheme.panel,
                    in: RoundedRectangle(cornerRadius: 10))
    }

    private func row(
        _ entry: (item: SmartSortItem, analysis: SmartAnalysis),
        badge: String?
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            thumbnail(entry.item)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.item.fileName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(WaslaTheme.accent,
                                        in: Capsule())
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text("جودة \(Int(entry.analysis.qualityScore.rounded()))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(WaslaTheme.textSecondary)
                        .lineLimit(1)
                }
                ForEach(entry.analysis.findings) { finding in
                    Text("\(finding.kind.rawValue) — ثقة \(Int((finding.confidence * 100).rounded()))٪")
                        .font(.caption)
                        .foregroundStyle(WaslaTheme.warning)
                        .lineLimit(1)
                }
                Text("أوتو مقترح بثقة \(Int((entry.analysis.autoConfidence * 100).rounded()))٪ — لا يُطبق إلا باختيارك")
                    .font(.caption)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(1)
                Button {
                    if autoSelection.contains(entry.item.id) {
                        autoSelection.remove(entry.item.id)
                    } else {
                        autoSelection.insert(entry.item.id)
                    }
                } label: {
                    Label(autoSelection.contains(entry.item.id)
                          ? "أوتو مختار للتطبيق" : "اختر الأوتو",
                          systemImage: autoSelection
                            .contains(entry.item.id)
                            ? "checkmark.circle.fill" : "circle")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(autoSelection.contains(entry.item.id)
                                 ? WaslaTheme.accent
                                 : WaslaTheme.textSecondary)
                .accessibilityLabel(
                    "اختيار أوتو \(entry.item.fileName) للتطبيق")
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func thumbnail(_ item: SmartSortItem) -> some View {
        if let data = item.thumbnailData, let ui = UIImage(data: data) {
            Image(uiImage: ui)
                .resizable()
                .scaledToFill()
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        } else {
            RoundedRectangle(cornerRadius: 6)
                .fill(WaslaTheme.panelElevated)
                .frame(width: 56, height: 56)
                .overlay {
                    Image(systemName: "photo")
                        .foregroundStyle(WaslaTheme.textSecondary)
                }
        }
    }

    private var limitsNote: some View {
        Text("حدود صريحة: التحليل على المعاينة المدمجة لا RAW الكامل، وحدة ISO العالي تتأثر بالنويز، وموضع الكرة يحتاج نموذجًا مدربًا غير موجود بعد — القص الذكي يعتمد على الأشخاص والبروز. كل نتيجة ترشيح للمراجعة، ولا شيء يُحذف أو يُرفض تلقائيًا.")
            .font(.caption)
            .foregroundStyle(WaslaTheme.textSecondary)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            if let statusText {
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
            }
            HStack(spacing: 10) {
                Button {
                    onSelectBest(bestIDs)
                    statusText = "حُددت \(bestIDs.count) لقطة مرشحة في المكتبة"
                } label: {
                    Label("تحديد المرشحة", systemImage: "star")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(bestIDs.isEmpty)
                .accessibilityIdentifier("smart-select-best")
                Spacer(minLength: 4)
                Button {
                    let chosen = analyzedItems
                        .filter { autoSelection.contains($0.item.id) }
                        .map { ($0.item.id, $0.analysis.suggestedEdit) }
                    onApplyAuto(chosen)
                    statusText = "طُبق الأوتو المراجَع على \(chosen.count) صورة"
                    autoSelection = []
                } label: {
                    Label("تطبيق أوتو المختار (\(autoSelection.count))",
                          systemImage: "sparkles")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(autoSelection.isEmpty
                                    ? WaslaTheme.panelElevated
                                    : WaslaTheme.accent,
                                    in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(autoSelection.isEmpty)
                .accessibilityIdentifier("smart-apply-auto")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(WaslaTheme.panel)
        }
    }

    private func runAnalysis() {
        analysisTask?.cancel()
        isAnalyzing = true
        let targets = items
        analysisTask = Task { @MainActor in
            var done = 0
            var failed = 0
            for item in targets {
                if Task.isCancelled { break }
                progressText = "تحليل \(done + 1) من \(targets.count)"
                let iso = item.iso
                let id = item.id
                let analysis = await Task.detached(
                    priority: .userInitiated) { () -> SmartAnalysis? in
                    guard let data = await loadPreview(id) else {
                        return nil
                    }
                    return VisionSmartAnalyzer.analyze(data: data,
                                                       iso: iso)
                }.value
                if let analysis {
                    analyses[item.id] = analysis
                    onSaveAnalysis(item.id, analysis)
                    done += 1
                } else {
                    failed += 1
                }
            }
            isAnalyzing = false
            statusText = failed > 0
                ? "حُللت \(done) صورة، وتعذر تحليل \(failed) بلا معاينة"
                : "حُللت \(done) صورة — راجع النتائج قبل أي تطبيق"
        }
    }
}
