import XCTest
@testable import Wasla

/// اختبارات نواة الاستقبال الفوري — المرحلة 04.
/// كلها محاكاة ومنطق نقي: لا شبكة حقيقية ولا كاميرا. نجاحها يثبت
/// المنطق والتحليل والطابور، ولا يثبت دعم أي جسم كاميرا؛ ذلك
/// يحتاج إرسالًا فعليًا من R3/R6/1D X Mark II/5D Mark IV.
final class ReceiveTests: XCTestCase {

    // MARK: - تصنيف وقرار قبول

    func testClassification() {
        XCTAssertEqual(ReceiveLogic.classify(fileName: "IMG_0001.CR3"), .raw)
        XCTAssertEqual(ReceiveLogic.classify(fileName: "IMG_0001.CR2"), .raw)
        XCTAssertEqual(ReceiveLogic.classify(fileName: "_MG_0001.NEF"), .raw)
        XCTAssertEqual(ReceiveLogic.classify(fileName: "IMG_0001.JPG"), .jpeg)
        XCTAssertEqual(ReceiveLogic.classify(fileName: "img_0001.jpeg"), .jpeg)
        XCTAssertEqual(ReceiveLogic.classify(fileName: "IMG_0001.HEIC"), .otherImage)
        XCTAssertEqual(ReceiveLogic.classify(fileName: "IMG_0001.TIFF"), .otherImage)
        XCTAssertEqual(ReceiveLogic.classify(fileName: "MVI_0001.MP4"), .unsupported)
        XCTAssertEqual(ReceiveLogic.classify(fileName: "notes.txt"), .unsupported)
        XCTAssertEqual(ReceiveLogic.classify(fileName: "noextension"), .unsupported)
    }

    func testDecideAcceptsRawAndJpeg() {
        let policy = ReceivePolicy()
        XCTAssertEqual(
            ReceiveLogic.decide(candidate: .init(fileName: "IMG_1.CR3", fileSize: 30_000_000),
                                policy: policy),
            .accept(kind: .raw, sanitizedFileName: "IMG_1.CR3"))
        XCTAssertTrue(ReceiveLogic.decide(
            candidate: .init(fileName: "/DCIM/100CANON/IMG_1.JPG", fileSize: 5_000_000),
            policy: policy).isAccepted)
    }

    func testDecideRejectsUnsupportedEmptyAndTooLarge() {
        let policy = ReceivePolicy(maxFileSizeBytes: 1_000)
        XCTAssertEqual(
            ReceiveLogic.decide(candidate: .init(fileName: "clip.MOV", fileSize: 10),
                                policy: policy),
            .reject(.unsupportedFormat(extension: "MOV")))
        XCTAssertEqual(
            ReceiveLogic.decide(candidate: .init(fileName: "IMG_1.JPG", fileSize: 0),
                                policy: policy),
            .reject(.emptyFile))
        XCTAssertEqual(
            ReceiveLogic.decide(candidate: .init(fileName: "IMG_1.CR3", fileSize: 1_001),
                                policy: policy),
            .reject(.fileTooLarge(size: 1_001, limit: 1_000)))
        // حجم مجهول قبل النقل لا يرفض؛ الحد يُفرض أثناء الاستقبال.
        XCTAssertTrue(ReceiveLogic.decide(
            candidate: .init(fileName: "IMG_1.CR3"), policy: policy).isAccepted)
    }

    func testDecideOtherImagesCanBeDisabled() {
        let policy = ReceivePolicy(allowOtherImages: false)
        XCTAssertEqual(
            ReceiveLogic.decide(candidate: .init(fileName: "IMG_1.HEIC", fileSize: 10),
                                policy: policy),
            .reject(.unsupportedFormat(extension: "HEIC")))
    }

