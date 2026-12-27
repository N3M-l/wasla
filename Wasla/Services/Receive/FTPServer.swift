import Foundation
import Network

/// خادم FTP داخل التطبيق لاستقبال الصور أثناء التصوير — المرحلة 04.
///
/// الكاميرا (R3/R6/1D X Mark II/5D Mark IV وغيرها) ترسل بـ FTP إلى
/// عنوان الآيفون/الآيباد ومنفذه، والخادم يستقبل STOR فقط: لا قراءة
/// ولا حذف ولا تصفح من الشبكة، وكل أمر خارج المجموعة المدعومة
/// يُرفض صراحة بـ 502 (انظر FTPCommandParsing).
///
/// حدود صدق لا تُخفى:
/// - FTP غير مشفر إطلاقًا: اسم المستخدم وكلمة المرور والصور تعبر
///   الشبكة المحلية مكشوفة لأي متنصت عليها. كلمة المرور المولدة
///   القوية تمنع الدخول العشوائي ولا تمنع التنصت؛ الشبكة الموثوقة
///   أو نقطة اتصال الكاميرا المباشرة هي الحماية الفعلية. لا FTPS
///   هنا لأن شهادة TLS موثوقة داخل تطبيق iOS للكاميرات غير عملية.
/// - يعمل في المقدمة فقط: iOS يوقف الاستماع عند تعليق التطبيق في
///   الخلفية، فالاستقبال أثناء التعديل ممكن ما دام التطبيق مفتوحًا،
///   ولا وعد باستقبال والتطبيق مغلق أو الشاشة مقفلة طويلًا.
/// - إذن «الشبكة المحلية» في iOS مطلوب، وبدونه يفشل الاستماع أو
///   الاتصال؛ الواجهة تشرح ذلك للمستخدم.
/// - المنفذ الافتراضي 2121 لا 21: ربط المنافذ دون 1024 من تطبيق
///   iOS غير مُتحقق منه على جهاز، وضبط المنفذ في الكاميرا يختلف
///   باختلاف الجسم — يُتحقق منه على كل كاميرا فعلية قبل أي ادعاء.
/// - لا كاميرا «مدعومة» بهذا الكود وحده: الدعم يثبت بإرسال فعلي
///   من الجسم نفسه ووصول الملف كاملًا ببصمة سليمة.

/// إعداد خادم الاستقبال. كلمة المرور تأتي من توليد آمن
/// (`ReceiveLogic.generatePassword`) أو ضبط المستخدم وتُحفظ في
/// Keychain عند التكامل — لا قيمة افتراضية ولا نص في الكود أبدًا.
struct FTPServerConfiguration: Equatable, Sendable {
    var username: String
    var password: String
    var port: UInt16
    var policy: ReceivePolicy
    /// حد اتصالات تحكم متزامنة (كاميرا واحدة عادة، وهامش لإعادة
    /// اتصال متداخلة). ما فوق الحد يُرفض بـ 421.
    var maxConcurrentConnections: Int
    /// محاولات دخول فاشلة قبل قطع الاتصال.
    var maxAuthAttempts: Int
    /// خمول اتصال التحكم قبل قطعه.
    var idleTimeoutSeconds: TimeInterval
    /// صمت قناة البيانات (انتظار اتصالها أو توقف البايتات) قبل
    /// إلغاء النقل وحذف الملف المؤقت الناقص.
    var dataTimeoutSeconds: TimeInterval

    init(username: String, password: String, port: UInt16 = 2121,
         policy: ReceivePolicy = ReceivePolicy(),
         maxConcurrentConnections: Int = 2,
         maxAuthAttempts: Int = 3,
         idleTimeoutSeconds: TimeInterval = 120,
         dataTimeoutSeconds: TimeInterval = 30) {
        self.username = username
        self.password = password
        self.port = port
        self.policy = policy
        self.maxConcurrentConnections = maxConcurrentConnections
        self.maxAuthAttempts = maxAuthAttempts
        self.idleTimeoutSeconds = idleTimeoutSeconds
        self.dataTimeoutSeconds = dataTimeoutSeconds
    }

