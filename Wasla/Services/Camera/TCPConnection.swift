import Foundation
import Network

/// اتصال TCP واحد فوق Network.framework بواجهة async/await ومهلات صريحة.
/// يُستخدم لقناتي PTP/IP ولقناتي FTP (تحكم وبيانات).
///
/// أمان: الاتصال بالكاميرا على الشبكة المحلية فقط بتصميم الاستخدام؛
/// لا يُفتح أي منفذ استماع هنا، ولا تُرسل بيانات إلا لعنوان أدخله
/// المستخدم أو اكتُشف عبر Bonjour على شبكته.
final class TCPConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "wasla.tcp")
    private var buffer = Data()
    private let lock = NSLock()
    private(set) var isClosed = false

    init(host: String, port: Int, useTLS: Bool = false) {
        // بلا تقييد واجهة: الكاميرا قد تكون على واي فاي أو شبكة سلكية
        // والآيباد على أي منهما؛ النظام يختار المسار.
        let parameters: NWParameters = useTLS ? .tls : .tcp
        connection = NWConnection(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: UInt16(clamping: port)) ?? .any,
            using: parameters)
    }

    init(endpoint: NWEndpoint, useTLS: Bool = false) {
        let parameters: NWParameters = useTLS ? .tls : .tcp
        connection = NWConnection(to: endpoint, using: parameters)
    }

    func connect(timeout: TimeInterval = 10) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let gate = ResumeGate()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if gate.claim() { continuation.resume() }
                case .failed(let error):
                    if gate.claim() {
                        continuation.resume(throwing: CameraEngineError.connectionFailed(
                            error.localizedDescription))
                    }
                case .cancelled:
                    if gate.claim() {
                        continuation.resume(throwing: CameraEngineError.cancelled)
                    }
                case .waiting(let error):
                    // غالبًا إذن شبكة محلية مرفوض أو لا مسار للكاميرا
                    if gate.claim() {
                        continuation.resume(throwing: CameraEngineError.connectionFailed(
                            error.localizedDescription))
                    }
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                if gate.claim() {
                    self?.close()
                    continuation.resume(throwing: CameraEngineError.timedOut("الاتصال بالكاميرا"))
                }
            }
        }
    }

    /// إرسال بمهلة فعلية: عند انتهائها يُغلق الاتصال ويُرمى
    /// timedOut، فلا تعلّق عملية شبكة بلا رد إلى الأبد.
    func send(_ data: Data, timeout: TimeInterval = 15) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let gate = ResumeGate()
            connection.send(content: data, completion: .contentProcessed { error in
                guard gate.claim() else { return }
                if let error {
                    continuation.resume(throwing: CameraEngineError.connectionFailed(
                        error.localizedDescription))
                } else {
                    continuation.resume()
                }
            })
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                if gate.claim() {
                    self?.close()
                    continuation.resume(
                        throwing: CameraEngineError.timedOut("إرسال للكاميرا"))
                }
            }
        }
    }

    /// إغلاق رشيق: FIN بعد البيانات المرسلة ثم إلغاء، حتى لا
    /// يقطع الإلغاء الفوري نقلًا اكتمل إرساله (قناة بيانات FTP).
    func closeGracefully() {
        connection.send(content: nil, contentContext: .finalMessage,
                        isComplete: true,
                        completion: .contentProcessed { [weak self] _ in
                            self?.close()
                        })
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.close()
        }
    }

    /// قراءة أي كمية متاحة (حتى حد أقصى) — لقناة بيانات FTP.
    func receive(maximum: Int = 262_144) async throws -> Data {
        if let chunk = takeFromBuffer(maximum: maximum) { return chunk }
        return try await receiveFromNetwork(maximum: maximum)
    }

    /// قراءة عدد بايتات دقيق مع مهلة — لحزم PTP/IP.
    func receiveExact(_ count: Int, timeout: TimeInterval = 15) async throws -> Data {
        var result = Data()
        while result.count < count {
            if let chunk = takeFromBuffer(maximum: count - result.count) {
                result.append(chunk)
                continue
            }
            let chunk = try await withTimeout(timeout, stage: "قراءة رد الكاميرا") {
                try await self.receiveFromNetwork(maximum: 262_144)
            }
            if chunk.isEmpty {
                throw CameraEngineError.connectionFailed("أغلقت الكاميرا الاتصال فجأة")
            }
            lock.lock()
            buffer.append(chunk)
            lock.unlock()
        }
        return result
    }

    /// قراءة سطر منتهٍ بـ CRLF — لردود FTP. حد طول صارم ضد ردود شاذة.
    func receiveLine(timeout: TimeInterval = 15) async throws -> String {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            lock.lock()
            if let range = buffer.range(of: Data([0x0D, 0x0A])) {
                let line = buffer.subdata(in: 0..<range.lowerBound)
                buffer.removeSubrange(0..<range.upperBound)
                lock.unlock()
                return String(decoding: line, as: UTF8.self)
            }
            let buffered = buffer.count
            lock.unlock()
            guard buffered <= 8192 else {
                throw CameraEngineError.protocolError("سطر رد FTP طويل غير معقول")
            }
            guard Date() < deadline else {
                throw CameraEngineError.timedOut("قراءة رد FTP")
            }
            let chunk = try await receiveFromNetwork(
                maximum: 8192,
                timeout: max(0.1, deadline.timeIntervalSinceNow))
            if chunk.isEmpty {
                throw CameraEngineError.connectionFailed("أُغلق اتصال FTP فجأة")
            }
            lock.lock()
            buffer.append(chunk)
            lock.unlock()
        }
    }

    func close() {
        lock.lock()
        isClosed = true
        lock.unlock()
        connection.stateUpdateHandler = nil
        connection.cancel()
    }

    private func takeFromBuffer(maximum: Int) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard !buffer.isEmpty else { return nil }
        let count = min(maximum, buffer.count)
        let chunk = buffer.subdata(in: 0..<count)
        buffer.removeSubrange(0..<count)
        return chunk
    }

    /// قراءة بمهلة فعلية على مستوى الاستمرارية نفسها: صمت
    /// الطرف الآخر لا يعلّق القراءة بلا نهاية.
    private func receiveFromNetwork(maximum: Int,
                                    timeout: TimeInterval = 15) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            let gate = ResumeGate()
            connection.receive(minimumIncompleteLength: 1, maximumLength: maximum) {
                data, _, isComplete, error in
                guard gate.claim() else { return }
                if let error {
                    continuation.resume(throwing: CameraEngineError.connectionFailed(
                        error.localizedDescription))
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if isComplete {
                    continuation.resume(returning: Data())
                } else {
                    continuation.resume(returning: Data())
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                if gate.claim() {
                    self?.close()
                    continuation.resume(
                        throwing: CameraEngineError.timedOut("قراءة رد الكاميرا"))
                }
            }
        }
    }
}

/// بوابة استئناف مرة واحدة لاستمراريات الشبكة.
final class ResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false
    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}

/// مهلة لأي عملية async: عند الانتهاء يُلغى العمل وتُرمى timedOut.
func withTimeout<T: Sendable>(_ seconds: TimeInterval, stage: String,
                              operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw CameraEngineError.timedOut(stage)
        }
        guard let result = try await group.next() else {
            throw CameraEngineError.timedOut(stage)
        }
        group.cancelAll()
        return result
    }
}
