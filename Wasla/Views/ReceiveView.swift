import SwiftUI

/// شاشة الاستقبال الفوري — المرحلة 04.
/// خادم FTP داخل التطبيق يستقبل من الكاميرا أثناء التصوير إلى
/// جلسة المباراة الحالية. تعرض العنوان والمنفذ وبيانات الدخول
/// لضبط الكاميرا، وحالة الطابور والسرعة، وتحكم إيقاف/استئناف/
/// إلغاء/إعادة محاولة. حدود الصدق ظاهرة: FTP غير مشفر، والعمل
/// في المقدمة فقط، ولا دعم جسم قبل إرسال فعلي منه.
struct ReceiveView: View {
    @ObservedObject var coordinator: ReceiveCoordinator
    @ObservedObject private var delivery: InstantDeliveryManager
    let sessionName: String
    @Environment(\.dismiss) private var dismiss
    @State private var templateNames: [String] = []
    @State private var presetNames: [String] = []
    @State private var confirmClearFinished = false
    @State private var confirmForgetKeys = false

    init(coordinator: ReceiveCoordinator, sessionName: String) {
        _coordinator = ObservedObject(wrappedValue: coordinator)
        _delivery = ObservedObject(wrappedValue: coordinator.delivery)
        self.sessionName = sessionName
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("الاستقبال الفوري")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text("إلى جلسة «\(sessionName)»")
                        .font(.caption2)
                        .foregroundStyle(WaslaTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                WaslaIconButton(icon: "xmark", label: "إغلاق") { dismiss() }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .background(WaslaTheme.panel)
            WaslaHairline()

            List {
                controlSection
                connectionSection
                queueSection
                deliverySettingsSection
                deliveryApprovalSection
                deliveryQueueSection
                deliveryDoneSection
                deliveryFailedSection
                limitsSection
            }
            .scrollContentBackground(.hidden)
        }
        .waslaScreen()
        .accessibilityIdentifier("receive-screen")
        .onAppear { refreshDeliveryChoices() }
        .confirmationDialog(
            "مسح سجل المنجزات ونسخها داخل التطبيق؟ الأصول ونسخ ألبوم الصور لا تُمس.",
            isPresented: $confirmClearFinished,
            titleVisibility: .visible) {
            Button("مسح السجل والنسخ", role: .destructive) {
                delivery.clearFinished()
            }
            Button("إلغاء", role: .cancel) {}
        }
        .confirmationDialog(
            "نسيان بصمات التسليم؟ بعدها قد تُسلَّم نفس الصورة بنفس القالب ثانية إن أُدرجت من جديد.",
            isPresented: $confirmForgetKeys,
            titleVisibility: .visible) {
            Button("نسيان البصمات", role: .destructive) {
                delivery.forgetDeliveredKeys()
            }
            Button("إلغاء", role: .cancel) {}
        }
    }

