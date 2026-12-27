import SwiftUI
import SwiftData
import UIKit

/// التصوير — المرحلة 09: بث مباشر فعلي من الكاميرا المتصلة،
/// تحكمات تعريض وتركيز كما أعلنتها الكاميرا فقط، التقاط عن بعد
/// يدخل جلسة المباراة، مؤقت، بطارية ومساحة وحالة اتصال.
/// لا معاينة وهمية: بلا إطار قادم من الكاميرا تظهر رسالة صريحة،
/// وبلا قدرة معلنة لا يظهر تحكمها أصلًا.
struct ShootView: View {
    @ObservedObject var engine: CameraEngine
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Query(sort: \SessionRecord.createdAt) private var sessions: [SessionRecord]
    @Query private var allPhotos: [PhotoRecord]
    @AppStorage("wasla.lastSessionID") private var lastSessionID = ""

    @State private var timer = SelfTimerState()
    @State private var timerTask: Task<Void, Never>?
    @State private var chosenSessionID: UUID?

    private var session: SessionRecord? {
        sessions.first { $0.id == chosenSessionID }
            ?? sessions.first { $0.id.uuidString == lastSessionID }
            ?? sessions.last
    }

    var body: some View {
        VStack(spacing: 0) {
            WaslaTopBar(
                title: "تصوير",
                subtitle: engine.connected?.displayName ?? "غير متصلة")
            statusBar
            if sizeClass == .regular {
                HStack(spacing: 0) {
                    preview
                    controlPanel.frame(width: 300)
                }
            } else {
                preview
                controlPanel
            }
        }
        .waslaScreen()
        .onAppear {
            engine.refreshControls()
            engine.refreshBatteryAndStorage()
        }
        .onDisappear {
            engine.stopLiveView()
            timerTask?.cancel()
            timer.cancel()
        }
    }

    // MARK: - حالة الاتصال

