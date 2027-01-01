#if DEBUG
import Foundation

/// سجل تشخيصي مترابط لإيماءة سحب واحدة (بناء تشخيصي 16).
/// يعمل فقط في جلسة اختبار الواجهة الاصطناعية، ويُجمّع الأحداث
/// في الذاكرة أثناء السحب ثم يسلّمها نصًا واحدًا عند انتهائه،
/// حتى لا تعتمد الأدلة على طباعة قد لا تصل سجل CI.
/// لا يدخل Release إطلاقًا (الملف كله داخل DEBUG).
@MainActor
final class DiagGestureLog {
    private(set) var completedCount = 0
    private(set) var lastCompletedLog = ""
    private var events: [String] = []
    private var startUptime: TimeInterval = 0
    private var gestureTag = ""
    private var active = false

    func begin(gesture: UUID, exposure: Double, contrast: Double,
               highlights: Double, gradingShadowsStrength: Double) {
        events = []
        startUptime = ProcessInfo.processInfo.systemUptime
        gestureTag = String(gesture.uuidString.prefix(8))
        active = true
        record("begin", "exp=\(fmt(exposure)) con=\(fmt(contrast)) hi=\(fmt(highlights)) gsh=\(fmt(gradingShadowsStrength))")
    }

    func record(_ kind: String, _ fields: String = "") {
        guard active, events.count < 300 else { return }
        let ms = Int((ProcessInfo.processInfo.systemUptime - startUptime) * 1000)
        events.append("\(events.count) t=\(ms)ms \(kind) \(fields)")
    }

    /// يختم الإيماءة ويعيد النص الكامل. يُستدعى بعد انتهاء السحب.
    @discardableResult
    func finish(counter: Int, readiness: Bool) -> String {
        guard active else { return lastCompletedLog }
        record("end", "counter=\(counter) readiness=\(readiness)")
        active = false
        completedCount += 1
        lastCompletedLog = "DIAG16 gesture=\(gestureTag) seq=\(completedCount)\n"
            + events.joined(separator: "\n")
        return lastCompletedLog
    }

    private func fmt(_ value: Double) -> String {
        String(format: "%.3f", value)
    }
}

/// بصمة محتوى خفيفة لإطار معالجة، تُحسب خارج الخيط الرئيسي.
enum DiagFrameHash {
    static func sampledFNV(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        let stride = max(1, data.count / 4096)
        var index = 0
        while index < data.count {
            hash ^= UInt64(data[index])
            hash &*= 0x100000001b3
            index += stride
        }
        return String(format: "%016llx", hash)
    }

    /// عدد البايتات المختلفة بعينة متباعدة بين لقطتين.
    static func sampledDiffCount(_ a: Data, _ b: Data) -> Int {
        let count = min(a.count, b.count)
        guard count > 0 else { return -1 }
        let stride = max(1, count / 4096)
        var diff = 0
        var index = 0
        while index < count {
            if a[index] != b[index] { diff += 1 }
            index += stride
        }
        return diff
    }
}
#endif