    private var controlSection: some View {
        Section("التشغيل") {
            HStack(spacing: 10) {
                Circle()
                    .fill(coordinator.isRunning ? Color.green : WaslaTheme.textSecondary)
                    .frame(width: 10, height: 10)
                Text(coordinator.isRunning ? "يستقبل الآن" : "متوقف")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !coordinator.speedText.isEmpty {
                    Text(coordinator.speedText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(WaslaTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("receive-status")

            Picker("الصيغ المستقبلة", selection: $coordinator.formatChoice) {
                ForEach(ReceiveCoordinator.FormatChoice.allCases) { choice in
                    Text(choice.rawValue).tag(choice)
                }
            }
            .disabled(coordinator.isRunning)
            .frame(minHeight: 44)

            if coordinator.isRunning {
                Button(role: .destructive) { coordinator.stop() } label: {
                    Label("إيقاف الاستقبال", systemImage: "stop.circle")
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("receive-stop")
            } else {
                Button { coordinator.start() } label: {
                    Label("تشغيل الاستقبال", systemImage: "antenna.radiowaves.left.and.right")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .foregroundStyle(WaslaTheme.accent)
                .accessibilityIdentifier("receive-start")
            }

            if let message = coordinator.statusMessage {
                Text(message).font(.caption)
                    .foregroundStyle(WaslaTheme.textSecondary)
            }
            if let error = coordinator.errorMessage {
                Text(error).font(.caption)
                    .foregroundStyle(WaslaTheme.danger)
                    .accessibilityIdentifier("receive-error")
            }
        }
    }

    private var connectionSection: some View {
        Section("اضبط هذه في الكاميرا (إرسال FTP)") {
            infoRow("العنوان", coordinator.localAddress ?? "غير معروف — اتصل بالواي فاي")
            infoRow("المنفذ", "\(coordinator.port)")
            infoRow("اسم المستخدم", coordinator.username)
            infoRow("كلمة المرور",
                    coordinator.password.isEmpty ? "تُولَّد عند أول تشغيل"
                                                 : coordinator.password)
            Button { coordinator.regeneratePassword() } label: {
                Label("كلمة مرور جديدة", systemImage: "key")
                    .frame(minHeight: 44)
            }
            .disabled(coordinator.isRunning)
            Text("في كاميرات كانون: إعدادات الشبكة ← نقل FTP ← خادم FTP، وأدخل العنوان والمنفذ والبيانات أعلاه. أسماء القوائم تختلف بالجسم، والدعم لا يثبت إلا بإرسال فعلي من كاميرتك.")
                .font(.caption)
                .foregroundStyle(WaslaTheme.textSecondary)
        }
    }

    private var queueSection: some View {
        Section("طابور الاستقبال") {
            let s = coordinator.summary
            if s.total == 0 {
                Text("لا صور واردة بعد. الصور تظهر في شبكة المباراة فور حفظها، مرتبة بوقت الالتقاط.")
                    .font(.caption)
                    .foregroundStyle(WaslaTheme.textSecondary)
            } else {
                HStack(spacing: 12) {
                    Text("اكتمل \(s.completed)")
                    Text("منتظر \(s.waiting + s.processing)")
                    if s.failed > 0 { Text("فشل \(s.failed)") }
                    if s.duplicate > 0 { Text("مكرر \(s.duplicate)") }
                    Spacer(minLength: 4)
                    Text("\(Int(s.progressFraction * 100))%")
                        .monospacedDigit()
                }
                .font(.caption)
                .lineLimit(1)
                ProgressView(value: s.progressFraction)

                ForEach(coordinator.items.suffix(30)) { item in
                    HStack(spacing: 8) {
                        Image(systemName: icon(for: item.state))
                            .foregroundStyle(color(for: item.state))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.fileName).font(.caption).lineLimit(1)
                            Text(item.failureMessage ?? item.state.arabicName)
                                .font(.caption2)
                                .foregroundStyle(WaslaTheme.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text(item.kind.arabicName)
                            .font(.caption2)
                            .foregroundStyle(WaslaTheme.textSecondary)
                            .lineLimit(1)
                    }
                    .frame(minHeight: 36)
                }

                HStack(spacing: 8) {
                    Button("إيقاف مؤقت") { coordinator.pauseQueue() }
                        .frame(minHeight: 44)
                    Button("استئناف") { coordinator.resumeQueue() }
                        .frame(minHeight: 44)
                    Button("إعادة الفاشل") { coordinator.retryFailed() }
                        .frame(minHeight: 44)
                        .disabled(s.failed == 0)
                    Button("تنظيف") { coordinator.clearFinished() }
                        .frame(minHeight: 44)
                }
                .font(.subheadline)
                .lineLimit(1)
            }
        }
    }

    // MARK: - التسليم الفوري

    private func settingsBinding<T>(
        _ keyPath: WritableKeyPath<InstantDeliverySettings, T>
    ) -> Binding<T> {
        Binding(
            get: { delivery.settings[keyPath: keyPath] },
            set: { value in
                var updated = delivery.settings
                updated[keyPath: keyPath] = value
                delivery.updateSettings(updated)
            })
    }

    private func refreshDeliveryChoices() {
        templateNames = ExportTemplateStore.load().map(\.name)
        presetNames = PresetStore.load().map(\.name)
            + PresetLibrary.all.map(\.name)
    }

    private var deliverySettingsSection: some View {
        Section("التسليم الفوري بعد الاستقبال") {
            Toggle("تفعيل التسليم الفوري",
                   isOn: settingsBinding(\.isEnabled))
                .frame(minHeight: 44)
                .accessibilityIdentifier("delivery-enabled")
            Text("كل صورة تُحفظ في الجلسة بعد التفعيل تُدرج للتسليم تلقائيًا، والتصدير يعمل بطابور منفصل لا يعطّل الاستقبال. الإيقاف يوقف الإدراج الجديد ويعلّق المنتظر حتى إعادة التفعيل، وما وصل قبل التفعيل لا يُدرج بأثر رجعي.")
                .font(.caption)
                .foregroundStyle(WaslaTheme.textSecondary)

            Picker("الاعتماد", selection: settingsBinding(\.approvalMode)) {
                ForEach(DeliveryApprovalMode.allCases) { mode in
                    Text(mode.arabicLabel).tag(mode)
                }
            }
            .frame(minHeight: 44)

            Picker("مصدر التعديل", selection: settingsBinding(\.editSource)) {
                ForEach(DeliveryEditSource.allCases) { source in
                    Text(source.arabicLabel).tag(source)
                }
            }
            .frame(minHeight: 44)

            if delivery.settings.editSource == .preset {
                Picker("البريست", selection: settingsBinding(\.presetName)) {
                    Text("اختر بريستًا").tag("")
                    ForEach(presetChoices, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .frame(minHeight: 44)
                if delivery.settings.presetName.isEmpty {
                    Text("اختر بريستًا وإلا فشل التسليم بخطأ صريح عند التنفيذ.")
                        .font(.caption)
                        .foregroundStyle(WaslaTheme.warning)
                }
            }

            Picker("إزالة النويز", selection: settingsBinding(\.noiseMode)) {
                ForEach(DeliveryNoiseMode.allCases) { mode in
                    Text(mode.arabicLabel).tag(mode)
                }
            }
            .frame(minHeight: 44)

            Picker("قالب التصدير",
                   selection: settingsBinding(\.templateName)) {
                ForEach(templateChoices, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            .frame(minHeight: 44)

            Picker("الوجهة", selection: settingsBinding(\.destination)) {
                ForEach(DeliveryDestination.allCases) { destination in
                    Text(destination.arabicLabel).tag(destination)
                }
            }
            .frame(minHeight: 44)

            if delivery.settings.destination == .album {
                HStack(spacing: 8) {
                    Text("اسم الألبوم").lineLimit(1)
                    Spacer(minLength: 8)
                    TextField("اسم الألبوم",
                              text: settingsBinding(\.albumName))
                        .multilineTextAlignment(.trailing)
                        .frame(minHeight: 44)
                }
                Text("يُنشأ الألبوم بهذا الاسم في صور iOS إن لم يوجد. يحتاج إذن قراءة/كتابة للبحث عنه بالاسم، وتبقى نسخة داخل التطبيق للمشاركة بضغطة.")
                    .font(.caption)
                    .foregroundStyle(WaslaTheme.textSecondary)
            } else {
                HStack(spacing: 8) {
                    Text("اسم المجلد").lineLimit(1)
                    Spacer(minLength: 8)
                    TextField("اسم المجلد",
                              text: settingsBinding(\.folderName))
                        .multilineTextAlignment(.trailing)
                        .frame(minHeight: 44)
                }
                Text("المجلد داخل تخزين التطبيق (Delivery)، والمشاركة من قائمة المنجزات أدناه.")
                    .font(.caption)
                    .foregroundStyle(WaslaTheme.textSecondary)
            }

            Stepper(
                "انتظار زوج JPEG بعد RAW: \(delivery.settings.clampedPairWaitSeconds) ثانية",
                value: settingsBinding(\.pairWaitSeconds),
                in: 0...120, step: 5)
                .frame(minHeight: 44)
            Text("قاعدة الزوج: JPEG تُسلَّم فورًا وتغطي RAW من نفس اللقطة. RAW وحده ينتظر هذه المهلة ثم يُسلَّم إن لم يصل زوجه. صفر يعني تسليم RAW فورًا.")
                .font(.caption)
                .foregroundStyle(WaslaTheme.textSecondary)
        }
    }

    private var templateChoices: [String] {
        var names = templateNames
        let current = delivery.settings.templateName
        if !current.isEmpty, !names.contains(current) {
            names.append(current)
        }
        return names
    }

    private var presetChoices: [String] {
        var names = presetNames
        let current = delivery.settings.presetName
        if !current.isEmpty, !names.contains(current) {
            names.append(current)
        }
        return names
    }

    private var deliveryApprovalSection: some View {
        let awaiting = delivery.tasks.filter {
            $0.state == .awaitingApproval || $0.state == .pairHold
        }
        return Group {
            if !awaiting.isEmpty {
                Section("بانتظار الاعتماد (\(awaiting.count))") {
                    ForEach(awaiting) { task in
                        deliveryTaskRow(task) {
                            Button("اعتماد وتسليم") {
                                delivery.approve(id: task.id)
                            }
                            Button("تخطي") {
                                delivery.skip(id: task.id)
                            }
                        }
                    }
                    if awaiting.contains(where: {
                        $0.state == .awaitingApproval
                    }) {
                        Button {
                            delivery.approveAllAwaiting()
                        } label: {
                            Label("اعتماد الكل",
                                  systemImage: "checkmark.circle")
                                .frame(minHeight: 44)
                        }
                        .foregroundStyle(WaslaTheme.accent)
                    }
                    Text("التخطي لا يحذف الصورة من الجلسة أبدًا — يلغي تسليمها فقط.")
                        .font(.caption)
                        .foregroundStyle(WaslaTheme.textSecondary)
                }
            }
        }
    }

    private var deliveryQueueSection: some View {
        let s = delivery.summary
        let active = delivery.tasks.filter {
            $0.state == .queued || $0.state == .processing
        }
        return Section("حالة التسليم") {
            if s.total == 0 {
                Text("لا مهام تسليم بعد. فعّل التسليم الفوري وستظهر الصور المستلمة هنا.")
                    .font(.caption)
                    .foregroundStyle(WaslaTheme.textSecondary)
            } else {
                HStack(spacing: 12) {
                    Text("منجز \(s.done)")
                    Text("متبقٍ \(s.remaining)")
                    if s.failed > 0 { Text("فشل \(s.failed)") }
                    if s.skipped > 0 { Text("تُخطي \(s.skipped)") }
                    Spacer(minLength: 4)
                    Text("\(Int(s.progressFraction * 100))%")
                        .monospacedDigit()
                }
                .font(.caption)
                .lineLimit(1)
                ProgressView(value: s.progressFraction)
                if let current = delivery.currentFileName {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("يُسلَّم الآن: \(current)")
                            .font(.caption).lineLimit(1)
                        Spacer(minLength: 4)
                        Button("إلغاء الجاري") {
                            delivery.cancelCurrent()
                        }
                        .frame(minHeight: 44)
                    }
                }
                ForEach(active) { task in
                    deliveryTaskRow(task) {
                        if task.state == .queued {
                            Button("إلغاء") {
                                delivery.cancel(id: task.id)
                            }
                        }
                    }
                }
                if let message = delivery.statusMessage {
                    Text(message).font(.caption)
                        .foregroundStyle(WaslaTheme.textSecondary)
                }
                if let error = delivery.errorMessage {
                    Text(error).font(.caption)
                        .foregroundStyle(WaslaTheme.danger)
                        .accessibilityIdentifier("delivery-error")
                }
            }
        }
    }

    private var deliveryDoneSection: some View {
        let done = delivery.tasks.filter { $0.state == .done }
        return Group {
            if !done.isEmpty {
                Section("المنجزات (\(done.count))") {
                    let urls = delivery.doneOutputURLs
                    if urls.count > 1 {
                        ShareLink(items: urls) {
                            Label("مشاركة كل المنجزات (\(urls.count))",
                                  systemImage: "square.and.arrow.up")
                                .frame(minHeight: 44)
                        }
                        .foregroundStyle(WaslaTheme.accent)
                    }
                    ForEach(done.prefix(30)) { task in
                        deliveryTaskRow(task) {
                            if let url = delivery.outputURL(for: task) {
                                ShareLink(item: url) {
                                    Label("مشاركة",
                                          systemImage: "square.and.arrow.up")
                                }
                            } else {
                                Text("النسخة غير موجودة")
                                    .font(.caption2)
                                    .foregroundStyle(
                                        WaslaTheme.textSecondary)
                            }
                        }
                    }
                    Button(role: .destructive) {
                        confirmClearFinished = true
                    } label: {
                        Label("مسح سجل المنجزات ونسخها",
                              systemImage: "trash")
                            .frame(minHeight: 44)
                    }
                    Button(role: .destructive) {
                        confirmForgetKeys = true
                    } label: {
                        Label("نسيان بصمات التسليم",
                              systemImage: "arrow.counterclockwise")
                            .frame(minHeight: 44)
                    }
                }
            }
        }
    }

    private var deliveryFailedSection: some View {
        let problem = delivery.tasks.filter {
            $0.state == .failed || $0.state == .skipped
                || $0.state == .cancelled
        }
        return Group {
            if !problem.isEmpty {
                Section("فاشلة ومتخطاة (\(problem.count))") {
                    if problem.contains(where: { $0.state == .failed }) {
                        Button {
                            delivery.retryAllFailed()
                        } label: {
                            Label("إعادة محاولة كل الفاشلة",
                                  systemImage: "arrow.clockwise")
                                .frame(minHeight: 44)
                        }
                        .foregroundStyle(WaslaTheme.accent)
                    }
                    ForEach(problem.prefix(30)) { task in
                        deliveryTaskRow(task) {
                            Button("إعادة تسليم") {
                                delivery.retry(id: task.id)
                            }
                        }
                    }
                }
            }
        }
    }

    private func deliveryTaskRow<Actions: View>(
        _ task: DeliveryTask,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: deliveryIcon(for: task.state))
                    .foregroundStyle(deliveryColor(for: task.state))
                VStack(alignment: .leading, spacing: 1) {
                    Text(task.fileName).font(.caption).lineLimit(1)
                    Text(deliveryDetail(task))
                        .font(.caption2)
                        .foregroundStyle(WaslaTheme.textSecondary)
                }
                Spacer(minLength: 4)
                Text(task.kind.arabicName)
                    .font(.caption2)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(1)
            }
            HStack(spacing: 16) {
                actions()
            }
            .font(.subheadline)
            .frame(minHeight: 44)
        }
        .padding(.vertical, 2)
    }

    private func deliveryDetail(_ task: DeliveryTask) -> String {
        if let failure = task.failureMessage, task.state == .failed {
            return failure
        }
        if let reason = task.skipReason, task.state == .skipped {
            return reason.arabicMessage
        }
        let destination = task.destination == .album
            ? "ألبوم «\(task.albumName)»" : "مجلد «\(task.folderName)»"
        return "\(task.state.arabicName) — \(destination) — قالب «\(task.templateName)»"
    }

    private func deliveryIcon(for state: DeliveryTaskState) -> String {
        switch state {
        case .pairHold: return "clock"
        case .awaitingApproval: return "hand.raised"
        case .queued: return "tray"
        case .processing: return "arrow.up.circle"
        case .done: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        case .skipped: return "forward.end"
        case .cancelled: return "xmark.circle"
        }
    }

    private func deliveryColor(for state: DeliveryTaskState) -> Color {
        switch state {
        case .done: return .green
        case .failed: return WaslaTheme.danger
        case .processing, .awaitingApproval: return WaslaTheme.accent
        default: return WaslaTheme.textSecondary
        }
    }

    private var limitsSection: some View {
        Section("حدود صريحة") {
            Text("FTP غير مشفر: كلمة المرور والصور تعبر شبكتك المحلية مكشوفة. استخدم شبكة موثوقة أو نقطة اتصال الكاميرا المباشرة.")
                .font(.caption)
            Text("الاستقبال يعمل والتطبيق في المقدمة، ويستمر أثناء التعديل. iOS يعلّقه في الخلفية، فلا تغلق التطبيق أثناء المباراة.")
                .font(.caption)
            Text("تصفية «المحمية فقط» عبر FTP تتم من إعدادات الكاميرا إن دعمتها؛ معلومة الحماية لا تصل مع الملف.")
                .font(.caption)
            Text("المكرر بالبصمة لا يُحفظ ثانية، والفاشل يبقى في الطابور لإعادة المحاولة، ولا يُحذف أصل من الكاميرا أبدًا.")
                .font(.caption)
            Text("التسليم الفوري يعمل والتطبيق في المقدمة فقط، ولا يرفع شيئًا لأي سحابة — الألبوم أو المجلد داخل جهازك، والمشاركة بضغطتك. المهام المعلقة تُسترد من دفترها عند إعادة فتح التطبيق وتكمل من حيث وقفت.")
                .font(.caption)
            Text("نفس الصورة بنفس القالب لا تُسلَّم مرتين، وزوج RAW+JPEG يُسلَّم منه واحد فقط (JPEG إن وصلت في المهلة). إعادة التسليم اليدوية من القوائم تتجاوز ذلك بقرارك.")
                .font(.caption)
        }
        .foregroundStyle(WaslaTheme.textSecondary)
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 8)
            Text(value).lineLimit(1).monospacedDigit()
                .textSelection(.enabled)
        }
        .frame(minHeight: 36)
    }

    private func icon(for state: ReceiveItemState) -> String {
        switch state {
        case .waiting: return "clock"
        case .processing: return "arrow.down.circle"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        case .duplicate: return "doc.on.doc"
        case .cancelled: return "xmark.circle"
        }
    }

    private func color(for state: ReceiveItemState) -> Color {
        switch state {
        case .completed: return .green
        case .failed: return WaslaTheme.danger
        case .processing: return WaslaTheme.accent
        default: return WaslaTheme.textSecondary
        }
    }
}

/// بيانات المباراة للجلسة الحالية — قابلة للتحرير والحذف من مكانها.
struct MatchInfoView: View {
    let session: SessionRecord
    let onSave: () -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var teamA = ""
    @State private var teamB = ""
    @State private var tournament = ""
    @State private var hasDate = false
    @State private var matchDate = Date()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("بيانات المباراة")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                WaslaIconButton(icon: "xmark", label: "إغلاق") { dismiss() }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .background(WaslaTheme.panel)
            WaslaHairline()
            Form {
                Section("الجلسة") {
                    Text(session.name).lineLimit(1)
                }
                Section("المباراة") {
                    TextField("الفريق الأول", text: $teamA)
                        .frame(minHeight: 44)
                    TextField("الفريق الثاني", text: $teamB)
                        .frame(minHeight: 44)
                    TextField("البطولة", text: $tournament)
                        .frame(minHeight: 44)
                    Toggle("تاريخ المباراة", isOn: $hasDate)
                        .frame(minHeight: 44)
                    if hasDate {
                        DatePicker("التاريخ", selection: $matchDate,
                                   displayedComponents: [.date])
                            .frame(minHeight: 44)
                    }
                }
                Section {
                    Button {
                        session.teamA = cleaned(teamA)
                        session.teamB = cleaned(teamB)
                        session.tournament = cleaned(tournament)
                        session.matchDate = hasDate ? matchDate : nil
                        session.updatedAt = Date()
                        if onSave() { dismiss() }
                    } label: {
                        Label("حفظ بيانات المباراة", systemImage: "checkmark")
                            .frame(minHeight: 44)
                    }
                    .foregroundStyle(WaslaTheme.accent)
                    .accessibilityIdentifier("match-info-save")
                }
            }
            .scrollContentBackground(.hidden)
        }
        .waslaScreen()
        .onAppear {
            teamA = session.teamA ?? ""
            teamB = session.teamB ?? ""
            tournament = session.tournament ?? ""
            hasDate = session.matchDate != nil
            matchDate = session.matchDate ?? Date()
        }
    }

    private func cleaned(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