    private var statusBar: some View {
        HStack(spacing: 12) {
            Label(connectionLabel,
                  systemImage: engine.isConnected
                    ? "dot.radiowaves.left.and.right" : "wifi.slash")
                .font(.caption.weight(.semibold))
                .foregroundStyle(engine.isConnected
                                 ? WaslaTheme.textPrimary : WaslaTheme.warning)
                .lineLimit(1)
            if let battery = engine.connected?.batteryPercent {
                Label("\(battery)%", systemImage: batteryIcon(battery))
                    .font(.caption).lineLimit(1)
            }
            if let storage = engine.connected?.storageDescription {
                Label(storage, systemImage: "sdcard")
                    .font(.caption).lineLimit(1)
                    .foregroundStyle(WaslaTheme.textSecondary)
            }
            Spacer()
            if engine.liveViewActive {
                Text("بث \(String(format: "%.0f", engine.liveViewFPS)) إطار/ث")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(WaslaTheme.accent)
                    .lineLimit(1)
            }
            Button {
                engine.refreshControls()
                engine.refreshBatteryAndStorage()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("تحديث الحالة والتحكمات")
        }
        .padding(.horizontal, 12)
        .background(WaslaTheme.panel)
    }

    private var connectionLabel: String {
        switch engine.state {
        case .connected: return "متصلة"
        case .connecting: return "جارٍ الاتصال…"
        case .discovering: return "جارٍ البحث…"
        case .browsing: return "تصفح البطاقة…"
        case .transferring: return "جارٍ النقل…"
        case .failed: return "خطأ اتصال"
        case .idle: return "غير متصلة"
        }
    }

    private func batteryIcon(_ percent: Int) -> String {
        switch percent {
        case ..<15: return "battery.0percent"
        case ..<40: return "battery.25percent"
        case ..<65: return "battery.50percent"
        case ..<90: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    // MARK: - المعاينة الحية

    private var preview: some View {
        ZStack {
            Color.black
            if let data = engine.liveViewFrameData,
               let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                VStack(spacing: 10) {
                    Image(systemName: engine.canLiveView
                          ? "video" : "video.slash")
                        .font(.largeTitle)
                        .foregroundStyle(WaslaTheme.textSecondary)
                    Text(previewMessage)
                        .font(.callout)
                        .foregroundStyle(WaslaTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            }
            if timer.isRunning {
                Text("\(timer.remainingSeconds)")
                    .font(.system(size: 96, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(radius: 8)
                    .accessibilityLabel("الالتقاط بعد \(timer.remainingSeconds) ثوانٍ")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("shoot-preview")
    }

    private var previewMessage: String {
        if !engine.isConnected {
            return "لا كاميرا متصلة. صِل كاميرتك من شاشة الكاميرا أولًا."
        }
        if engine.connected?.transport == .ftp
            || engine.connected?.transport == .ftps {
            return "اتصال FTP لنقل الملفات فقط، لا بث ولا تحكم. "
                + "استخدم PTP/IP أو USB للتحكم إن أعلنه جسمك."
        }
        if !engine.canLiveView {
            return "هذه الكاميرا أو طريقة الاتصال لم تعلن بثًا مباشرًا "
                + "يفهمه التطبيق، فلا معاينة. الالتقاط والتحكم يظهران "
                + "فقط إن أُعلنا."
        }
        return engine.liveViewActive
            ? "بانتظار أول إطار من الكاميرا…"
            : "البث متوقف. شغّله من زر البث بالأسفل."
    }

    // MARK: - لوحة التحكم

    private var controlPanel: some View {
        ScrollView {
            VStack(spacing: 10) {
                if let message = engine.errorMessage {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(WaslaTheme.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if let message = engine.statusMessage {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(WaslaTheme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                sessionPicker

                if !engine.controls.isEmpty {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 96), spacing: 8)],
                        spacing: 8) {
                        ForEach(engine.controls) { control in
                            controlMenu(control)
                        }
                    }
                } else if engine.isConnected {
                    Text("لم تعلن الكاميرا إعدادات تعريض قابلة للقراءة "
                         + "بهذه الطريقة، فلا تحكمات معروضة.")
                        .font(.caption)
                        .foregroundStyle(WaslaTheme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                timerRow
                actionRow
            }
            .padding(12)
        }
        .background(WaslaTheme.panel)
        .frame(maxHeight: sizeClass == .regular ? .infinity : 340)
    }

    private var sessionPicker: some View {
        Group {
            if sessions.isEmpty {
                Text("لا جلسة مباراة بعد — الالتقاط سيبقى على بطاقة الكاميرا. "
                     + "أنشئ جلسة من شاشة المباراة ليدخلها تلقائيًا.")
                    .font(.caption)
                    .foregroundStyle(WaslaTheme.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 8) {
                    Label("جلسة المباراة", systemImage: "sportscourt")
                        .font(.caption.weight(.semibold)).lineLimit(1)
                    Picker("جلسة المباراة", selection: Binding(
                        get: { session?.id },
                        set: { chosenSessionID = $0 })) {
                        ForEach(sessions) { item in
                            Text(item.name).tag(Optional(item.id))
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(minHeight: 44)
                }
            }
        }
    }

    private func controlMenu(_ control: CameraControlState) -> some View {
        Menu {
            ForEach(control.options) { option in
                Button {
                    engine.setControl(control, raw: option.raw)
                } label: {
                    if option.raw == control.currentRaw {
                        Label(option.label, systemImage: "checkmark")
                    } else {
                        Text(option.label)
                    }
                }
            }
        } label: {
            VStack(spacing: 2) {
                Label(control.kind.arabicName,
                      systemImage: control.kind.icon)
                    .font(.caption2)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(1)
                Text(control.currentLabel ?? "—")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(WaslaTheme.panelElevated)
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .disabled(!control.canChoose)
        .accessibilityIdentifier("shoot-control-\(control.kind.rawValue)")
        .accessibilityLabel(
            "\(control.kind.arabicName): \(control.currentLabel ?? "غير مقروءة")"
            + (control.canChoose ? "" : "، غير قابل للتغيير من هنا"))
    }

    private var timerRow: some View {
        HStack(spacing: 8) {
            Label("المؤقت", systemImage: "timer")
                .font(.caption.weight(.semibold)).lineLimit(1)
            ForEach(SelfTimerState.choices, id: \.self) { seconds in
                Button(seconds == 0 ? "بدون" : "\(seconds)ث") {
                    timer.totalSeconds = seconds
                }
                .font(.caption.weight(.semibold))
                .frame(minWidth: 48, minHeight: 44)
                .background(timer.totalSeconds == seconds
                            ? WaslaTheme.accentSoft : WaslaTheme.panelElevated)
                .foregroundStyle(timer.totalSeconds == seconds
                                 ? WaslaTheme.accent : WaslaTheme.textPrimary)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .disabled(timer.isRunning)
            }
            Spacer()
            if timer.isRunning {
                Button("إلغاء") {
                    timerTask?.cancel()
                    timer.cancel()
                }
                .frame(minHeight: 44)
                .foregroundStyle(WaslaTheme.danger)
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 16) {
            if engine.canLiveView {
                Button {
                    if engine.liveViewActive {
                        engine.stopLiveView()
                    } else {
                        engine.startLiveView()
                    }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: engine.liveViewActive
                              ? "stop.circle" : "play.circle")
                            .font(.title2)
                        Text(engine.liveViewActive ? "إيقاف البث" : "البث")
                            .font(.caption2).lineLimit(1)
                    }
                    .frame(width: 64, height: 64)
                }
                .accessibilityIdentifier("shoot-liveview")
            } else {
                Color.clear.frame(width: 64, height: 64)
            }

            Spacer()

            Button {
                startCapture()
            } label: {
                ZStack {
                    Circle()
                        .stroke(WaslaTheme.textPrimary, lineWidth: 4)
                        .frame(width: 84, height: 84)
                    Circle()
                        .fill(engine.canCapture && !engine.capturing
                              ? WaslaTheme.accent : WaslaTheme.textSecondary)
                        .frame(width: 68, height: 68)
                    if engine.capturing {
                        ProgressView().tint(.white)
                    }
                }
                .frame(width: 96, height: 96)
                .contentShape(Circle())
            }
            .disabled(!engine.canCapture || engine.capturing || timer.isRunning)
            .accessibilityIdentifier("shoot-shutter")
            .accessibilityLabel(engine.canCapture
                                ? "التقاط عن بعد" : "الالتقاط غير معلن من الكاميرا")

            Spacer()

            if engine.canAutofocus {
                Button {
                    engine.autofocus()
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "scope").font(.title2)
                        Text("تركيز").font(.caption2).lineLimit(1)
                    }
                    .frame(width: 64, height: 64)
                }
                .accessibilityIdentifier("shoot-autofocus")
            } else {
                Color.clear.frame(width: 64, height: 64)
            }
        }
    }

    private func startCapture() {
        guard engine.canCapture else { return }
        if timer.totalSeconds == 0 {
            performCapture()
            return
        }
        timer.start(seconds: timer.totalSeconds)
        timerTask?.cancel()
        timerTask = Task { @MainActor in
            while timer.isRunning {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                if timer.tick() {
                    performCapture()
                }
            }
        }
    }

    private func performCapture() {
        let fingerprints: Set<String>
        if let session {
            fingerprints = Set(allPhotos
                .filter { $0.sessionID == session.id }
                .map(\.fingerprint))
        } else {
            fingerprints = []
        }
        engine.capture(session: session,
                       existingFingerprints: fingerprints,
                       modelContext: modelContext)
    }
}
