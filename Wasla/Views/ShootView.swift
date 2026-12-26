import SwiftUI

/// التصوير: حالة الاتصال الحقيقية من محرك المرحلة 03.
/// البث المباشر والتحكم والالتقاط عن بعد مرحلة 09 — حتى تصل،
/// لا معاينة وهمية ولا قيم إعدادات توهم أنها من الكاميرا،
/// وزر الغالق معطّل بشرح صريح. القدرات المعروضة هي ما أعلنته
/// الكاميرا المتصلة نفسها.
struct ShootView: View {
    @ObservedObject var engine: CameraEngine

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Rectangle().fill(.black)
                VStack(spacing: 12) {
                    Image(systemName: engine.isConnected
                          ? "camera.fill" : "camera.viewfinder")
                        .font(.system(size: 56))
                    Text(engine.connected?.displayName ?? "غير متصلة")
                        .font(.title3)
                        .lineLimit(1)
                    Text(explanation)
                        .font(.callout).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if let battery = engine.connected?.batteryPercent {
                        Label("البطارية \(battery)%", systemImage: "battery.75")
                            .font(.callout)
                    }
                }
                .foregroundStyle(.white)
                .padding()
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))

            HStack(spacing: 8) {
                if let connected = engine.connected,
                   !connected.capabilities.arabicNames.isEmpty {
                    Text("قدرات أعلنتها الكاميرا: "
                         + connected.capabilities.arabicNames.joined(separator: "، "))
                        .font(.callout)
                        .lineLimit(2)
                } else {
                    Text("صِل كاميرتك من شاشة «الكاميرا» لتصفح بطاقتها ونقل صورها إلى جلسة.")
                        .font(.callout).foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button {
                    // الالتقاط عن بعد مرحلة 09: لا زر يعمل قبل أوانه.
                } label: {
                    Circle().fill(.white).frame(width: 64, height: 64)
                        .overlay(Circle().stroke(.red, lineWidth: 4))
                }
                .disabled(true)
                .accessibilityLabel("التقاط عن بعد — يأتي في مرحلة التحكم بالكاميرا")
                .accessibilityIdentifier("shoot-shutter")
            }
            .frame(minHeight: 64)
        }
        .padding(16)
        .navigationTitle("التصوير")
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