    func testDecideProtectedAndRatedFilters() {
        let protected = ReceivePolicy(filter: .protectedOnly)
        XCTAssertTrue(ReceiveLogic.decide(
            candidate: .init(fileName: "IMG_1.JPG", fileSize: 10, isProtected: true),
            policy: protected).isAccepted)
        XCTAssertEqual(
            ReceiveLogic.decide(candidate: .init(fileName: "IMG_1.JPG", fileSize: 10,
                                                 isProtected: false),
                                policy: protected),
            .reject(.notProtected))
        // معلومة مجهولة (حال FTP) رفض صريح لا قبول صامت.
        XCTAssertEqual(
            ReceiveLogic.decide(candidate: .init(fileName: "IMG_1.JPG", fileSize: 10),
                                policy: protected),
            .reject(.protectionUnknown))

        let rated = ReceivePolicy(filter: .ratedOnly(minimum: 4))
        XCTAssertTrue(ReceiveLogic.decide(
            candidate: .init(fileName: "IMG_1.JPG", fileSize: 10, rating: 5),
            policy: rated).isAccepted)
        XCTAssertEqual(
            ReceiveLogic.decide(candidate: .init(fileName: "IMG_1.JPG", fileSize: 10,
                                                 rating: 3),
                                policy: rated),
            .reject(.ratingTooLow(rating: 3, minimum: 4)))
        XCTAssertEqual(
            ReceiveLogic.decide(candidate: .init(fileName: "IMG_1.JPG", fileSize: 10),
                                policy: rated),
            .reject(.ratingUnknown(minimum: 4)))

        let either = ReceivePolicy(filter: .protectedOrRated(minimum: 4))
        XCTAssertTrue(ReceiveLogic.decide(
            candidate: .init(fileName: "IMG_1.JPG", fileSize: 10,
                             isProtected: true, rating: 1),
            policy: either).isAccepted)
        XCTAssertTrue(ReceiveLogic.decide(
            candidate: .init(fileName: "IMG_1.JPG", fileSize: 10,
                             isProtected: false, rating: 4),
            policy: either).isAccepted)
    }

    // MARK: - اسم ملف آمن

    func testSanitizedFileNameAcceptsCameraPaths() {
        XCTAssertEqual(ReceiveLogic.sanitizedReceivedFileName("IMG_0001.CR3"),
                       "IMG_0001.CR3")
        XCTAssertEqual(ReceiveLogic.sanitizedReceivedFileName("/DCIM/100CANON/IMG_0001.CR3"),
                       "IMG_0001.CR3")
        XCTAssertEqual(ReceiveLogic.sanitizedReceivedFileName("my photo 1.JPG"),
                       "my photo 1.JPG")
    }

    func testSanitizedFileNameRejectsTraversalAndAbuse() {
        XCTAssertNil(ReceiveLogic.sanitizedReceivedFileName("../../etc/passwd.JPG"))
        XCTAssertNil(ReceiveLogic.sanitizedReceivedFileName("/DCIM/../secret.JPG"))
        XCTAssertNil(ReceiveLogic.sanitizedReceivedFileName("..\\IMG_1.JPG"))
        XCTAssertNil(ReceiveLogic.sanitizedReceivedFileName(".hidden.JPG"))
        XCTAssertNil(ReceiveLogic.sanitizedReceivedFileName(".CR3"))
        XCTAssertNil(ReceiveLogic.sanitizedReceivedFileName(""))
        XCTAssertNil(ReceiveLogic.sanitizedReceivedFileName("IMG_1.JPG\r\nDELE x"))
        XCTAssertNil(ReceiveLogic.sanitizedReceivedFileName("IMG:1.JPG"))
        XCTAssertNil(ReceiveLogic.sanitizedReceivedFileName(
            String(repeating: "a", count: 300) + ".JPG"))
    }

    // MARK: - زوج وترتيب

    func testPairKeyAndRawJpegPair() {
        XCTAssertEqual(ReceiveLogic.pairKey(fileName: "IMG_0001.CR3"), "IMG_0001")
        XCTAssertEqual(ReceiveLogic.pairKey(fileName: "img_0001.jpg"), "IMG_0001")
        XCTAssertTrue(ReceiveLogic.isRawJpegPair("IMG_0001.CR3", "IMG_0001.JPG"))
        XCTAssertFalse(ReceiveLogic.isRawJpegPair("IMG_0001.CR3", "IMG_0002.JPG"))
        XCTAssertFalse(ReceiveLogic.isRawJpegPair("IMG_0001.JPG", "IMG_0001.JPEG"))
        XCTAssertNil(ReceiveLogic.pairKey(fileName: "../IMG_0001.CR3"))
    }

