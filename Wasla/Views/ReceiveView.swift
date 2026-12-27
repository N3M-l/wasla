import SwiftUI

/// شاشة الاستقبال الفوري — المرحلة 04.
/// خادم FTP داخل التطبيق يستقبل من الكاميرا أثناء التصوير إلى
/// جلسة المباراة الحالية. تعرض العنوان والمنفذ وبيانات الدخول
/// لضبط الكاميرا، وحالة الطابور والسرعة، وتحكم إيقاف/استئناف/
/// إلغاء/إعادة محاولة. حدود الصدق ظاهرة: FTP غير مشفر، والعمل
/// في المقدمة فقط، ولا دعم جسم قبل إرسال فعلي منه.
struct ReceiveView: View {
    @ObservedObject var coordinator: ReceiveCoordinator
    let sessionName: String
    @Environment(\.dismiss) private var dismiss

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
                limitsSection
            }
            .scrollContentBackground(.hidden)
        }
        .waslaScreen()
        .accessibilityIdentifier("receive-screen")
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
