import Foundation

/// تحليل FTP النقي (RFC 959 + MLSD من RFC 3659) — بلا شبكة،
/// قابل للاختبار بعيّنات ردود مصنوعة. كاميرات كثيرة (R3 و1D X
/// وبعض Nikon/Sony) ترسل أو تستقبل عبر FTP؛ هنا وَصلة عميل يتصفح
/// وينزّل فقط، لا يرفع ولا يحذف من الكاميرا أبدًا.

struct FTPReply: Equatable, Sendable {
    var code: Int
    var text: String
    var isSuccess: Bool { (200...299).contains(code) }
    var isPreliminary: Bool { (100...199).contains(code) }
}

enum FTPParsing {
    /// سطر رد واحد: «230 نص» نهاية، «230-نص» استمرار متعدد الأسطر.
    static func parseReplyLine(_ line: String) -> (code: Int, isFinal: Bool, text: String)? {
        guard line.count >= 3, let code = Int(line.prefix(3)) else { return nil }
        let rest = line.dropFirst(3)
        if rest.isEmpty { return (code, true, "") }
        guard let separator = rest.first, separator == " " || separator == "-" else {
            return nil
        }
        return (code, separator == " ", String(rest.dropFirst()))
    }

    /// رد PASV:‏ 227 Entering Passive Mode (h1,h2,h3,h4,p1,p2)
    static func parsePASV(_ text: String) -> (host: String, port: Int)? {
        guard let open = text.firstIndex(of: "("),
              let close = text.firstIndex(of: ")"), open < close else { return nil }
        let inside = text[text.index(after: open)..<close]
        let numbers = inside.split(separator: ",").compactMap {
            Int($0.trimmingCharacters(in: .whitespaces))
        }
        guard numbers.count == 6, numbers.allSatisfy({ (0...255).contains($0) }) else {
            return nil
        }
        let host = numbers[0...3].map(String.init).joined(separator: ".")
        return (host, numbers[4] * 256 + numbers[5])
    }

    /// رد EPSV:‏ 229 Entering Extended Passive Mode (|||port|)
    static func parseEPSV(_ text: String) -> Int? {
        guard let open = text.firstIndex(of: "("),
              let close = text.firstIndex(of: ")"), open < close else { return nil }
        let inside = text[text.index(after: open)..<close]
        guard let delimiter = inside.first else { return nil }
        let parts = inside.split(separator: delimiter, omittingEmptySubsequences: false)
        // الصيغة: فارغ، فارغ، فارغ، منفذ، فارغ
        guard parts.count >= 4, let port = Int(parts[3]),
              CameraInputValidation.isValidPort(port) else { return nil }
        return port
    }

    /// سطر MLSD:‏ type=file;size=1234;modify=20261227010101; اسم الملف
    static func parseMLSDLine(_ line: String, directory: String) -> CameraFileInfo? {
        guard let space = line.firstIndex(of: " ") else { return nil }
        let facts = line[..<space]
        let name = String(line[line.index(after: space)...])
            .trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != ".", name != ".." else { return nil }
        var type = ""
        var size: Int64 = 0
        var modified: Date?
        for fact in facts.split(separator: ";") {
            let pair = fact.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            switch pair[0].lowercased() {
            case "type": type = pair[1].lowercased()
            case "size": size = Int64(pair[1]) ?? 0
            case "modify": modified = parseMLSDDate(String(pair[1]))
            default: break
            }
        }
        guard type == "file" else { return nil }
        let path = joinPath(directory, name)
        return CameraFileInfo(
            id: "ftp:\(path)",
            fileName: CameraInputValidation.safeFileName(name),
            fileSize: size,
            format: (name as NSString).pathExtension.uppercased(),
            captureDate: modified)
    }

    /// سطر LIST بصيغة Unix الشائعة عند غياب MLSD:
    /// -rw-r--r-- 1 owner group 12345 Dec 27 01:01 IMG_0001.CR3
    static func parseLISTLine(_ line: String, directory: String) -> CameraFileInfo? {
        let fields = line.split(separator: " ", omittingEmptySubsequences: true)
        guard fields.count >= 9, fields[0].hasPrefix("-") else { return nil }
        guard let size = Int64(fields[4]) else { return nil }
        let name = fields[8...].joined(separator: " ")
        guard !name.isEmpty else { return nil }
        let path = joinPath(directory, name)
        return CameraFileInfo(
            id: "ftp:\(path)",
            fileName: CameraInputValidation.safeFileName(name),
            fileSize: size,
            format: (name as NSString).pathExtension.uppercased(),
            captureDate: nil)
    }

    static func parseMLSDDate(_ raw: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMddHHmmss"
        return formatter.date(from: String(raw.prefix(14)))
    }

    static func joinPath(_ directory: String, _ name: String) -> String {
        if directory.isEmpty || directory == "/" { return "/" + name }
        return directory.hasSuffix("/") ? directory + name : directory + "/" + name
    }

    /// مسار آمن للإرسال للخادم: لا أسطر جديدة (حقن أوامر FTP)
    /// ولا اجتياز فوق الجذر الذي اختاره المستخدم.
    static func isSafeRemotePath(_ path: String) -> Bool {
        guard !path.isEmpty else { return false }
        // رفض كل محارف التحكم (CR/LF وغيرها) ضد حقن أوامر FTP،
        // ورفض مكوّنات الاجتياز فوق الجذر.
        if path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
            return false
        }
        return !path.split(separator: "/").contains("..")
    }
}
