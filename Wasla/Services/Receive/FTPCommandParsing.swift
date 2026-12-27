import Foundation

/// تحليل أوامر FTP الواردة وآلة حالة الجلسة — منطق نقي بلا شبكة.
///
/// خادم الاستقبال يدعم عمدًا مجموعة صغيرة فقط:
/// USER/PASS/PWD/CWD/TYPE/PASV/EPSV/STOR/QUIT، وكل أمر آخر
/// (RETR/DELE/LIST/FEAT/AUTH/...) يُرفض صراحة بـ 502 — لا قراءة
/// ولا حذف ولا تصفح من الشبكة، الاستقبال فقط.
///
/// تنبيه صدق: بعض الكاميرات والعملاء يرسلون FEAT أو SYST أو
/// OPTS UTF8 ON قبل النقل ويتحملون 502 عادة، لكن سلوك كل جسم
/// (R3/R6/1D X Mark II/5D Mark IV) لا يُعرف إلا باختبار فعلي
/// على الكاميرا؛ إن توقف جسم عند 502 فالتوسعة قرار تكامل لاحق
/// بوعي، لا افتراض هنا.

/// أمر FTP محلل. الوسيط يحفظ حالة أحرفه كما أُرسل.
enum FTPCommand: Equatable, Sendable {
    case user(String)
    case pass(String)
    case pwd
    case cwd(String)
    case type(String)
    case pasv
    /// وسيط EPSV اختياري: nil أو "1" لIPv4، و"2" لIPv6 (يُرفض).
    case epsv(String?)
    case stor(String)
    case quit
    /// أي فعل آخر — يُرفض صراحة في آلة الحالة، لا يُتجاهل.
    case unknown(verb: String)
}

enum FTPCommandParseError: Error, Equatable, Sendable {
    case emptyLine
    case lineTooLong
    case controlCharacters
    case invalidVerb
    case missingArgument(verb: String)
    case unexpectedArgument(verb: String)

    /// رمز رد FTP المناسب لخطأ التحليل.
    var replyCode: Int {
        switch self {
        case .missingArgument, .unexpectedArgument: return 501
        case .emptyLine, .lineTooLong, .controlCharacters, .invalidVerb: return 500
        }
    }
}

enum FTPCommandParser {
    /// حد طول سطر الأمر بالبايت — أطول اسم ملف مشروع مع الفعل
    /// يقع تحته بكثير، وما فوقه شذوذ أو هجوم.
    static let maxLineBytes = 1024

    /// تحليل سطر واحد بلا CRLF (يُحتمل وجودها فيُزال).
    static func parse(line rawLine: String) -> Result<FTPCommand, FTPCommandParseError> {
        var line = rawLine
        // CRLF عنقود حرفي واحد في Swift، فيُزال كوحدة قبل المفرد.
        while line.hasSuffix("\r\n") || line.hasSuffix("\r")
                || line.hasSuffix("\n") {
            line.removeLast()
        }
        guard line.utf8.count <= maxLineBytes else { return .failure(.lineTooLong) }
        if line.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
            return .failure(.controlCharacters)
        }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return .failure(.emptyLine) }

        let verb: String
        let argument: String?
        if let space = trimmed.firstIndex(of: " ") {
            verb = String(trimmed[..<space]).uppercased()
            let rest = String(trimmed[trimmed.index(after: space)...])
                .trimmingCharacters(in: .whitespaces)
            argument = rest.isEmpty ? nil : rest
        } else {
            verb = trimmed.uppercased()
            argument = nil
        }
        guard (2...8).contains(verb.count),
              verb.unicodeScalars.allSatisfy({ CharacterSet.uppercaseLetters.contains($0) })
        else { return .failure(.invalidVerb) }

        func requiredArgument() -> Result<String, FTPCommandParseError> {
            guard let argument else { return .failure(.missingArgument(verb: verb)) }
            return .success(argument)
        }
        func noArgument() -> Result<Void, FTPCommandParseError> {
            argument == nil ? .success(()) : .failure(.unexpectedArgument(verb: verb))
        }

        switch verb {
        case "USER":
            return requiredArgument().map { .user($0) }
        case "PASS":
            return requiredArgument().map { .pass($0) }
        case "PWD":
            return noArgument().map { .pwd }
        case "CWD":
            return requiredArgument().map { .cwd($0) }
        case "TYPE":
            return requiredArgument().map { .type($0.uppercased()) }
        case "PASV":
            return noArgument().map { .pasv }
        case "EPSV":
            return .success(.epsv(argument))
        case "STOR":
            return requiredArgument().map { .stor($0) }
        case "QUIT":
            // وسيط QUIT النصي مسموح في RFC 959 ويُتجاهل.
            return .success(.quit)
        default:
            return .success(.unknown(verb: verb))
        }
    }
}

