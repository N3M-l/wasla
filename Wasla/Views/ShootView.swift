import SwiftUI

/// التصوير: حالة الاتصال الحقيقية من محرك المرحلة 03.
/// البث المباشر والتحكم والالتقاط عن بعد مرحلة 09 — حتى تصل،
/// لا معاينة وهمية ولا قيم إعدادات توهم أنها من الكاميرا،
/// وزر الغالق معطّل بشرح صريح. القدرات المعروضة هي ما أعلنته
/// الكاميرا المتصلة نفسها.
/// الواجهة بمرجع المحرر البصري: شريط علوي نحيف أسود ومنطقة معاينة
/// داكنة تملأ المساحة وشريط سفلي مدمج.
struct ShootView: View {
    @ObservedObject var engine: CameraEngine

    var body: some View {
        VStack(spacing: 0) {
            WaslaTopBar(title: "تصوير",
                        subtitle: engine.connected?.displayName ?? "غير متصلة")
            viewfinder
            WaslaHairline()
            bottomBar
        }
        .waslaScreen()
    }

    private var viewfinder: some View {
        ZStack {
            WaslaTheme.panel
            VStack(spacing: 10) {
                Image(systemName: engine.isConnected
                      ? "camera.fill" : "camera.viewfinder")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(WaslaTheme.textSecondary)
                Text(engine.connected?.displayName ?? "غير متصلة")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(explanation)
                    .font(.caption)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 520)
                if let battery = engine.connected?.batteryPercent {
                    Label("البطارية \(battery)%", systemImage: "battery.75")
                        .font(.caption)
                        .foregroundStyle(WaslaTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                if let connected = engine.connected,
                   !connected.capabilities.arabicNames.isEmpty {
                    Text("قدرات أعلنتها الكاميرا: "
                         + connected.capabilities.arabicNames.joined(separator: "، "))
                        .font(.caption)
                        .lineLimit(3)
                } else {
                    Text("صِل كاميرتك من شاشة «كاميرا» لتصفح بطاقتها ونقل صورها إلى جلسة.")
                        .font(.caption)
                        .foregroundStyle(WaslaTheme.textSecondary)
                        .lineLimit(3)
                }
                Text("الغالق معطّل: الالتقاط عن بعد في مرحلة التحكم بالكاميرا (09).")
                    .font(.caption2)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            Button {
                // الالتقاط عن بعد مرحلة 09: لا زر يعمل قبل أوانه.
            } label: {
                Circle()
                    .fill(WaslaTheme.textPrimary.opacity(0.85))
                    .frame(width: 56, height: 56)
                    .overlay(Circle().stroke(WaslaTheme.textSecondary, lineWidth: 3))
                    .opacity(0.45)
            }
            .buttonStyle(.plain)
            .disabled(true)
            .accessibilityLabel("التقاط عن بعد — يأتي في مرحلة التحكم بالكاميرا")
            .accessibilityIdentifier("shoot-shutter")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 76)
        .background(WaslaTheme.panel)
    }

    private var explanation: String {
        if engine.isConnected {
            return "متصلة عبر \(engine.connected?.transport.arabicName ?? ""). "
                + "البث المباشر والتحكم بالإعدادات والالتقاط عن بعد في المرحلة 09، "
                + "ولن تُعرض إلا إن أعلنتها الكاميرا واختُبرت على الجهاز."
        }
        return "محرك الربط جاهز بروتوكوليًا (PTP/IP وFTP وUSB) "
            + "ويحتاج اختبارًا على كاميرتك الفعلية قبل ادعاء الدعم."
    }
}