    /// تحقق نقي قبل التشغيل — رسالة عربية أو nil إن كان صالحًا.
    func validationError() -> String? {
        guard ReceiveLogic.isValidUsername(username) else {
            return "اسم مستخدم الاستقبال غير صالح: 3 إلى 32 محرفًا من حروف وأرقام ونقطة وشرطة."
        }
        guard ReceiveLogic.isValidPassword(password) else {
            return "كلمة مرور الاستقبال غير صالحة: 8 إلى 64 محرفًا بلا مسافات."
        }
        guard port != 0 else {
            return "منفذ الاستقبال يجب أن يكون رقمًا محددًا تعرفه الكاميرا، لا صفرًا."
        }
        guard policy.maxFileSizeBytes > 0 else {
            return "حد حجم الملف في سياسة الاستقبال يجب أن يكون أكبر من صفر."
        }
        guard (1...8).contains(maxConcurrentConnections) else {
            return "حد الاتصالات المتزامنة يجب أن يكون بين 1 و8."
        }
        guard (1...10).contains(maxAuthAttempts) else {
            return "حد محاولات الدخول يجب أن يكون بين 1 و10."
        }
        guard idleTimeoutSeconds > 0, dataTimeoutSeconds > 0 else {
            return "مهلات الخمول والبيانات يجب أن تكون أكبر من صفر."
        }
        return nil
    }
}

/// ملف اكتمل استقباله وسُلّم عبر الحدث. ملكية الملف المؤقت تنتقل
/// للمستقبِل: ينقله لجلسة المباراة (طابور الاستقبال ثم
/// SessionImporter) أو يحذفه؛ الخادم لا يمسّه بعد التسليم.
struct FTPReceivedFile: Equatable, Sendable {
    var fileName: String
    var kind: ReceiveFileKind
    var temporaryURL: URL
    var fileSize: Int64
    var receivedAt: Date
    var remoteAddress: String
}

/// أحداث الخادم للواجهة والتكامل — بلا كلمات مرور ولا أسرار.
enum FTPServerEvent: Sendable {
    case started(port: UInt16)
    case stopped
    case clientConnected(remoteAddress: String)
    case clientDisconnected(remoteAddress: String)
    case authenticationFailed(remoteAddress: String)
    case transferProgress(fileName: String, bytesReceived: Int64)
    case fileReceived(FTPReceivedFile)
    /// رفض صريح بسبب عربي (صيغة، حجم، انقطاع، فارغ...).
    case fileRejected(fileName: String, reason: String)
    /// تنبيه تشغيلي عربي لا يوقف الخادم.
    case notice(message: String)
    /// فشل يوقف الخادم، برسالة عربية.
    case failed(message: String)
}

enum FTPServerError: LocalizedError, Equatable, Sendable {
    case invalidConfiguration(String)
    case alreadyRunning
    case listenerCreationFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let reason):
            return "إعداد خادم الاستقبال غير صالح: \(reason)"
        case .alreadyRunning:
            return "خادم الاستقبال يعمل أصلًا."
        case .listenerCreationFailed(let reason):
            return "تعذّر فتح منفذ الاستقبال: \(reason). جرّب منفذًا آخر وتأكد من إذن الشبكة المحلية."
        }
    }
}

final class FTPServer: @unchecked Sendable {
    private let configuration: FTPServerConfiguration
    private let onEvent: @Sendable (FTPServerEvent) -> Void
    // أولوية مرتفعة: بدء الاستماع وردود التحكم لا تنتظر خلف
    // أعمال خلفية ثقيلة (رسم/تصدير) على جهاز مشغول.
    private let queue = DispatchQueue(label: "wasla.ftp-server",
                                      qos: .userInitiated)
    private let queueKey = DispatchSpecificKey<Bool>()

    // كل ما يلي يُلمس على queue فقط، عدا علمي الحالة المحميين بقفل
    // لأن الواجهة تقرأهما من أي خيط.
    private var listener: NWListener?
    private var sessions: [UUID: Session] = [:]
    /// جيل التشغيل الحالي: أحداث مستمع أُلغي/استُبدل تُهمل،
    /// فلا started متأخر بعد إيقاف ولا فشل من تشغيل سابق.
    private var generation = 0
    private var startedEmitted = false
    private var waitingNoticeEmitted = false
    /// كلب حراسة البدء: مستمع يبقى waiting (إذن شبكة محلية
    /// معلّق/لا مسار) لا يعلّق المستدعي للأبد؛ إما started
    /// أو failed صريح خلال المهلة.
    private var startWatchdog: DispatchWorkItem?
    private static let startTimeoutSeconds: TimeInterval = 15
    private let stateLock = NSLock()
    private var runningFlag = false
    private var listeningPortValue: UInt16?

