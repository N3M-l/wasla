import Foundation

/// عميل FTP/FTPS للتصفح والتنزيل فقط — لا رفع ولا حذف ولا إعادة تسمية
/// على الكاميرا. FTPS هنا ضمني (TLS من أول اتصال، منفذ 990 غالبًا)؛
/// FTPS الصريح (AUTH TLS على منفذ 21) غير منفذ لأن Network.framework
/// لا ترقّي اتصالًا قائمًا إلى TLS، ويُقال ذلك للمستخدم بصراحة.
/// FTP العادي غير مشفر: كلمة المرور والصور تسافر مكشوفة على الشبكة
/// المحلية، والواجهة تحذّر قبل استخدامه.
final class FTPClient: @unchecked Sendable {
    private var control: TCPConnection?
    private var host: String = ""
    private var useTLS = false
    private(set) var supportsMLSD = false
    private(set) var serverBanner: String = ""

    var isConnected: Bool { control != nil }

    func connect(host: String, port: Int, useTLS: Bool,
                 username: String, password: String) async throws -> ConnectedCameraInfo {
        guard CameraInputValidation.isValidHost(host) else {
            throw CameraEngineError.invalidHost(host)
        }
        guard CameraInputValidation.isValidPort(port) else {
            throw CameraEngineError.invalidPort(port)
        }
        // حقن أوامر FTP عبر أسطر جديدة في الاعتماد مرفوض قبل أي إرسال
        guard FTPParsing.isSafeRemotePath(username),
              !password.contains("\r"), !password.contains("\n") else {
            throw CameraEngineError.protocolError("اسم مستخدم أو كلمة مرور تحتوي أسطرًا جديدة")
        }
        disconnect()
        self.host = host
        self.useTLS = useTLS

        let connection = TCPConnection(host: host, port: port, useTLS: useTLS)
        control = connection
        do {
            try await connection.connect(timeout: 10)
            let greeting = try await readReply()
            guard greeting.isSuccess else {
                throw CameraEngineError.connectionFailed(greeting.text)
            }
            serverBanner = greeting.text

            let userReply = try await command("USER \(username)")
            if userReply.code == 331 {
                let passReply = try await command("PASS \(password)")
                guard passReply.isSuccess else {
                    throw CameraEngineError.authenticationFailed
                }
            } else if !userReply.isSuccess {
                throw CameraEngineError.authenticationFailed
            }

            // نوع النقل ثنائي دائمًا: صور RAW لا تُفسد بترجمة أسطر
            _ = try await command("TYPE I")
            if let features = try? await command("FEAT") {
                supportsMLSD = features.text.uppercased().contains("MLSD")
            }

            return ConnectedCameraInfo(
                displayName: host,
                manufacturer: nil, model: nil, serialNumber: nil,
                firmwareVersion: nil,
                transport: useTLS ? .ftps : .ftp, host: host,
                capabilities: [.browseCard, .fileTransfer],
                batteryPercent: nil, storageDescription: nil)
        } catch {
            disconnect()
            throw error
        }
    }

    func disconnect() {
        if let control {
            Task { try? await control.send(Data("QUIT\r\n".utf8)) }
        }
        control?.close()
        control = nil
    }