    func testCaptureOrderSorting() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        struct Entry { var name: String; var capture: Date?; var received: Date }
        let entries = [
            Entry(name: "IMG_3.JPG", capture: base.addingTimeInterval(30),
                  received: base.addingTimeInterval(31)),
            Entry(name: "IMG_1.JPG", capture: base,
                  received: base.addingTimeInterval(50)),
            // بلا وقت التقاط: يُرتب بوقت الوصول.
            Entry(name: "IMG_2.JPG", capture: nil,
                  received: base.addingTimeInterval(20)),
        ]
        let sorted = ReceiveLogic.sortedByCaptureOrder(
            entries, captureDate: { $0.capture },
            receivedAt: { $0.received }, fileName: { $0.name })
        XCTAssertEqual(sorted.map(\.name), ["IMG_1.JPG", "IMG_2.JPG", "IMG_3.JPG"])
    }

    // MARK: - سرعة وتقدم

    func testSpeedAndProgressMath() {
        XCTAssertEqual(ReceiveLogic.bytesPerSecond(bytes: 1_000, elapsed: 2), 500)
        XCTAssertEqual(ReceiveLogic.bytesPerSecond(bytes: 0, elapsed: 2), 0)
        XCTAssertEqual(ReceiveLogic.bytesPerSecond(bytes: 1_000, elapsed: 0), 0)

        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let samples = [
            ReceiveLogic.SpeedSample(date: base, cumulativeBytes: 0),
            ReceiveLogic.SpeedSample(date: base.addingTimeInterval(2),
                                     cumulativeBytes: 2_000),
            ReceiveLogic.SpeedSample(date: base.addingTimeInterval(4),
                                     cumulativeBytes: 6_000),
        ]
        // نافذة 3 ثوانٍ عند t=4 تشمل عينتي t=2 وt=4 فقط.
        XCTAssertEqual(
            ReceiveLogic.windowedBytesPerSecond(
                samples: samples, window: 3, now: base.addingTimeInterval(4)),
            2_000)
        XCTAssertEqual(
            ReceiveLogic.windowedBytesPerSecond(
                samples: [samples[0]], window: 5, now: base), 0)

        XCTAssertEqual(ReceiveLogic.progressFraction(receivedBytes: 50, totalBytes: 200),
                       0.25)
        XCTAssertEqual(ReceiveLogic.progressFraction(receivedBytes: 300, totalBytes: 200), 1)
        XCTAssertEqual(ReceiveLogic.progressFraction(receivedBytes: 10, totalBytes: 0), 0)
        XCTAssertEqual(ReceiveLogic.formattedSpeed(bytesPerSecond: 0), "0 B/s")
        XCTAssertEqual(ReceiveLogic.formattedSpeed(bytesPerSecond: 12.4 * 1_024 * 1_024),
                       "12.4 MB/s")
    }

    // MARK: - كلمة مرور وبيانات دخول

    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state >> 33
        }
    }

    func testGeneratedPasswordShape() {
        var generator = SeededGenerator(state: 42)
        let password = ReceiveLogic.generatePassword(length: 16, using: &generator)
        XCTAssertEqual(password.count, 16)
        XCTAssertTrue(password.allSatisfy {
            ReceiveLogic.passwordAlphabet.contains($0)
        })
        // بلا محارف ملتبسة تُقرأ خطأ على شاشة الكاميرا.
        XCTAssertFalse(password.contains(where: { "0O1lI".contains($0) }))
        XCTAssertTrue(ReceiveLogic.isValidPassword(password))
        // الطول يُقيّد بين 8 و64.
        var short = SeededGenerator(state: 7)
        XCTAssertEqual(ReceiveLogic.generatePassword(length: 2, using: &short).count, 8)
        var long = SeededGenerator(state: 7)
        XCTAssertEqual(ReceiveLogic.generatePassword(length: 500, using: &long).count, 64)
        // توليد النظام الفعلي بالطول المطلوب.
        XCTAssertEqual(ReceiveLogic.generatePassword().count, 16)
    }

    func testCredentialValidationAndMatching() {
        XCTAssertTrue(ReceiveLogic.isValidUsername("wasla-cam"))
        XCTAssertFalse(ReceiveLogic.isValidUsername("ab"))
        XCTAssertFalse(ReceiveLogic.isValidUsername("has space"))
        XCTAssertFalse(ReceiveLogic.isValidUsername(".hidden"))
        XCTAssertTrue(ReceiveLogic.isValidPassword("Ab3dEf7h"))
        XCTAssertFalse(ReceiveLogic.isValidPassword("short"))
        XCTAssertFalse(ReceiveLogic.isValidPassword("has space in it"))

        XCTAssertTrue(ReceiveLogic.credentialsMatch(
            providedUsername: "wasla", providedPassword: "Ab3dEf7h",
            expectedUsername: "wasla", expectedPassword: "Ab3dEf7h"))
        XCTAssertFalse(ReceiveLogic.credentialsMatch(
            providedUsername: "wasla", providedPassword: "Ab3dEf7X",
            expectedUsername: "wasla", expectedPassword: "Ab3dEf7h"))
        XCTAssertFalse(ReceiveLogic.credentialsMatch(
            providedUsername: "wasla2", providedPassword: "Ab3dEf7h",
            expectedUsername: "wasla", expectedPassword: "Ab3dEf7h"))
        XCTAssertFalse(ReceiveLogic.constantTimeEqual("abc", "abcd"))
        XCTAssertTrue(ReceiveLogic.constantTimeEqual("", ""))
    }

    // MARK: - محلل أوامر FTP

    func testFTPCommandParsing() {
        XCTAssertEqual(try? FTPCommandParser.parse(line: "USER wasla").get(),
                       .user("wasla"))
        XCTAssertEqual(try? FTPCommandParser.parse(line: "pass Ab3dEf7h\r\n").get(),
                       .pass("Ab3dEf7h"))
        XCTAssertEqual(try? FTPCommandParser.parse(line: "PWD").get(), .pwd)
        XCTAssertEqual(try? FTPCommandParser.parse(line: "CWD /DCIM/100CANON").get(),
                       .cwd("/DCIM/100CANON"))
        XCTAssertEqual(try? FTPCommandParser.parse(line: "TYPE I").get(), .type("I"))
        XCTAssertEqual(try? FTPCommandParser.parse(line: "PASV").get(), .pasv)
        XCTAssertEqual(try? FTPCommandParser.parse(line: "EPSV").get(), .epsv(nil))
        XCTAssertEqual(try? FTPCommandParser.parse(line: "EPSV 1").get(), .epsv("1"))
        // اسم ملف بمسافات يبقى وسيطًا واحدًا.
        XCTAssertEqual(try? FTPCommandParser.parse(line: "STOR my photo 1.JPG").get(),
                       .stor("my photo 1.JPG"))
        XCTAssertEqual(try? FTPCommandParser.parse(line: "QUIT").get(), .quit)
        XCTAssertEqual(try? FTPCommandParser.parse(line: "RETR IMG_1.JPG").get(),
                       .unknown(verb: "RETR"))
        XCTAssertEqual(try? FTPCommandParser.parse(line: "FEAT").get(),
                       .unknown(verb: "FEAT"))
    }

    func testFTPCommandParsingRejections() {
        XCTAssertEqual(FTPCommandParser.parse(line: ""),
                       .failure(.emptyLine))
        XCTAssertEqual(FTPCommandParser.parse(line: "STOR"),
                       .failure(.missingArgument(verb: "STOR")))
        XCTAssertEqual(FTPCommandParser.parse(line: "PWD /extra"),
                       .failure(.unexpectedArgument(verb: "PWD")))
        XCTAssertEqual(FTPCommandParser.parse(line: "STOR a.JPG\rDELE b"),
                       .failure(.controlCharacters))
        XCTAssertEqual(FTPCommandParser.parse(
            line: "STOR " + String(repeating: "a", count: 2_000) + ".JPG"),
            .failure(.lineTooLong))
        XCTAssertEqual(FTPCommandParser.parse(line: "1234 x"),
                       .failure(.invalidVerb))
    }

    func testVirtualPathAndReplies() {
        XCTAssertEqual(FTPVirtualPath.resolve(current: "/", argument: "/DCIM/100CANON"),
                       "/DCIM/100CANON")
        XCTAssertEqual(FTPVirtualPath.resolve(current: "/DCIM", argument: "100CANON"),
                       "/DCIM/100CANON")
        XCTAssertEqual(FTPVirtualPath.resolve(current: "/DCIM/100CANON", argument: ".."),
                       "/DCIM")
        XCTAssertNil(FTPVirtualPath.resolve(current: "/", argument: ".."))
        XCTAssertNil(FTPVirtualPath.resolve(current: "/DCIM", argument: "../../etc"))
        XCTAssertEqual(FTPVirtualPath.pwdReplyText(path: "/DCIM"),
                       "\"/DCIM\" is the current directory")
        XCTAssertEqual(FTPVirtualPath.pasvReplyText(ipv4Address: "192.168.1.10",
                                                    port: 51_234),
                       "Entering Passive Mode (192,168,1,10,200,34)")
        XCTAssertNil(FTPVirtualPath.pasvReplyText(ipv4Address: "not-an-ip", port: 21))
        XCTAssertEqual(FTPVirtualPath.epsvReplyText(port: 51_234),
                       "Entering Extended Passive Mode (|||51234|)")
        XCTAssertNil(FTPVirtualPath.epsvReplyText(port: 0))
    }

    // MARK: - آلة حالة جلسة FTP

    private func makeConfiguration() -> FTPServerConfiguration {
        FTPServerConfiguration(username: "wasla", password: "Ab3dEf7hJk9m")
    }

    private func authenticatedState(
        configuration: FTPServerConfiguration
    ) -> FTPSessionState {
        var state = FTPSessionState()
        _ = FTPSessionLogic.handle(command: .user("wasla"), state: &state,
                                   configuration: configuration)
        _ = FTPSessionLogic.handle(command: .pass("Ab3dEf7hJk9m"), state: &state,
                                   configuration: configuration)
        return state
    }

    func testFTPSessionAuthFlow() {
        let configuration = makeConfiguration()
        var state = FTPSessionState()
        // قبل الدخول: كل شيء عدا USER/PASS/QUIT مرفوض.
        XCTAssertEqual(FTPSessionLogic.handle(
            command: .stor("IMG_1.JPG"), state: &state,
            configuration: configuration).reply?.code, 530)
        XCTAssertEqual(FTPSessionLogic.handle(
            command: .pass("whatever"), state: &state,
            configuration: configuration).reply?.code, 503)
        XCTAssertEqual(FTPSessionLogic.handle(
            command: .user("wasla"), state: &state,
            configuration: configuration).reply?.code, 331)
        XCTAssertEqual(FTPSessionLogic.handle(
            command: .pass("wrong-password"), state: &state,
            configuration: configuration).reply?.code, 530)
        XCTAssertFalse(state.isAuthenticated)
        _ = FTPSessionLogic.handle(command: .user("wasla"), state: &state,
                                   configuration: configuration)
        XCTAssertEqual(FTPSessionLogic.handle(
            command: .pass("Ab3dEf7hJk9m"), state: &state,
            configuration: configuration).reply?.code, 230)
        XCTAssertTrue(state.isAuthenticated)
        XCTAssertEqual(state.failedAuthAttempts, 0)
    }

    func testFTPSessionAuthLockoutAfterMaxAttempts() {
        let configuration = makeConfiguration() // الحد الافتراضي 3
        var state = FTPSessionState()
        var lastOutcome: FTPSessionOutcome?
        for _ in 0..<3 {
            _ = FTPSessionLogic.handle(command: .user("wasla"), state: &state,
                                       configuration: configuration)
            lastOutcome = FTPSessionLogic.handle(
                command: .pass("wrong-password"), state: &state,
                configuration: configuration)
        }
        XCTAssertEqual(lastOutcome?.reply?.code, 421)
        XCTAssertEqual(lastOutcome?.action, .closeConnection)
    }

    func testFTPSessionRejectsUnknownAndUnsupported() {
        let configuration = makeConfiguration()
        var state = authenticatedState(configuration: configuration)
        for command in [FTPCommand.unknown(verb: "RETR"),
                        .unknown(verb: "DELE"),
                        .unknown(verb: "LIST"),
                        .unknown(verb: "AUTH")] {
            XCTAssertEqual(FTPSessionLogic.handle(
                command: command, state: &state,
                configuration: configuration).reply?.code, 502)
        }
        XCTAssertEqual(FTPSessionLogic.handle(
            command: .type("E"), state: &state,
            configuration: configuration).reply?.code, 504)
        XCTAssertEqual(FTPSessionLogic.handle(
            command: .type("I"), state: &state,
            configuration: configuration).reply?.code, 200)
        XCTAssertEqual(FTPSessionLogic.handle(
            command: .epsv("2"), state: &state,
            configuration: configuration).reply?.code, 522)
    }

    func testFTPSessionStoreFlowAndRejections() {
        let configuration = makeConfiguration()
        var state = authenticatedState(configuration: configuration)
        // STOR بلا قناة بيانات سلبية مرفوض.
        XCTAssertEqual(FTPSessionLogic.handle(
            command: .stor("IMG_1.CR3"), state: &state,
            configuration: configuration).reply?.code, 425)
        let pasv = FTPSessionLogic.handle(command: .pasv, state: &state,
                                          configuration: configuration)
        XCTAssertEqual(pasv.action, .openPassiveListener(useEPSV: false))
        XCTAssertTrue(state.hasPassiveListener)
        // مسار هارب وصيغة مرفوضة: 550 صريح.
        XCTAssertEqual(FTPSessionLogic.handle(
            command: .stor("../../IMG_1.CR3"), state: &state,
            configuration: configuration).reply?.code, 550)
        XCTAssertEqual(FTPSessionLogic.handle(
            command: .stor("MVI_1.MP4"), state: &state,
            configuration: configuration).reply?.code, 550)
        // قبول: إجراء بدء تخزين بالاسم المطهّر.
        let stor = FTPSessionLogic.handle(
            command: .stor("/DCIM/100CANON/IMG_1.CR3"), state: &state,
            configuration: configuration)
        XCTAssertEqual(stor.action, .beginStore(fileName: "IMG_1.CR3", kind: .raw))
        XCTAssertNil(stor.reply)
        // أثناء نقل جارٍ لا STOR ولا PASV آخر على نفس الجلسة.
        state.isTransferring = true
        XCTAssertEqual(FTPSessionLogic.handle(
            command: .stor("IMG_2.CR3"), state: &state,
            configuration: configuration).reply?.code, 450)
        XCTAssertEqual(FTPSessionLogic.handle(
            command: .pasv, state: &state,
            configuration: configuration).reply?.code, 450)
    }

    func testFTPSessionCwdPwdQuit() {
        let configuration = makeConfiguration()
        var state = authenticatedState(configuration: configuration)
        XCTAssertEqual(FTPSessionLogic.handle(
            command: .cwd("/DCIM/100CANON"), state: &state,
            configuration: configuration).reply?.code, 250)
        let pwd = FTPSessionLogic.handle(command: .pwd, state: &state,
                                         configuration: configuration)
        XCTAssertEqual(pwd.reply?.code, 257)
        XCTAssertEqual(pwd.reply?.text,
                       "\"/DCIM/100CANON\" is the current directory")
        XCTAssertEqual(FTPSessionLogic.handle(
            command: .cwd("../../.."), state: &state,
            configuration: configuration).reply?.code, 550)
        let quit = FTPSessionLogic.handle(command: .quit, state: &state,
                                          configuration: configuration)
        XCTAssertEqual(quit.reply?.code, 221)
        XCTAssertEqual(quit.action, .closeConnection)
    }

    func testFTPServerConfigurationValidation() {
        XCTAssertNil(makeConfiguration().validationError())
        XCTAssertNotNil(FTPServerConfiguration(
            username: "ab", password: "Ab3dEf7hJk9m").validationError())
        XCTAssertNotNil(FTPServerConfiguration(
            username: "wasla", password: "short").validationError())
        XCTAssertNotNil(FTPServerConfiguration(
            username: "wasla", password: "Ab3dEf7hJk9m", port: 0).validationError())
        XCTAssertNotNil(FTPServerConfiguration(
            username: "wasla", password: "Ab3dEf7hJk9m",
            maxConcurrentConnections: 0).validationError())
    }

    // MARK: - طابور الاستقبال (محاكاة بلا شبكة)

    /// صندوق آمن للخيوط لتسجيل ما فعله المعالج الوهمي.
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var names: [String] = []
        private var failuresRemaining: [String: Int] = [:]

        func failNext(_ name: String, times: Int) {
            lock.lock(); defer { lock.unlock() }
            failuresRemaining[name] = times
        }
        func record(_ name: String) -> Bool {
            lock.lock(); defer { lock.unlock() }
            names.append(name)
            if let remaining = failuresRemaining[name], remaining > 0 {
                failuresRemaining[name] = remaining - 1
                return false
            }
            return true
        }
        var recorded: [String] {
            lock.lock(); defer { lock.unlock() }
            return names
        }
    }

    private struct SimulatedFailure: LocalizedError {
        var errorDescription: String? { "فشل محاكاة مقصود للاختبار." }
    }

    private func makeItem(_ name: String, size: Int64 = 1_000,
                          capture: Date? = nil, received: Date = Date()) -> ReceiveItem {
        ReceiveItem(fileName: name,
                    sourceURL: URL(fileURLWithPath: "/tmp/\(name)"),
                    fileSize: size, captureDate: capture, receivedAt: received)
    }

    func testQueueProcessesInCaptureOrderAndPairs() async {
        let recorder = Recorder()
        let queue = ReceiveQueue(
            processor: { item, report in
                _ = recorder.record(item.fileName)
                report(item.fileSize)
                return .saved(fingerprint: item.fingerprint ?? "", photoID: UUID())
            },
            fingerprintProvider: { url in "fp-\(url.lastPathComponent)" })
        await queue.pause()
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        await queue.enqueue(makeItem("IMG_2.JPG", capture: base.addingTimeInterval(20),
                                     received: base.addingTimeInterval(21)))
        await queue.enqueue(makeItem("IMG_1.CR3", capture: base,
                                     received: base.addingTimeInterval(30)))
        await queue.enqueue(makeItem("IMG_1.JPG", capture: base,
                                     received: base.addingTimeInterval(31)))
        // موقوف: لا معالجة بعد.
        let pausedSummary = await queue.summary()
        XCTAssertEqual(pausedSummary.waiting, 3)
        XCTAssertEqual(recorder.recorded, [])

        await queue.resume()
        await queue.waitUntilDrained()
        // ترتيب الالتقاط لا ترتيب الإدراج، والزوج متجاور.
        XCTAssertEqual(recorder.recorded, ["IMG_1.CR3", "IMG_1.JPG", "IMG_2.JPG"])
        let summary = await queue.summary()
        XCTAssertEqual(summary.completed, 3)
        XCTAssertEqual(summary.completedBytes, 3_000)
        let groups = await queue.pairGroups()
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.pairKey, "IMG_1")
        XCTAssertEqual(groups.first?.isCompletePair, true)
    }

    func testQueueRejectsInvalidEnqueue() async {
        let queue = ReceiveQueue(
            processor: { _, _ in .duplicate },
            fingerprintProvider: { _ in "fp" })
        let outcome = await queue.enqueue(makeItem("MVI_1.MP4"))
        XCTAssertEqual(outcome, .rejected(
            fileName: "MVI_1.MP4", reason: .unsupportedFormat(extension: "MP4")))
        let traversal = await queue.enqueue(makeItem("../../IMG_1.JPG"))
        guard case .rejected(_, .invalidFileName(_)) = traversal else {
            return XCTFail("كان يجب رفض المسار الهارب: \(traversal)")
        }
        let snapshot = await queue.snapshot()
        XCTAssertTrue(snapshot.isEmpty)
    }

    func testQueueDuplicateByFingerprintBeforeSave() async {
        let recorder = Recorder()
        let queue = ReceiveQueue(
            knownFingerprints: ["fp-known"],
            processor: { item, _ in
                _ = recorder.record(item.fileName)
                return .saved(fingerprint: item.fingerprint ?? "", photoID: nil)
            },
            fingerprintProvider: { url in
                url.lastPathComponent.hasPrefix("KNOWN") ? "fp-known" : "fp-same"
            })
        await queue.enqueue(makeItem("IMG_1.JPG"))
        await queue.enqueue(makeItem("IMG_2.JPG")) // نفس البصمة
        await queue.enqueue(makeItem("KNOWN_1.JPG")) // بصمة جلسة موجودة
        await queue.waitUntilDrained()
        // المعالج استُدعي مرة واحدة فقط: التكرار كُشف قبل الحفظ.
        XCTAssertEqual(recorder.recorded, ["IMG_1.JPG"])
        let summary = await queue.summary()
        XCTAssertEqual(summary.completed, 1)
        XCTAssertEqual(summary.duplicate, 2)
    }

    func testQueueRetryFailed() async {
        let recorder = Recorder()
        recorder.failNext("IMG_1.JPG", times: 1)
        let queue = ReceiveQueue(
            processor: { item, _ in
                if recorder.record(item.fileName) {
                    return .saved(fingerprint: item.fingerprint ?? "", photoID: nil)
                }
                throw SimulatedFailure()
            },
            fingerprintProvider: { url in "fp-\(url.lastPathComponent)" })
        await queue.enqueue(makeItem("IMG_1.JPG"))
        await queue.waitUntilDrained()
        var summary = await queue.summary()
        XCTAssertEqual(summary.failed, 1)
        let failedItem = await queue.snapshot().first
        XCTAssertEqual(failedItem?.failureMessage, "فشل محاكاة مقصود للاختبار.")
        XCTAssertEqual(failedItem?.attempts, 1)

        let retried = await queue.retryFailed()
        XCTAssertEqual(retried, 1)
        await queue.waitUntilDrained()
        summary = await queue.summary()
        XCTAssertEqual(summary.completed, 1)
        XCTAssertEqual(summary.failed, 0)
        let completedItem = await queue.snapshot().first
        XCTAssertEqual(completedItem?.attempts, 2)
    }

    func testQueueAutoRetryWithinLimit() async {
        let recorder = Recorder()
        recorder.failNext("IMG_1.JPG", times: 2)
        let queue = ReceiveQueue(
            maxAttempts: 3, retryDelaySeconds: 0,
            processor: { item, _ in
                if recorder.record(item.fileName) {
                    return .saved(fingerprint: item.fingerprint ?? "", photoID: nil)
                }
                throw SimulatedFailure()
            },
            fingerprintProvider: { url in "fp-\(url.lastPathComponent)" })
        await queue.enqueue(makeItem("IMG_1.JPG"))
        await queue.waitUntilDrained()
        let summary = await queue.summary()
        XCTAssertEqual(summary.completed, 1)
        XCTAssertEqual(recorder.recorded.count, 3)
    }

    func testQueueCancelCurrentAndCancelAll() async {
        let queue = ReceiveQueue(
            processor: { item, _ in
                if item.fileName == "SLOW_1.JPG" {
                    try await Task.sleep(nanoseconds: 30_000_000_000)
                }
                return .saved(fingerprint: item.fingerprint ?? "", photoID: nil)
            },
            fingerprintProvider: { url in "fp-\(url.lastPathComponent)" })
        await queue.enqueue(makeItem("SLOW_1.JPG"))
        await queue.enqueue(makeItem("IMG_2.JPG"))
        // انتظر بدء معالجة العنصر البطيء فعليًا.
        var processing = false
        for _ in 0..<200 {
            let snapshot = await queue.snapshot()
            if snapshot.first(where: { $0.fileName == "SLOW_1.JPG" })?.state
                == .processing {
                processing = true
                break
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(processing)
        await queue.cancelAll()
        await queue.waitUntilDrained()
        let summary = await queue.summary()
        XCTAssertEqual(summary.cancelled, 2)
        XCTAssertEqual(summary.completed, 0)
        // إعادة المحاولة تحيي الملغى (البطيء سيُلغى مجددًا؟ لا:
        // نعيد الثاني فقط ونزيل البطيء).
        let snapshot = await queue.snapshot()
        let slow = snapshot.first { $0.fileName == "SLOW_1.JPG" }
        let second = snapshot.first { $0.fileName == "IMG_2.JPG" }
        if let slow { _ = await queue.remove(itemID: slow.id) }
        if let second { _ = await queue.retry(itemID: second.id) }
        await queue.waitUntilDrained()
        let after = await queue.summary()
        XCTAssertEqual(after.completed, 1)
    }

    func testQueueReceiveSpeedFromActualBytes() async {
        final class Clock: @unchecked Sendable {
            private let lock = NSLock()
            private var current = Date(timeIntervalSince1970: 1_700_000_000)
            func now() -> Date { lock.lock(); defer { lock.unlock() }; return current }
            func advance(_ seconds: TimeInterval) {
                lock.lock(); defer { lock.unlock() }
                current = current.addingTimeInterval(seconds)
            }
        }
        let clock = Clock()
        let queue = ReceiveQueue(
            processor: { _, _ in .duplicate },
            fingerprintProvider: { _ in "fp" },
            now: { clock.now() })
        await queue.recordReceivedBytes(delta: 1_000)
        clock.advance(2)
        await queue.recordReceivedBytes(delta: 3_000)
        // 4000 بايت في ثانيتين من أول عينة.
        let speed = await queue.receiveSpeedBytesPerSecond(window: 5)
        XCTAssertEqual(speed, 2_000, accuracy: 0.001)
    }
}