    init(configuration: FTPServerConfiguration,
         onEvent: @escaping @Sendable (FTPServerEvent) -> Void) {
        self.configuration = configuration
        self.onEvent = onEvent
        queue.setSpecific(key: queueKey, value: true)
    }

    var isRunning: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return runningFlag
    }

    /// المنفذ الفعلي بعد جاهزية المستمع، وإلا nil.
    var listeningPort: UInt16? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return listeningPortValue
    }

    /// بدء الاستماع. يرمي فورًا عند إعداد غير صالح أو تشغيل مكرر
    /// أو فشل إنشاء المستمع؛ الجاهزية الفعلية تصل بحدث `started`
    /// والفشل اللاحق (إذن شبكة، منفذ مشغول) بحدث `failed`.
    func start() throws {
        if let error = configuration.validationError() {
            throw FTPServerError.invalidConfiguration(error)
        }
        guard !isRunning else { throw FTPServerError.alreadyRunning }
        guard let nwPort = NWEndpoint.Port(rawValue: configuration.port) else {
            throw FTPServerError.invalidConfiguration("المنفذ خارج النطاق.")
        }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let newListener: NWListener
        do {
            newListener = try NWListener(using: parameters, on: nwPort)
        } catch {
            throw FTPServerError.listenerCreationFailed(error.localizedDescription)
        }
        // تثبيت المعالجات والبدء متزامنًا على طابور الخادم:
        // لا فجوة جدولة بين start() وتركيب المستمع يضيع فيها
        // حدث جاهزية أو يسبقها إيقاف فيترك مستمعًا يتيمًا يعمل
        // بعد stopped. من داخل معالج حدث (على الطابور نفسه)
        // يُنفَّذ مباشرة بلا queue.sync حتى لا جمود ذاتي.
        let install = { [weak self] () throws -> Void in
            guard let self else { return }
            guard self.listener == nil else {
                throw FTPServerError.alreadyRunning
            }
            self.generation += 1
            let gen = self.generation
            self.startedEmitted = false
            self.waitingNoticeEmitted = false
            self.listener = newListener
            newListener.stateUpdateHandler = { [weak self] state in
                self?.handleListenerState(state, generation: gen)
            }
            newListener.newConnectionHandler = { [weak self] connection in
                guard let self, gen == self.generation else {
                    connection.cancel()
                    return
                }
                self.acceptControlConnection(connection)
            }
            self.setRunning(true, port: nil)
            newListener.start(queue: self.queue)
            let watchdog = DispatchWorkItem { [weak self] in
                guard let self, gen == self.generation,
                      !self.startedEmitted else { return }
                self.teardown(emitStopped: false)
                self.onEvent(.failed(message:
                    "لم يبدأ خادم الاستقبال الاستماع على المنفذ \(self.configuration.port) خلال \(Int(Self.startTimeoutSeconds)) ثانية. تأكد من إذن الشبكة المحلية في إعدادات iOS ومن أن المنفذ غير مشغول، ثم أعد التشغيل."))
            }
            self.startWatchdog = watchdog
            self.queue.asyncAfter(
                deadline: .now() + Self.startTimeoutSeconds,
                execute: watchdog)
        }
        if DispatchQueue.getSpecific(key: queueKey) == true {
            try install()
        } else {
            try queue.sync(execute: install)
        }
    }

    /// إيقاف نظيف: إلغاء المستمع وكل الجلسات، وحذف أي ملف مؤقت
    /// ناقص لم يُسلّم بعد. آمن للاستدعاء المتكرر ومن أي خيط.
    func stop() {
        if DispatchQueue.getSpecific(key: queueKey) == true {
            teardown(emitStopped: true)
        } else {
            queue.sync { teardown(emitStopped: true) }
        }
    }

    // MARK: - دورة حياة المستمع

    private func handleListenerState(_ state: NWListener.State,
                                     generation gen: Int) {
        // حدث من مستمع تشغيل سابق أُلغي: يُهمل كليًا.
        guard gen == generation, listener != nil else { return }
        switch state {
        case .ready:
            // started مرة واحدة لكل تشغيل مهما تكررت الجاهزية
            // (waiting ثم ready ثم ready).
            guard !startedEmitted else { return }
            startedEmitted = true
            startWatchdog?.cancel()
            startWatchdog = nil
            let port = listener?.port?.rawValue ?? configuration.port
            setRunning(true, port: port)
            onEvent(.started(port: port))
        case .waiting(let error):
            // تنبيه واحد لكل تشغيل: waiting قد تتكرر مع كل
            // تغير مسار شبكة، وإغراق الواجهة بها لا يفيد؛
            // وكلب الحراسة يحوّل الانتظار الطويل لفشل صريح.
            guard !waitingNoticeEmitted else { return }
            waitingNoticeEmitted = true
            onEvent(.notice(message:
                "خادم الاستقبال بانتظار الشبكة: \(error.localizedDescription). تأكد من إذن الشبكة المحلية في إعدادات iOS."))
        case .failed(let error):
            teardown(emitStopped: false)
            onEvent(.failed(message:
                "توقف خادم الاستقبال: \(error.localizedDescription). قد يكون المنفذ \(configuration.port) مشغولًا أو إذن الشبكة المحلية مرفوضًا."))
        case .cancelled, .setup:
            break
        @unknown default:
            break
        }
    }

    private func teardown(emitStopped: Bool) {
        let wasRunning = isRunning
        generation += 1
        startWatchdog?.cancel()
        startWatchdog = nil
        startedEmitted = false
        waitingNoticeEmitted = false
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        for session in Array(sessions.values) {
            closeSession(session, notify: false)
        }
        sessions.removeAll()
        setRunning(false, port: nil)
        if emitStopped && wasRunning {
            onEvent(.stopped)
        }
    }

    private func setRunning(_ running: Bool, port: UInt16?) {
        stateLock.lock()
        runningFlag = running
        listeningPortValue = port
        stateLock.unlock()
    }

    // MARK: - جلسات التحكم

    private final class Session {
        let id = UUID()
        let control: NWConnection
        var state = FTPSessionState()
        var buffer = Data()
        var passiveListener: NWListener?
        var passiveWatchdog: DispatchWorkItem?
        var dataConnection: NWConnection?
        var store: StoreContext?
        var inactivityTimer: DispatchWorkItem?
        var closed = false
        /// أُرسل رد إغلاق (QUIT/قفل مصادقة/مهلة): لا أوامر بعده.
        var closing = false

        init(control: NWConnection) { self.control = control }

        var remoteAddress: String {
            FTPServer.endpointDescription(control.currentPath?.remoteEndpoint)
                ?? control.endpointDescriptionFallback
        }
    }

    private final class StoreContext {
        let fileName: String
        let kind: ReceiveFileKind
        let temporaryURL: URL
        let handle: FileHandle
        var bytesReceived: Int64 = 0
        var dataChannelOpen = false
        var lastProgressEventAt = Date.distantPast

        init(fileName: String, kind: ReceiveFileKind,
             temporaryURL: URL, handle: FileHandle) {
            self.fileName = fileName
            self.kind = kind
            self.temporaryURL = temporaryURL
            self.handle = handle
        }
    }

    private func acceptControlConnection(_ connection: NWConnection) {
        guard isRunning else {
            connection.cancel()
            return
        }
        guard sessions.count < configuration.maxConcurrentConnections else {
            // رفض صريح بـ 421 بدل إغلاق صامت.
            connection.start(queue: queue)
            let reply = FTPReplyText(code: 421, text: "Too many connections")
            connection.send(content: Data(reply.wireFormat.utf8),
                            completion: .contentProcessed { _ in
                                connection.cancel()
                            })
            return
        }
        let session = Session(control: connection)
        sessions[session.id] = session
        let sessionID = session.id
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, let session = self.sessions[sessionID] else { return }
            switch state {
            case .failed, .cancelled:
                self.closeSession(session, notify: true)
            default:
                break
            }
        }
        connection.start(queue: queue)
        onEvent(.clientConnected(remoteAddress: session.remoteAddress))
        sendReply(session, FTPReplyText(code: 220, text: "Wasla receive ready"))
        resetInactivityTimer(session)
        receiveControl(session)
    }

    private func receiveControl(_ session: Session) {
        let sessionID = session.id
        session.control.receive(minimumIncompleteLength: 1, maximumLength: 4096) {
            [weak self] data, _, isComplete, error in
            guard let self, let session = self.sessions[sessionID],
                  !session.closed else { return }
            if let data, !data.isEmpty {
                session.buffer.append(data)
                self.resetInactivityTimer(session)
                self.processControlBuffer(session)
                if session.closed { return }
            }
            if error != nil || isComplete {
                self.closeSession(session, notify: true)
                return
            }
            self.receiveControl(session)
        }
    }

    private func processControlBuffer(_ session: Session) {
        while !session.closing, let newline = session.buffer.firstIndex(of: 0x0A) {
            let lineData = session.buffer.subdata(in: 0..<newline)
            session.buffer.removeSubrange(0...newline)
            guard lineData.count <= FTPCommandParser.maxLineBytes + 1 else {
                sendReply(session, FTPReplyText(code: 500, text: "Line too long"),
                          thenClose: true)
                return
            }
            let line = String(decoding: lineData, as: UTF8.self)
            handleCommandLine(session, line: line)
            if session.closed { return }
        }
        // سطر بلا نهاية يتجاوز الحد: قطع بدل نمو ذاكرة بلا سقف.
        if session.buffer.count > FTPCommandParser.maxLineBytes + 1 {
            sendReply(session, FTPReplyText(code: 500, text: "Line too long"),
                      thenClose: true)
        }
    }

    private func handleCommandLine(_ session: Session, line: String) {
        switch FTPCommandParser.parse(line: line) {
        case .failure(let parseError):
            if parseError == .emptyLine { return }
            let closeAfter = parseError == .lineTooLong
                || parseError == .controlCharacters
            sendReply(session,
                      FTPReplyText(code: parseError.replyCode, text: "Syntax error"),
                      thenClose: closeAfter)
        case .success(let command):
            let outcome = FTPSessionLogic.handle(
                command: command, state: &session.state,
                configuration: configuration)
            if case .pass = command,
               let code = outcome.reply?.code, code == 530 || code == 421 {
                onEvent(.authenticationFailed(remoteAddress: session.remoteAddress))
            }
            switch outcome.action {
            case .none:
                if let reply = outcome.reply { sendReply(session, reply) }
            case .closeConnection:
                if let reply = outcome.reply {
                    sendReply(session, reply, thenClose: true)
                } else {
                    closeSession(session, notify: true)
                }
            case .openPassiveListener(let useEPSV):
                openPassiveListener(session, useEPSV: useEPSV)
            case .beginStore(let fileName, let kind):
                beginStore(session, fileName: fileName, kind: kind)
            }
        }
    }

    private func sendReply(_ session: Session, _ reply: FTPReplyText,
                           thenClose: Bool = false) {
        if thenClose { session.closing = true }
        let sessionID = session.id
        session.control.send(content: Data(reply.wireFormat.utf8),
                             completion: .contentProcessed { [weak self] _ in
                                 guard thenClose, let self,
                                       let session = self.sessions[sessionID] else {
                                     return
                                 }
                                 self.closeSession(session, notify: true)
                             })
    }

    // MARK: - قناة البيانات السلبية

    private func openPassiveListener(_ session: Session, useEPSV: Bool) {
        cancelPassiveChannel(session)
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let passive: NWListener
        do {
            passive = try NWListener(using: parameters, on: .any)
        } catch {
            session.state.hasPassiveListener = false
            sendReply(session, FTPReplyText(code: 425, text: "Cannot open data connection"))
            return
        }
        session.passiveListener = passive
        let sessionID = session.id
        passive.stateUpdateHandler = { [weak self] state in
            guard let self, let session = self.sessions[sessionID],
                  session.passiveListener === passive else { return }
            switch state {
            case .ready:
                session.passiveWatchdog?.cancel()
                session.passiveWatchdog = nil
                guard let port = passive.port?.rawValue else {
                    self.failPassiveListener(session)
                    return
                }
                if useEPSV {
                    guard let text = FTPVirtualPath.epsvReplyText(port: Int(port)) else {
                        self.failPassiveListener(session)
                        return
                    }
                    self.sendReply(session, FTPReplyText(code: 229, text: text))
                } else {
                    // عنوان PASV هو عنواننا المحلي على مسار التحكم نفسه،
                    // فتصل الكاميرا للواجهة الصحيحة عند تعدد الشبكات.
                    let localHost = Self.endpointHost(
                        session.control.currentPath?.localEndpoint)
                    guard let localHost,
                          let text = FTPVirtualPath.pasvReplyText(
                            ipv4Address: localHost, port: Int(port)) else {
                        self.failPassiveListener(session)
                        self.onEvent(.notice(message:
                            "تعذّر تركيب رد PASV بعنوان IPv4 محلي؛ جرّب EPSV من الكاميرا إن أتاحته."))
                        return
                    }
                    self.sendReply(session, FTPReplyText(code: 227, text: text))
                }
            case .failed:
                self.failPassiveListener(session)
            default:
                break
            }
        }
        passive.newConnectionHandler = { [weak self] connection in
            self?.acceptDataConnection(sessionID: sessionID, connection: connection)
        }
        passive.start(queue: queue)
        // مستمع سلبي يبقى waiting لا يترك الكاميرا تنتظر رد
        // EPSV/PASV حتى مهلة الخمول: فشل صريح بـ 425 خلال 5 ثوانٍ.
        let watchdog = DispatchWorkItem { [weak self] in
            guard let self, let session = self.sessions[sessionID],
                  session.passiveListener === passive,
                  passive.state != .ready else { return }
            self.failPassiveListener(session)
        }
        session.passiveWatchdog = watchdog
        queue.asyncAfter(deadline: .now() + 5, execute: watchdog)
    }

    private func failPassiveListener(_ session: Session) {
        cancelPassiveChannel(session)
        session.state.hasPassiveListener = false
        sendReply(session, FTPReplyText(code: 425, text: "Cannot open data connection"))
    }

    private func acceptDataConnection(sessionID: UUID, connection: NWConnection) {
        guard let session = sessions[sessionID], !session.closed else {
            connection.cancel()
            return
        }
        // قناة البيانات من عنوان التحكم نفسه فقط: لا حقن ملفات من
        // جهاز آخر على الشبكة في جلسة كاميرا مصادقة.
        guard session.dataConnection == nil else {
            connection.cancel()
            return
        }
        session.dataConnection = connection
        // مستمع سلبي واحد واتصال بيانات واحد: أغلق الباب بعد القبول.
        session.passiveWatchdog?.cancel()
        session.passiveWatchdog = nil
        session.passiveListener?.cancel()
        session.passiveListener = nil
        let controlHost = Self.endpointHost(session.control.currentPath?.remoteEndpoint)
        let sessionIDCopy = sessionID
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, let session = self.sessions[sessionIDCopy] else { return }
            switch state {
            case .ready:
                let dataHost = Self.endpointHost(connection.currentPath?.remoteEndpoint)
                guard session.dataConnection === connection else { return }
                if let controlHost, let dataHost, controlHost != dataHost {
                    self.onEvent(.notice(message:
                        "رُفض اتصال بيانات من عنوان مختلف عن عنوان الكاميرا المتصلة."))
                    connection.cancel()
                    session.dataConnection = nil
                    session.state.hasPassiveListener = false
                    if session.store != nil {
                        self.abortStore(session, replyCode: 425,
                                        reason: "اتصال البيانات جاء من عنوان مختلف، فأُلغي النقل.")
                    }
                    return
                }
                if session.store != nil {
                    self.openDataChannel(session)
                }
            case .failed, .cancelled:
                if session.dataConnection === connection {
                    session.dataConnection = nil
                    if let store = session.store, store.dataChannelOpen {
                        self.abortStore(session, replyCode: 426,
                                        reason: "انقطع اتصال البيانات أثناء النقل، فحُذف الملف الناقص.")
                    }
                }
            default:
                break
            }
        }
        // المعالج قبل البدء حتى لا تفوت حالة الجاهزية وفحص العنوان.
        connection.start(queue: queue)
        resetInactivityTimer(session)
    }

    private func cancelPassiveChannel(_ session: Session) {
        session.passiveListener?.stateUpdateHandler = nil
        session.passiveListener?.newConnectionHandler = nil
        session.passiveWatchdog?.cancel()
        session.passiveWatchdog = nil
        session.passiveListener?.cancel()
        session.passiveListener = nil
        if session.store == nil {
            session.dataConnection?.cancel()
            session.dataConnection = nil
        }
    }

    // MARK: - استقبال ملف (STOR)

    private func beginStore(_ session: Session, fileName: String,
                            kind: ReceiveFileKind) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WaslaReceive", isDirectory: true)
        let temporaryURL = directory.appendingPathComponent(
            "\(UUID().uuidString)-\(fileName)")
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: temporaryURL.path,
                                                 contents: nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            StorageLayout.applyFileProtection(temporaryURL)
            let handle = try FileHandle(forWritingTo: temporaryURL)
            session.store = StoreContext(fileName: fileName, kind: kind,
                                         temporaryURL: temporaryURL, handle: handle)
        } catch {
            session.state.hasPassiveListener = false
            cancelPassiveChannel(session)
            sendReply(session, FTPReplyText(code: 552, text: "Cannot create file"))
            onEvent(.fileRejected(fileName: fileName, reason:
                "تعذّرت كتابة الملف المؤقت على الجهاز: \(error.localizedDescription). تحقق من المساحة المتاحة."))
            return
        }
        session.state.isTransferring = true
        resetInactivityTimer(session)
        if session.dataConnection?.state == .ready {
            openDataChannel(session)
        }
        // وإلا ننتظر اتصال البيانات حتى مهلة البيانات؛ الكاميرات
        // تختلف: بعضها يتصل قبل STOR وبعضها بعده.
    }

    private func openDataChannel(_ session: Session) {
        guard let store = session.store, !store.dataChannelOpen,
              session.dataConnection != nil else { return }
        store.dataChannelOpen = true
        sendReply(session, FTPReplyText(code: 150, text: "Opening data connection"))
        resetInactivityTimer(session)
        receiveData(session)
    }

    private func receiveData(_ session: Session) {
        guard let dataConnection = session.dataConnection else { return }
        let sessionID = session.id
        dataConnection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) {
            [weak self] data, _, isComplete, error in
            guard let self, let session = self.sessions[sessionID],
                  let store = session.store else { return }
            if let data, !data.isEmpty {
                store.bytesReceived += Int64(data.count)
                if store.bytesReceived > self.configuration.policy.maxFileSizeBytes {
                    self.abortStore(session, replyCode: 552, reason:
                        ReceiveRejection.fileTooLarge(
                            size: store.bytesReceived,
                            limit: self.configuration.policy.maxFileSizeBytes)
                            .arabicMessage)
                    return
                }
                do {
                    try store.handle.write(contentsOf: data)
                } catch {
                    self.abortStore(session, replyCode: 552, reason:
                        "تعذّرت كتابة «\(store.fileName)» على الجهاز: \(error.localizedDescription). تحقق من المساحة المتاحة.")
                    return
                }
                self.resetInactivityTimer(session)
                let now = Date()
                if now.timeIntervalSince(store.lastProgressEventAt) >= 0.25 {
                    store.lastProgressEventAt = now
                    self.onEvent(.transferProgress(fileName: store.fileName,
                                                   bytesReceived: store.bytesReceived))
                }
            }
            if error != nil {
                self.abortStore(session, replyCode: 426, reason:
                    "انقطع نقل «\(store.fileName)» قبل اكتماله، فحُذف الملف الناقص ولم يُحفظ في الجلسة.")
                return
            }
            if isComplete {
                self.finishStore(session)
                return
            }
            self.receiveData(session)
        }
    }

    private func finishStore(_ session: Session) {
        guard let store = session.store else { return }
        try? store.handle.close()
        let fileName = store.fileName
        let bytes = store.bytesReceived
        let temporaryURL = store.temporaryURL
        let kind = store.kind
        clearStore(session)
        guard bytes > 0 else {
            try? FileManager.default.removeItem(at: temporaryURL)
            sendReply(session, FTPReplyText(code: 550, text: "Empty file"))
            onEvent(.fileRejected(fileName: fileName,
                                  reason: ReceiveRejection.emptyFile.arabicMessage))
            return
        }
        sendReply(session, FTPReplyText(code: 226, text: "Transfer complete"))
        onEvent(.fileReceived(FTPReceivedFile(
            fileName: fileName, kind: kind, temporaryURL: temporaryURL,
            fileSize: bytes, receivedAt: Date(),
            remoteAddress: session.remoteAddress)))
    }

    /// إلغاء نقل جارٍ: حذف المؤقت الناقص دائمًا، ورد صريح، وحدث رفض.
    private func abortStore(_ session: Session, replyCode: Int, reason: String) {
        guard let store = session.store else { return }
        try? store.handle.close()
        let fileName = store.fileName
        try? FileManager.default.removeItem(at: store.temporaryURL)
        clearStore(session)
        sendReply(session, FTPReplyText(code: replyCode, text: "Transfer aborted"))
        onEvent(.fileRejected(fileName: fileName, reason: reason))
    }

    private func clearStore(_ session: Session) {
        session.store = nil
        session.state.isTransferring = false
        session.state.hasPassiveListener = false
        session.dataConnection?.cancel()
        session.dataConnection = nil
        session.passiveWatchdog?.cancel()
        session.passiveWatchdog = nil
        session.passiveListener?.cancel()
        session.passiveListener = nil
        resetInactivityTimer(session)
    }

    // MARK: - إغلاق ومهلات

    private func closeSession(_ session: Session, notify: Bool) {
        guard !session.closed else { return }
        session.closed = true
        session.inactivityTimer?.cancel()
        session.inactivityTimer = nil
        if let store = session.store {
            // ملف ناقص لم يُسلّم: يُحذف ولا يبقى يتيمًا في المؤقت.
            try? store.handle.close()
            try? FileManager.default.removeItem(at: store.temporaryURL)
            session.store = nil
        }
        session.passiveWatchdog?.cancel()
        session.passiveWatchdog = nil
        session.passiveListener?.cancel()
        session.passiveListener = nil
        session.dataConnection?.cancel()
        session.dataConnection = nil
        session.control.stateUpdateHandler = nil
        session.control.cancel()
        let wasRegistered = sessions.removeValue(forKey: session.id) != nil
        if notify && wasRegistered {
            onEvent(.clientDisconnected(remoteAddress: session.remoteAddress))
        }
    }

    /// مهلة صمت واحدة: خمول تحكم، أو صمت بيانات أثناء نقل/انتظار.
    private func resetInactivityTimer(_ session: Session) {
        session.inactivityTimer?.cancel()
        let timeout = session.state.isTransferring
            ? configuration.dataTimeoutSeconds
            : configuration.idleTimeoutSeconds
        let sessionID = session.id
        let timer = DispatchWorkItem { [weak self] in
            guard let self, let session = self.sessions[sessionID],
                  !session.closed else { return }
            if session.store != nil {
                self.abortStore(session, replyCode: 426, reason:
                    "توقف وصول البيانات أثناء النقل، فأُلغي وحُذف الملف الناقص.")
            } else {
                self.sendReply(session,
                               FTPReplyText(code: 421, text: "Timeout"),
                               thenClose: true)
            }
        }
        session.inactivityTimer = timer
        queue.asyncAfter(deadline: .now() + timeout, execute: timer)
    }

    // MARK: - عناوين

    private static func endpointHost(_ endpoint: NWEndpoint?) -> String? {
        guard let endpoint else { return nil }
        switch endpoint {
        case .hostPort(let host, _):
            return "\(host)"
        default:
            return nil
        }
    }

    private static func endpointDescription(_ endpoint: NWEndpoint?) -> String? {
        guard let endpoint else { return nil }
        switch endpoint {
        case .hostPort(let host, let port):
            return "\(host):\(port.rawValue)"
        default:
            return "\(endpoint)"
        }
    }
}

private extension NWConnection {
    /// وصف احتياطي قبل توفر مسار الاتصال.
    var endpointDescriptionFallback: String { "\(endpoint)" }
}
