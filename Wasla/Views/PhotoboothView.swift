import SwiftUI

/// الفوتوبوث: إعدادات المناسبة وشاشة ضيوف.
/// الالتقاط الفعلي غير منفذ بعد (يحتاج كاميرا الجهاز أو كاميرا
/// خارجية — مرحلة لاحقة)، فلا صور بديلة ولا إيهام بنجاح التصوير:
/// زر البدء معطّل مع شرح صريح حتى يُربط مصدر التقاط حقيقي.
struct PhotoboothView: View {
    @State private var eventName = ""
    @State private var shotCount = 3
    @State private var guestMode = false

    var body: some View {
        VStack(spacing: 20) {
            Form {
                Section("المناسبة") {
                    TextField("اسم المناسبة", text: $eventName)
                    Stepper("عدد اللقطات: \(shotCount)", value: $shotCount, in: 3...4)
                }
                Section {
                    Label("الالتقاط الفعلي غير منفذ بعد — يُربط بكاميرا الجهاز أو الكاميرا الخارجية في مرحلة الفوتوبوث، ولن تُعرض صور بديلة.",
                          systemImage: "camera.badge.ellipsis")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxHeight: 300)

            Button {
                guestMode = true
            } label: {
                Label("معاينة شاشة الضيوف", systemImage: "play.circle.fill")
                    .font(.title2)
                    .frame(maxWidth: .infinity, minHeight: 64)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal, 16)

            Spacer()
        }
        .navigationTitle("فوتو بوث")
        .fullScreenCover(isPresented: $guestMode) {
            guestScreen
        }
    }

    private var guestScreen: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 24) {
                Text(eventName.isEmpty ? "فوتو بوث" : eventName)
                    .font(.largeTitle).foregroundStyle(.white)
                Text("الكاميرا غير موصلة بعد — الالتقاط الفعلي يُفعَّل عند ربط كاميرا الجهاز أو الكاميرا الخارجية.")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Button {
                } label: {
                    Text("ابدأ")
                        .font(.title)
                        .lineLimit(1)
                        .frame(maxWidth: 320, minHeight: 84)
                        .padding(.horizontal, 32)
                }
                .buttonStyle(.borderedProminent)
                .disabled(true)
            }
            VStack {
                HStack {
                    Spacer()
                    Button("إغلاق") { guestMode = false }
                        .foregroundStyle(.white)
                        .padding()
                }
                Spacer()
            }
        }
    }
}