/// مسار افتراضي داخل الجلسة: مجلدات وهمية للتوافق مع الكاميرات
/// التي ترسل CWD قبل STOR. لا يقابل أي مجلد حقيقي على القرص،
/// واسم الملف وحده هو ما يُحفظ. الاجتياز فوق الجذر مرفوض.
enum FTPVirtualPath {
    /// حلّ وسيط CWD نسبة للمجلد الحالي. nil يعني هروبًا فوق
    /// الجذر أو مسارًا غير آمن.
    static func resolve(current: String, argument: String) -> String? {
        let trimmed = argument.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.contains("\\") else { return nil }
        var components: [String] = trimmed.hasPrefix("/")
            ? []
            : current.split(separator: "/").map(String.init)
        for part in trimmed.split(separator: "/", omittingEmptySubsequences: true) {
            switch part {
            case ".":
                continue
            case "..":
                guard !components.isEmpty else { return nil }
                components.removeLast()
            default:
                guard part.utf8.count <= 255 else { return nil }
                components.append(String(part))
            }
        }
        return components.isEmpty ? "/" : "/" + components.joined(separator: "/")
    }

    /// رد PWD بصيغة RFC 959 مع مضاعفة علامات الاقتباس الداخلية.
    static func pwdReplyText(path: String) -> String {
        let escaped = path.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\" is the current directory"
    }

    /// رد PASV:‏ 227 Entering Passive Mode (h1,h2,h3,h4,p1,p2)
    /// nil لعنوان ليس IPv4 صالحًا أو منفذ خارج النطاق.
    static func pasvReplyText(ipv4Address: String, port: Int) -> String? {
        guard CameraInputValidation.isIPv4(ipv4Address),
              CameraInputValidation.isValidPort(port) else { return nil }
        let octets = ipv4Address.split(separator: ".").joined(separator: ",")
        return "Entering Passive Mode (\(octets),\(port / 256),\(port % 256))"
    }

    /// رد EPSV:‏ 229 Entering Extended Passive Mode (|||port|)
    static func epsvReplyText(port: Int) -> String? {
        guard CameraInputValidation.isValidPort(port) else { return nil }
        return "Entering Extended Passive Mode (|||\(port)|)"
    }
}

/// رد FTP واحد: رمز ونص إنجليزي قياسي (الكاميرات تقرأ الرمز).
struct FTPReplyText: Equatable, Sendable {
    var code: Int
    var text: String
    var wireFormat: String { "\(code) \(text)\r\n" }
}

/// حالة جلسة تحكم واحدة — تُعدّلها آلة الحالة النقية، ويملكها
/// الخادم لكل اتصال.
struct FTPSessionState: Equatable, Sendable {
    var pendingUsername: String?
    var isAuthenticated: Bool = false
    var currentDirectory: String = "/"
    var failedAuthAttempts: Int = 0
    /// مستمع بيانات سلبي جاهز (يضبطه الخادم عند نجاح PASV/EPSV،
    /// ويُستهلك بعد كل STOR).
    var hasPassiveListener: Bool = false
    /// نقل جارٍ الآن — يمنع STOR/PASV متزامنًا على نفس الجلسة.
    var isTransferring: Bool = false

    init() {}
}

/// إجراء يطلبه منطق الجلسة من الخادم بعد الرد (أو بدلًا عنه).
enum FTPSessionAction: Equatable, Sendable {
    case none
    /// افتح مستمع بيانات سلبيًا؛ الخادم يركّب رد 227/229 عند
    /// الجاهزية أو 425 عند الفشل.
    case openPassiveListener(useEPSV: Bool)
    /// ابدأ استقبال ملف بهذا الاسم المطهّر؛ الخادم يرسل 150
    /// ثم 226/426/552 بحسب النتيجة الفعلية.
    case beginStore(fileName: String, kind: ReceiveFileKind)
    /// أغلق اتصال التحكم بعد إرسال الرد.
    case closeConnection
}

struct FTPSessionOutcome: Equatable, Sendable {
    /// nil يعني أن الخادم يركّب الرد بعد تنفيذ الإجراء.
    var reply: FTPReplyText?
    var action: FTPSessionAction
}

/// آلة حالة جلسة FTP — نقية وقابلة للاختبار دون شبكة.
/// بيانات الدخول والسياسة تأتي من إعداد الخادم، لا من الكود.
enum FTPSessionLogic {

