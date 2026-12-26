import SwiftUI

/// الفوتو بوث: شاشة ضيوف بملء الشاشة وزر بدء واحد ضخم،
/// عدّ تنازلي، التقاط متسلسل، شريط صور، مشاركة وطباعة AirPrint.
struct PhotoboothView: View {
    @State private var eventName = ""
    @State private var shotCount = 3
    @State private var guestMode = false
    @State private var countdown: Int?
    @State private var captured: [UIImage] = []
    @State private var strip: UIImage?
    @State private var showShare = false

    var body: some View {
        VStack(spacing: 20) {
            Form {
                Section("المناسبة") {
                    TextField("اسم المناسبة", text: $eventName)
                    Stepper("عدد اللقطات: \(shotCount)", value: $shotCount, in: 3...4)
                }
            }
            .frame(maxHeight: 220)

            Button {
                guestMode = true
            } label: {
                Label("تشغيل شاشة الضيوف", systemImage: "play.circle.fill")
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
                if let strip {
                    Image(uiImage: strip)
                        .resizable().scaledToFit()
                        .frame(maxHeight: 560)
                    HStack(spacing: 16) {
                        Button("إعادة") { self.strip = nil; captured = [] }
                            .buttonStyle(.bordered).controlSize(.large)
                        Button("مشاركة وطباعة") { showShare = true }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    }
                } else if let countdown {
                    Text("\(countdown)")
                        .font(.system(size: 160, weight: .bold))
                        .foregroundStyle(.white)
                } else {
                    Text(eventName.isEmpty ? "فوتو بوث" : eventName)
                        .font(.largeTitle).foregroundStyle(.white)
                    Button {
                        Task { await runSession() }
                    } label: {
                        Text("ابدأ")
                            .font(.title)
                            .frame(width: 260, height: 84)
                    }
                    .buttonStyle(.borderedProminent)
                }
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
        .sheet(isPresented: $showShare) {
            if let strip { ShareSheet(items: [writeTemp(strip)].compactMap { $0 }) }
        }
    }

    /// جلسة تصوير: عدّ تنازلي قبل كل لقطة.
    /// الالتقاط الفعلي من الكاميرا الموصلة أو كاميرا الجهاز يُربط هنا
    /// عبر CameraService عند دمج SDK؛ حاليًا إطار تجريبي بلون متدرج.
    private func runSession() async {
        captured = []
        for _ in 0..<shotCount {
            for n in stride(from: 3, through: 1, by: -1) {
                countdown = n
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
            countdown = nil
            captured.append(placeholderFrame())
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        strip = composeStrip(captured)
    }

    private func placeholderFrame() -> UIImage {
        let size = CGSize(width: 900, height: 675)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.darkGray.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
    }

    private func composeStrip(_ frames: [UIImage]) -> UIImage {
        let width: CGFloat = 900
        let frameHeight: CGFloat = 675
        let footer: CGFloat = 140
        let size = CGSize(width: width, height: frameHeight * CGFloat(frames.count) + footer)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            for (i, frame) in frames.enumerated() {
                frame.draw(in: CGRect(x: 24, y: 24 + CGFloat(i) * frameHeight,
                                      width: width - 48, height: frameHeight - 24))
            }
            let text = eventName.isEmpty ? "وَصلة" : eventName
            (text as NSString).draw(
                at: CGPoint(x: 40, y: size.height - footer + 40),
                withAttributes: [.font: UIFont.boldSystemFont(ofSize: 44),
                                 .foregroundColor: UIColor.black])
        }
    }

    private func writeTemp(_ image: UIImage) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("photobooth-strip.jpg")
        try? image.jpegData(compressionQuality: 0.95)?.write(to: url)
        return url
    }
}
