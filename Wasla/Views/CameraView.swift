import SwiftUI
import SwiftData

/// الكاميرا — المرحلة 03: اكتشاف (Bonjour وUSB)، كاميرات محفوظة
/// قابلة للتعديل والحذف، اتصال فعلي بالبروتوكولات، قدرات كما
/// أعلنتها الكاميرا، تصفح بطاقة ونقل إلى جلسة، وأدلة عربية
/// لكل طراز. لا طراز «مدعوم» حتى اختبار جهاز فعلي، والواجهة
/// تقول ذلك في كل موضع يلزم.
struct CameraView: View {
    @ObservedObject var engine: CameraEngine
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SavedCameraRecord.createdAt) private var savedCameras: [SavedCameraRecord]
    @Query(sort: \SessionRecord.createdAt) private var sessions: [SessionRecord]
    @Query private var allPhotos: [PhotoRecord]
    @AppStorage("wasla.lastSessionID") private var lastSessionID = ""

    @State private var editingCamera: SavedCameraRecord?
    @State private var showAddCamera = false
    @State private var selectedFiles: Set<String> = []
    @State private var transferSessionID: UUID?
    @State private var cameraToDelete: SavedCameraRecord?

    private var transferSession: SessionRecord? {
        sessions.first { $0.id == transferSessionID }
            ?? sessions.first { $0.id.uuidString == lastSessionID }
            ?? sessions.last
    }

    var body: some View {
        VStack(spacing: 0) {
            WaslaTopBar(title: "كاميرا",
                        subtitle: engine.connected?.displayName ?? "غير متصلة")
            statusPanel
            List {
            if engine.isConnected {
                connectedSection
                cardSection
            }
            discoverySection
            savedSection
            prioritySection
            guidesSection
            brandsSection
            limitsSection
            }
            .scrollContentBackground(.hidden)
        }
        .waslaScreen()
        .onAppear { engine.startDiscovery() }
        .onDisappear { engine.stopDiscovery() }
        .sheet(isPresented: $showAddCamera) {
            SavedCameraForm(engine: engine, existing: nil)
        }
        .sheet(item: $editingCamera) { camera in
            SavedCameraForm(engine: engine, existing: camera)
        }
        .alert("حذف كاميرا محفوظة؟", isPresented: Binding(
            get: { cameraToDelete != nil },
            set: { if !$0 { cameraToDelete = nil } })) {
            Button("حذف", role: .destructive) {
                if let camera = cameraToDelete { delete(camera) }
                cameraToDelete = nil
            }
            Button("إلغاء", role: .cancel) { cameraToDelete = nil }
        } message: {
            Text("تُحذف «\(cameraToDelete?.name ?? "")» وكلمة مرورها من Keychain. لا يمس هذا صورك ولا جلساتك.")
        }
    }

    // MARK: - أقسام

    private var statusPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("حالة الربط")
                .font(.caption.weight(.semibold))
                .foregroundStyle(WaslaTheme.textSecondary)
            VStack(alignment: .leading, spacing: 3) {
                Label(engine.connected?.displayName ?? "غير متصلة",
                      systemImage: engine.isConnected ? "camera.fill" : "camera")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(engine.isConnected ? .green : .primary)
                    .lineLimit(1)
                Text("يحتاج اختبار جهاز قبل ادعاء الدعم")
                    .font(.caption)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(2)
                if engine.isBusy {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityIdentifier("camera-status")

            if !engine.progressText.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(engine.progressText).font(.callout).lineLimit(1)
                    if let fraction = engine.transferFraction {
                        ProgressView(value: fraction)
                    }
                    Button("إلغاء العملية", role: .destructive) {
                        engine.cancelOperation()
                    }
                    .frame(minHeight: 44)
                }
            }
            if let message = engine.statusMessage {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
            if let error = engine.errorMessage {
                Text(error).font(.caption).foregroundStyle(WaslaTheme.danger)
                    .accessibilityIdentifier("camera-error")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WaslaTheme.panel)
    }

    private var connectedSection: some View {
        Section("الكاميرا المتصلة") {
            if let info = engine.connected {
                infoRow("الاسم", info.displayName)
                if let manufacturer = info.manufacturer { infoRow("الشركة", manufacturer) }
                if let model = info.model { infoRow("الطراز", model) }
                if let serial = info.serialNumber { infoRow("الرقم التسلسلي", serial) }
                if let firmware = info.firmwareVersion { infoRow("الفيرموير", firmware) }
                infoRow("طريقة الربط", info.transport.arabicName)
                if let host = info.host { infoRow("العنوان", host) }
                if let battery = info.batteryPercent {
                    infoRow("البطارية", "\(battery)%")
                } else {
                    infoRow("البطارية", "لم تعلنها الكاميرا في هذه الجلسة")
                }
                if let storage = info.storageDescription {
                    infoRow("التخزين", storage)
                }
                if !info.capabilities.arabicNames.isEmpty {
                    infoRow("قدرات أعلنتها الكاميرا",
                            info.capabilities.arabicNames.joined(separator: "، "))
                }
            }
            Button("قطع الاتصال", role: .destructive) { engine.disconnect() }
                .frame(minHeight: 44)
                .accessibilityIdentifier("camera-disconnect")
        }
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Text(value).lineLimit(2).multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 32)
    }

    private var cardSection: some View {
        Section("بطاقة الذاكرة") {
            Button {
                engine.browseCard()
            } label: {
                Label(engine.files.isEmpty ? "تصفح البطاقة" : "تحديث قائمة البطاقة",
                      systemImage: "sdcard")
                    .frame(minHeight: 44)
            }
            .disabled(engine.isBusy)
            .accessibilityIdentifier("camera-browse")

            if !engine.files.isEmpty {
                HStack(spacing: 8) {
                    Button("تحديد الكل") {
                        selectedFiles = Set(engine.files.map(\.id))
                    }
                    .frame(minHeight: 44)
                    Button("إلغاء التحديد") { selectedFiles = [] }
                        .frame(minHeight: 44)
                    Spacer()
                    Text("\(selectedFiles.count) محددة")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }

                ForEach(engine.files) { file in
                    Button {
                        if selectedFiles.contains(file.id) {
                            selectedFiles.remove(file.id)
                        } else {
                            selectedFiles.insert(file.id)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: selectedFiles.contains(file.id)
                                  ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedFiles.contains(file.id)
                                                 ? WaslaTheme.accent
                                                 : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.fileName).lineLimit(1)
                                Text(fileDetail(file))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if file.isRaw {
                                Text("RAW").font(.caption.bold())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                if sessions.isEmpty {
                    Text("لا جلسة بعد — أنشئ جلسة من شاشة المباراة أولًا لتنقل إليها.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    Picker("النقل إلى جلسة", selection: Binding(
                        get: { transferSession?.id },
                        set: { transferSessionID = $0 })) {
                        ForEach(sessions) { session in
                            Text(session.name).tag(Optional(session.id))
                        }
                    }
                    .frame(minHeight: 44)
                    Button {
                        guard let session = transferSession else { return }
                        let chosen = engine.files.filter { selectedFiles.contains($0.id) }
                        let existing = Set(allPhotos
                            .filter { $0.sessionID == session.id }
                            .map(\.fingerprint))
                        engine.transfer(selected: chosen, to: session,
                                        existingFingerprints: existing,
                                        modelContext: modelContext)
                    } label: {
                        Label("نقل المحدد إلى الجلسة", systemImage: "arrow.down.circle")
                            .frame(minHeight: 44)
                    }
                    .disabled(selectedFiles.isEmpty || engine.isBusy)
                    .accessibilityIdentifier("camera-transfer")
                }
            }
        }
    }

    private func fileDetail(_ file: CameraFileInfo) -> String {
        let size = ByteCountFormatter.string(
            fromByteCount: file.fileSize, countStyle: .file)
        if let date = file.captureDate {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "ar")
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            return "\(size) — \(formatter.string(from: date))"
        }
        return size
    }

    private var discoverySection: some View {
        Section("اكتشاف قريب") {
            if engine.discoveredUSB.isEmpty && engine.discoveredNetwork.isEmpty {
                Text("لا كاميرات مكتشفة بعد. كثير من الكاميرات لا تعلن نفسها على الشبكة؛ عندها أضفها يدويًا بعنوان IP من قائمتها، أو وصّلها بكابل USB. تأكد من إذن الشبكة المحلية لوَصلة في إعدادات iOS.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(engine.discoveredUSB) { camera in
                discoveredRow(camera)
            }
            ForEach(engine.discoveredNetwork) { camera in
                discoveredRow(camera)
            }
            Button {
                engine.startDiscovery()
            } label: {
                Label("إعادة البحث", systemImage: "arrow.clockwise")
                    .frame(minHeight: 44)
            }
            .accessibilityIdentifier("camera-rediscover")
        }
    }

    private func discoveredRow(_ camera: DiscoveredCamera) -> some View {
        HStack(spacing: 10) {
            Image(systemName: camera.transport == .usb ? "cable.connector" : "wifi")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(camera.name).lineLimit(1)
                Text(camera.transport.arabicName)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("اتصال") { engine.connect(discovered: camera) }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
                .disabled(engine.isBusy)
        }
        .frame(minHeight: 48)
    }

    private var savedSection: some View {
        Section("كاميراتي المحفوظة") {
            if savedCameras.isEmpty {
                Text("لا كاميرات محفوظة. أضف كاميرتك بعنوانها مرة واحدة لتعيد الاتصال بها بسرعة، وكلمة مرورها تُحفظ في Keychain لا في قاعدة البيانات.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(savedCameras) { camera in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(camera.name).lineLimit(1)
                        Text("\(camera.transport.arabicName) — \(camera.host):\(camera.port)")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        if camera.transport == .ftp {
                            Text("FTP غير مشفر: كلمة المرور والصور مكشوفة على الشبكة المحلية")
                                .font(.caption).foregroundStyle(.orange).lineLimit(2)
                        }
                        if camera.autoReconnect {
                            Text("إعادة اتصال تلقائي مفعّلة")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer()
                    Button("اتصال") { engine.connect(saved: camera) }
                        .buttonStyle(.bordered)
                        .frame(minHeight: 44)
                        .disabled(engine.isBusy)
                    Menu {
                        Button("تعديل") { editingCamera = camera }
                        Button("حذف", role: .destructive) { cameraToDelete = camera }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("خيارات \(camera.name)")
                }
                .frame(minHeight: 52)
            }
            Button {
                showAddCamera = true
            } label: {
                Label("إضافة كاميرا يدويًا", systemImage: "plus.circle")
                    .frame(minHeight: 44)
            }
            .accessibilityIdentifier("camera-add")
        }
    }

    private func delete(_ camera: SavedCameraRecord) {
        engine.secrets.delete(account: camera.id.uuidString)
        modelContext.delete(camera)
        try? modelContext.save()
    }

    private var prioritySection: some View {
        Section("كاميراتك — أولوية الاختبار الأولى") {
            ForEach(PriorityCameras.usersBodies) { camera in
                VStack(alignment: .leading, spacing: 4) {
                    Text(camera.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(camera.status.rawValue)
                        .foregroundStyle(.secondary).lineLimit(2)
                    Text(camera.note).font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }
        }
    }

    private var guidesSection: some View {
        Section("أدلة الربط لكل طراز") {
            ForEach(CameraGuides.all) { guide in
                DisclosureGroup(guide.title) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("الطرق المقترحة: "
                             + guide.transports.map(\.arabicName).joined(separator: "، "))
                            .font(.callout).foregroundStyle(.secondary)
                        ForEach(Array(guide.steps.enumerated()), id: \.offset) { _, step in
                            Text("• \(step)").font(.callout)
                        }
                        ForEach(Array(guide.notes.enumerated()), id: \.offset) { _, note in
                            Text(note).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(minHeight: 44)
            }
        }
    }

    private var brandsSection: some View {
        Section("الماركات المفتوحة") {
            ForEach(CameraBrandCatalog.all) { brand in
                VStack(alignment: .leading, spacing: 4) {
                    Text(brand.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(brand.status.rawValue).foregroundStyle(.secondary).lineLimit(2)
                    Text("طرق الربط المحتملة: "
                         + brand.connectionMethods.map(\.rawValue).joined(separator: "، "))
                        .font(.callout)
                    Text(brand.vendorInterfaceNote)
                        .font(.callout).foregroundStyle(.secondary)
                    Text("صيغ RAW: " + brand.rawExtensions.joined(separator: "، "))
                        .font(.callout).foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }
        }
    }

    private var limitsSection: some View {
        Section("حدود صريحة") {
            Text("Bluetooth وحده لا ينقل ملفات RAW؛ هو للاقتران والتحكم الخفيف ببروتوكولات خاصة بكل شركة، فلا يُعرض هنا كطريقة نقل.")
                .font(.callout).foregroundStyle(.secondary)
            Text("FTPS المنفذ هو الضمني المشفر من أول اتصال. FTPS الصريح (AUTH TLS) غير منفذ لقيود واجهة شبكة iOS، وFTP العادي غير مشفر ويُحذَّر منه قبل الاستخدام.")
                .font(.callout).foregroundStyle(.secondary)
            Text("واجهات الشركات الرسمية (Canon CCAPI وSony Camera Remote) تحتاج اعتمادًا وترخيصًا من الشركتين ولم تُدمج بعد؛ المسار الحالي بروتوكولات قياسية مفتوحة.")
                .font(.callout).foregroundStyle(.secondary)
            Text("إعادة الاتصال التلقائي تعمل والتطبيق في المقدمة؛ iOS يقيّد الشبكة في الخلفية وعند قفل الجهاز، فلا استقبال مضمونًا والهاتف مقفل.")
                .font(.callout).foregroundStyle(.secondary)
            Text("لا حذف ولا تعديل على بطاقة الكاميرا من وَصلة أبدًا: تصفح وتنزيل فقط.")
                .font(.callout).foregroundStyle(.secondary)
            Text("كل مكتبة خارجية تُستخدم وفق رخصتها وتُذكر هنا باسمها ومصدرها. أسماء الماركات والموديلات علامات لأصحابها، واستخدامها هنا للتوافق فقط. لا مكتبات خارجية في محرك الربط الحالي — بروتوكولات قياسية بأطر Apple فقط.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// نموذج إضافة/تعديل كاميرا محفوظة — كل ما ينشئه المستخدم قابل
/// للتعديل والحذف من حيث يراه، وكلمة المرور إلى Keychain فقط.
struct SavedCameraForm: View {
    @ObservedObject var engine: CameraEngine
    let existing: SavedCameraRecord?
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var brandID = "canon"
    @State private var modelName = ""
    @State private var transport: CameraTransportKind = .ptpIP
    @State private var host = ""
    @State private var portText = "15740"
    @State private var username = ""
    @State private var password = ""
    @State private var autoReconnect = false
    @State private var formError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("الكاميرا") {
                    TextField("اسم تختاره، مثال: R3 الملعب", text: $name)
                        .frame(minHeight: 44)
                    Picker("الماركة", selection: $brandID) {
                        ForEach(CameraBrandCatalog.all) { brand in
                            Text(brand.displayName).tag(brand.id)
                        }
                    }
                    TextField("الطراز (اختياري)", text: $modelName)
                        .frame(minHeight: 44)
                }
                Section("طريقة الربط") {
                    Picker("الطريقة", selection: $transport) {
                        ForEach([CameraTransportKind.ptpIP, .ftp, .ftps]) { kind in
                            Text(kind.arabicName).tag(kind)
                        }
                    }
                    .onChange(of: transport) { _, newValue in
                        if existing == nil {
                            portText = String(newValue.defaultPort)
                        }
                    }
                    TextField("عنوان IP كما يظهر في الكاميرا", text: $host)
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("camera-form-host")
                    TextField("المنفذ", text: $portText)
                        .keyboardType(.numberPad)
                        .frame(minHeight: 44)
                    if transport == .ftp {
                        Text("تنبيه: FTP غير مشفر. كلمة المرور والصور تسافر مكشوفة على شبكتك المحلية. فضّل FTPS أو PTP/IP متى توفرا.")
                            .font(.callout).foregroundStyle(.orange)
                    }
                    if transport.needsCredentials {
                        TextField("اسم المستخدم", text: $username)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .frame(minHeight: 44)
                        SecureField("كلمة المرور — تُحفظ في Keychain", text: $password)
                            .frame(minHeight: 44)
                    }
                    Toggle("إعادة اتصال تلقائي عند الانقطاع", isOn: $autoReconnect)
                        .frame(minHeight: 44)
                }
                if let formError {
                    Section {
                        Text(formError).foregroundStyle(WaslaTheme.danger).font(.caption)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(WaslaTheme.background)
            .navigationTitle(existing == nil ? "إضافة كاميرا" : "تعديل كاميرا")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إلغاء") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("حفظ") { save() }
                        .accessibilityIdentifier("camera-form-save")
                }
            }
            .onAppear(perform: loadExisting)
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func loadExisting() {
        guard let existing else { return }
        name = existing.name
        brandID = existing.brandID ?? "canon"
        modelName = existing.modelName ?? ""
        transport = existing.transport
        host = existing.host
        portText = String(existing.port)
        username = existing.username
        password = engine.secrets.read(account: existing.id.uuidString) ?? ""
        autoReconnect = existing.autoReconnect
    }

    private func save() {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else {
            formError = "أدخل اسمًا للكاميرا."
            return
        }
        guard CameraInputValidation.isValidHost(cleanHost) else {
            formError = CameraEngineError.invalidHost(cleanHost).errorDescription
            return
        }
        guard let port = Int(portText), CameraInputValidation.isValidPort(port) else {
            formError = "المنفذ يجب أن يكون رقمًا بين 1 و65535."
            return
        }
        do {
            if let existing {
                existing.name = cleanName
                existing.brandID = brandID
                existing.modelName = modelName.isEmpty ? nil : modelName
                existing.transportRaw = transport.rawValue
                existing.host = cleanHost
                existing.port = port
                existing.username = username
                existing.autoReconnect = autoReconnect
                try modelContext.save()
                try engine.secrets.save(secret: password,
                                        account: existing.id.uuidString)
            } else {
                let record = SavedCameraRecord(
                    name: cleanName, brandID: brandID,
                    modelName: modelName.isEmpty ? nil : modelName,
                    transportRaw: transport.rawValue,
                    host: cleanHost, port: port,
                    username: username, autoReconnect: autoReconnect)
                modelContext.insert(record)
                try modelContext.save()
                do {
                    try engine.secrets.save(secret: password,
                                            account: record.id.uuidString)
                } catch {
                    modelContext.delete(record)
                    try? modelContext.save()
                    throw error
                }
            }
            dismiss()
        } catch {
            formError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}