    static func handle(command: FTPCommand,
                       state: inout FTPSessionState,
                       configuration: FTPServerConfiguration) -> FTPSessionOutcome {
        switch command {
        case .unknown:
            return outcome(502, "Command not implemented")
        case .quit:
            return FTPSessionOutcome(
                reply: FTPReplyText(code: 221, text: "Goodbye"),
                action: .closeConnection)
        case .user(let username):
            // USER جديد يبدأ مصادقة جديدة دائمًا ويلغي أي دخول سابق.
            state.pendingUsername = username
            state.isAuthenticated = false
            // 331 مهما كان الاسم: لا تسريب لوجود اسم المستخدم.
            return outcome(331, "Password required")
        case .pass(let password):
            guard let username = state.pendingUsername else {
                return outcome(503, "Login with USER first")
            }
            state.pendingUsername = nil
            let matched = ReceiveLogic.credentialsMatch(
                providedUsername: username, providedPassword: password,
                expectedUsername: configuration.username,
                expectedPassword: configuration.password)
            if matched {
                state.isAuthenticated = true
                state.failedAuthAttempts = 0
                return outcome(230, "Login successful")
            }
            state.isAuthenticated = false
            state.failedAuthAttempts += 1
            if state.failedAuthAttempts >= configuration.maxAuthAttempts {
                return FTPSessionOutcome(
                    reply: FTPReplyText(code: 421,
                                        text: "Too many failed login attempts"),
                    action: .closeConnection)
            }
            return outcome(530, "Login incorrect")
        case .pwd, .cwd, .type, .pasv, .epsv, .stor:
            guard state.isAuthenticated else {
                return outcome(530, "Not logged in")
            }
            return handleAuthenticated(command: command, state: &state,
                                       configuration: configuration)
        }
    }

    private static func handleAuthenticated(
        command: FTPCommand,
        state: inout FTPSessionState,
        configuration: FTPServerConfiguration
    ) -> FTPSessionOutcome {
        switch command {
        case .pwd:
            return FTPSessionOutcome(
                reply: FTPReplyText(
                    code: 257,
                    text: FTPVirtualPath.pwdReplyText(path: state.currentDirectory)),
                action: .none)
        case .cwd(let argument):
            guard let resolved = FTPVirtualPath.resolve(
                current: state.currentDirectory, argument: argument) else {
                return outcome(550, "Failed to change directory")
            }
            state.currentDirectory = resolved
            return outcome(250, "Directory successfully changed")
        case .type(let typeArgument):
            // I ثنائي، A/A N نصي، L 8 بايتات: البيانات تُحفظ كما
            // وصلت بايتًا ببايت في كل الحالات، فلا ترجمة أسطر
            // تفسد صورة. غيرها مرفوض صراحة.
            switch typeArgument {
            case "I", "A", "A N", "L 8":
                return outcome(200, "Type set")
            default:
                return outcome(504, "Unknown TYPE")
            }
        case .pasv:
            guard !state.isTransferring else {
                return outcome(450, "Transfer already in progress")
            }
            state.hasPassiveListener = true
            return FTPSessionOutcome(reply: nil,
                                     action: .openPassiveListener(useEPSV: false))
        case .epsv(let argument):
            guard !state.isTransferring else {
                return outcome(450, "Transfer already in progress")
            }
            switch argument {
            case nil, "1":
                state.hasPassiveListener = true
                return FTPSessionOutcome(reply: nil,
                                         action: .openPassiveListener(useEPSV: true))
            case "2":
                return outcome(522, "Network protocol not supported, use (1)")
            default:
                return outcome(501, "Invalid EPSV argument")
            }
        case .stor(let rawName):
            guard !state.isTransferring else {
                return outcome(450, "Transfer already in progress")
            }
            guard state.hasPassiveListener else {
                return outcome(425, "Use PASV or EPSV first")
            }
            // الحجم مجهول قبل النقل؛ يُفرض الحد أثناء الاستقبال.
            // معلومة محمية/مقيّمة لا تصل عبر FTP، ففلتر يتطلبها
            // يرفض هنا صراحة بدل قبول بلا تحقق.
            let decision = ReceiveLogic.decide(
                candidate: ReceiveCandidate(fileName: rawName),
                policy: configuration.policy)
            switch decision {
            case .accept(let kind, let sanitizedName):
                return FTPSessionOutcome(
                    reply: nil,
                    action: .beginStore(fileName: sanitizedName, kind: kind))
            case .reject:
                return outcome(550, "File not accepted")
            }
        case .user, .pass, .quit, .unknown:
            // لا تصل هنا: عولجت في handle قبل فحص المصادقة.
            return outcome(500, "Syntax error")
        }
    }

    private static func outcome(_ code: Int, _ text: String) -> FTPSessionOutcome {
        FTPSessionOutcome(reply: FTPReplyText(code: code, text: text), action: .none)
    }
}