    /// تصفح مجلد واحد على الخادم (الافتراضي الجذر). المجلدات الفرعية
    /// تُتصفح بطلب صريح من المستخدم، لا زحف تلقائي شامل.
    func listFiles(directory: String = "/") async throws -> [CameraFileInfo] {
        guard control != nil else { throw CameraEngineError.notConnected }
        guard FTPParsing.isSafeRemotePath(directory) else {
            throw CameraEngineError.protocolError("مسار مجلد غير آمن")
        }
        let data = try await openDataConnection()
        defer { data.close() }
        let verb = supportsMLSD ? "MLSD" : "LIST"
        let reply = try await command("\(verb) \(directory)")
        guard reply.isPreliminary || reply.isSuccess else {
            throw CameraEngineError.protocolError(reply.text)
        }
        var listing = Data()
        while true {
            if Task.isCancelled { throw CameraEngineError.cancelled }
            let chunk = try await data.receive()
            if chunk.isEmpty { break }
            listing.append(chunk)
            guard listing.count <= 16 * 1024 * 1024 else {
                throw CameraEngineError.protocolError("قائمة ملفات FTP ضخمة غير معقولة")
            }
        }
        let final = try await readReply()
        guard final.isSuccess else {
            throw CameraEngineError.protocolError(final.text)
        }
        let text = String(decoding: listing, as: UTF8.self)
        let lines = text.split(separator: "\n").map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
        }
        let files = lines.compactMap { line in
            supportsMLSD
                ? FTPParsing.parseMLSDLine(line, directory: directory)
                : FTPParsing.parseLISTLine(line, directory: directory)
        }
        return files.filter(\.isImage)
            .sorted { ($0.captureDate ?? .distantPast) > ($1.captureDate ?? .distantPast) }
    }

    /// تنزيل ملف إلى القرص على دفعات مع تحقق الحجم المعلن إن عُرف.
    func download(file: CameraFileInfo, to destination: URL,
                  progress: @escaping @Sendable (Int64, Int64) -> Void = { _, _ in })
        async throws {
        guard control != nil else { throw CameraEngineError.notConnected }
        guard file.id.hasPrefix("ftp:") else {
            throw CameraEngineError.protocolError("معرّف ملف FTP غير صالح")
        }
        let path = String(file.id.dropFirst(4))
        guard FTPParsing.isSafeRemotePath(path) else {
            throw CameraEngineError.protocolError("مسار ملف غير آمن")
        }
        let data = try await openDataConnection()
        defer { data.close() }
        let reply = try await command("RETR \(path)")
        guard reply.isPreliminary || reply.isSuccess else {
            throw CameraEngineError.transferFailed(name: file.fileName, reason: reply.text)
        }
        try? FileManager.default.removeItem(at: destination)
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        var received: Int64 = 0
        do {
            while true {
                if Task.isCancelled { throw CameraEngineError.cancelled }
                let chunk = try await data.receive()
                if chunk.isEmpty { break }
                try handle.write(contentsOf: chunk)
                received += Int64(chunk.count)
                progress(received, file.fileSize)
            }
            try handle.close()
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        let final = try await readReply()
        guard final.isSuccess else {
            try? FileManager.default.removeItem(at: destination)
            throw CameraEngineError.transferFailed(name: file.fileName, reason: final.text)
        }
        if file.fileSize > 0, received != file.fileSize {
            try? FileManager.default.removeItem(at: destination)
            throw CameraEngineError.sizeMismatch(
                name: file.fileName, expected: file.fileSize, received: received)
        }
    }

    // MARK: - داخلي

    private func command(_ text: String) async throws -> FTPReply {
        guard let control else { throw CameraEngineError.notConnected }
        try await control.send(Data((text + "\r\n").utf8))
        return try await readReply()
    }

    /// قراءة رد كامل متعدد الأسطر: يستمر حتى سطر «NNN » بنفس الرمز.
    private func readReply() async throws -> FTPReply {
        guard let control else { throw CameraEngineError.notConnected }
        var code: Int?
        var texts: [String] = []
        while true {
            let line = try await control.receiveLine()
            if let parsed = FTPParsing.parseReplyLine(line) {
                if code == nil { code = parsed.code }
                texts.append(parsed.text)
                if parsed.isFinal, parsed.code == code {
                    return FTPReply(code: parsed.code,
                                    text: texts.joined(separator: "\n"))
                }
            } else {
                texts.append(line)
            }
            guard texts.count <= 100 else {
                throw CameraEngineError.protocolError("رد FTP متعدد الأسطر بلا نهاية")
            }
        }
    }

    /// وضع خامل PASV/EPSV: الكاميرا تستمع ونحن نتصل — لا منافذ استماع عندنا.
    private func openDataConnection() async throws -> TCPConnection {
        // EPSV أولًا (أبسط وأصدق مع NAT)، ثم PASV احتياطًا
        if let reply = try? await command("EPSV"), reply.isSuccess,
           let port = FTPParsing.parseEPSV(reply.text) {
            let data = TCPConnection(host: host, port: port, useTLS: useTLS)
            try await data.connect(timeout: 10)
            return data
        }
        let reply = try await command("PASV")
        guard reply.isSuccess, let endpoint = FTPParsing.parsePASV(reply.text) else {
            throw CameraEngineError.protocolError("رفض الخادم الوضع الخامل PASV/EPSV")
        }
        // لا نتبع عنوانًا غريبًا يعلنه الخادم بعيدًا عن مضيف التحكم:
        // حماية من إعادة توجيه الاتصال لجهة ثالثة على الشبكة.
        let dataHost = endpoint.host == host || CameraInputValidation.isPrivateIPv4(endpoint.host)
            ? endpoint.host : host
        let data = TCPConnection(host: dataHost, port: endpoint.port, useTLS: useTLS)
        try await data.connect(timeout: 10)
        return data
    }
}
