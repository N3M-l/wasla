import Foundation

/// منطق الاستقبال الفوري النقي — المرحلة 04.
///
/// كل ما هنا بلا شبكة وبلا قرص: تصنيف ملف، مفتاح زوج RAW+JPEG،
/// ترتيب بوقت الالتقاط، قرار قبول، حساب سرعة من بايتات فعلية،
/// توليد كلمة مرور آمنة، وتحقق من بيانات الدخول. قابل للاختبار
/// الكامل دون كاميرا ودون جهاز.
///
/// صدق الحدود: «محمية/مقيّمة» معلومة لا تصل عبر FTP أصلًا (الكاميرا
/// ترسل اسم الملف وبايتاته فقط)، فقرار القبول يعامل غياب المعلومة
/// كغياب لا كقبول صامت: فلتر «المحمية فقط» مع معلومة مجهولة يرفض
/// صراحة. تصفية المحمية عند الإرسال عبر FTP تتم من إعدادات الكاميرا
/// نفسها إن دعمتها، لا من هنا.

/// تصنيف ملف وارد بحسب امتداده فقط — لا ادعاء عن محتواه.
enum ReceiveFileKind: String, Equatable, Sendable {
    case raw
    case jpeg
    /// صورة غير RAW/JPEG من قائمة المشروع (HEIC/PNG/TIFF...).
    case otherImage
    /// ليست صورة مقبولة (فيديو، نص، تنفيذي، بلا امتداد...).
    case unsupported

    var arabicName: String {
        switch self {
        case .raw: return "RAW"
        case .jpeg: return "JPEG"
        case .otherImage: return "صورة"
        case .unsupported: return "غير مدعومة"
        }
    }
}

/// فلتر قبول اختياري فوق الصيغة والحجم.
enum ReceiveFilter: Equatable, Sendable {
    case all
    /// المحمية فقط — يتطلب معلومة حماية معروفة فعلًا.
    case protectedOnly
    /// المقيّمة بحد أدنى (1...5) — يتطلب تقييمًا معروفًا فعلًا.
    case ratedOnly(minimum: Int)
    /// محمية أو مقيّمة بالحد الأدنى.
    case protectedOrRated(minimum: Int)
}

/// سياسة قبول الملفات الواردة.
struct ReceivePolicy: Equatable, Sendable {
    /// حد حجم ملف واحد. الافتراضي 1GB: أكبر بكثير من أي RAW من
    /// R3/R6/1D X Mark II/5D Mark IV، وسقف صلب ضد امتلاء التخزين
    /// بملف شاذ أو هجوم على الشبكة المحلية.
    var maxFileSizeBytes: Int64 = 1_073_741_824
    var filter: ReceiveFilter = .all
    /// قبول HEIC/PNG/TIFF وغيرها من قائمة صور المشروع بجانب RAW/JPEG.
    var allowOtherImages: Bool = true

    init(maxFileSizeBytes: Int64 = 1_073_741_824,
         filter: ReceiveFilter = .all,
         allowOtherImages: Bool = true) {
        self.maxFileSizeBytes = maxFileSizeBytes
        self.filter = filter
        self.allowOtherImages = allowOtherImages
    }
}

/// مرشح قبول: ما نعرفه عن ملف وارد قبل حفظه.
/// `fileSize` قد يكون nil قبل بدء النقل (FTP لا يعلن الحجم مسبقًا)،
/// و`isProtected`/`rating` nil تعني «المعلومة غير متوفرة» لا «لا».
struct ReceiveCandidate: Equatable, Sendable {
    var fileName: String
    var fileSize: Int64?
    var isProtected: Bool?
    var rating: Int?

    init(fileName: String, fileSize: Int64? = nil,
         isProtected: Bool? = nil, rating: Int? = nil) {
        self.fileName = fileName
        self.fileSize = fileSize
        self.isProtected = isProtected
        self.rating = rating
    }
}

/// سبب رفض صريح بعربية واضحة — لا رفض صامت ولا قبول مُدّعى.
enum ReceiveRejection: Equatable, Sendable {
    case invalidFileName(String)
    case unsupportedFormat(extension: String)
    case emptyFile
    case fileTooLarge(size: Int64, limit: Int64)
    case notProtected
    case protectionUnknown
    case ratingTooLow(rating: Int, minimum: Int)
    case ratingUnknown(minimum: Int)

    var arabicMessage: String {
        switch self {
        case .invalidFileName(let name):
            return "اسم الملف «\(name)» غير آمن أو غير صالح، فرفُض الاستقبال."
        case .unsupportedFormat(let ext):
            return ext.isEmpty
                ? "ملف بلا امتداد صورة معروف، فرفُض الاستقبال. وَصلة تستقبل الصور فقط."
                : "الصيغة «\(ext)» ليست صورة مقبولة في الاستقبال الفوري، فرفُض الملف."
        case .emptyFile:
            return "وصل ملف فارغ (0 بايت)، فلم يُحفظ."
        case .fileTooLarge(let size, let limit):
            return "حجم الملف \(size) بايت يتجاوز حد الاستقبال \(limit) بايت، فرفُض."
        case .notProtected:
            return "الفلتر «المحمية فقط» مفعّل وهذه الصورة غير محمية، فلم تُستقبل."
        case .protectionUnknown:
            return "الفلتر «المحمية فقط» مفعّل لكن معلومة الحماية لا تصل بهذه الطريقة، فرفُض الملف بدل قبوله بلا تحقق."
        case .ratingTooLow(let rating, let minimum):
            return "تقييم الصورة \(rating) أقل من الحد المطلوب \(minimum)، فلم تُستقبل."
        case .ratingUnknown(let minimum):
            return "فلتر التقييم (الحد \(minimum)) مفعّل لكن التقييم لا يصل بهذه الطريقة، فرفُض الملف بدل قبوله بلا تحقق."
        }
    }
}

enum ReceiveDecision: Equatable, Sendable {
    case accept(kind: ReceiveFileKind, sanitizedFileName: String)
    case reject(ReceiveRejection)

    var isAccepted: Bool {
        if case .accept = self { return true }
        return false
    }
}

enum ReceiveLogic {

    // MARK: - التصنيف

    /// امتدادات JPEG كما في قائمة صور المشروع.
    static let jpegExtensions: Set<String> = ["JPG", "JPEG"]
    /// صور أخرى مقبولة — نفس قائمة `CameraFileInfo.isImage`.
    static let otherImageExtensions: Set<String> = ["HEIC", "HEIF", "PNG", "TIFF", "TIF"]

    static func classify(fileName: String) -> ReceiveFileKind {
        classify(extension: (fileName as NSString).pathExtension)
    }

    static func classify(extension ext: String) -> ReceiveFileKind {
        let upper = ext.uppercased()
        if RawFormat.isRaw(extension: upper) { return .raw }
        if jpegExtensions.contains(upper) { return .jpeg }
        if otherImageExtensions.contains(upper) { return .otherImage }
        return .unsupported
    }

    // MARK: - اسم ملف آمن

    /// تطهير اسم ملف وارد ضد اجتياز المسارات.
    ///
    /// يقبل مسارًا بسيطًا كما ترسله بعض الكاميرات
    /// (`/DCIM/100CANON/IMG_0001.CR3`) ويأخذ مكوّنه الأخير، لكنه
    /// يرفض صراحة أي محاولة هروب: مكوّن `..` في أي موضع، شرطة
    /// مائلة عكسية، محارف تحكم، اسم يبدأ بنقطة أو ينتهي بنقطة/مسافة،
    /// أو طول يتجاوز 255 بايت. الرفض `nil` لا إعادة تسمية صامتة،
    /// فلا يصل ملف باسم مختلف عما أرسلته الكاميرا دون علم أحد.
    static func sanitizedReceivedFileName(_ rawName: String) -> String? {
        let trimmed = rawName.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 1024 else { return nil }
        if trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
            return nil
        }
        guard !trimmed.contains("\\") else { return nil }
        let components = trimmed.split(separator: "/", omittingEmptySubsequences: true)
        guard !components.isEmpty else { return nil }
        // أي مكوّن اجتياز في المسار كله رفض، حتى لو كان الأخير سليمًا.
        guard !components.contains(".."), !components.contains(".") else { return nil }
        let name = String(components[components.count - 1])
        guard name.utf8.count <= 255 else { return nil }
        guard !name.hasPrefix("."), !name.hasSuffix("."), !name.hasSuffix(" ") else {
            return nil
        }
        // محارف ممنوعة في أسماء ملفات الأنظمة الشائعة.
        let forbidden = CharacterSet(charactersIn: ":*?\"<>|")
        guard name.unicodeScalars.allSatisfy({ !forbidden.contains($0) }) else { return nil }
        // لا بد من اسم أساسي قبل الامتداد: «.CR3» وحده ليس اسمًا.
        let base = (name as NSString).deletingPathExtension
        guard !base.isEmpty else { return nil }
        return name
    }

    // MARK: - قرار القبول

    /// قرار قبول كامل: اسم آمن، صيغة صورة، حجم ضمن الحد، وفلتر
    /// محمية/مقيّمة عند توفر المعلومة. الحجم المجهول (nil) لا يرفض
    /// هنا؛ يُفرض الحد أثناء النقل بايتًا ببايت في خادم FTP.
    static func decide(candidate: ReceiveCandidate,
                       policy: ReceivePolicy) -> ReceiveDecision {
        guard let name = sanitizedReceivedFileName(candidate.fileName) else {
            return .reject(.invalidFileName(candidate.fileName))
        }
        let kind = classify(fileName: name)
        switch kind {
        case .unsupported:
            return .reject(.unsupportedFormat(
                extension: (name as NSString).pathExtension.uppercased()))
        case .otherImage where !policy.allowOtherImages:
            return .reject(.unsupportedFormat(
                extension: (name as NSString).pathExtension.uppercased()))
        case .raw, .jpeg, .otherImage:
            break
        }
        if let size = candidate.fileSize {
            if size <= 0 { return .reject(.emptyFile) }
            if size > policy.maxFileSizeBytes {
                return .reject(.fileTooLarge(size: size, limit: policy.maxFileSizeBytes))
            }
        }
        if let rejection = filterRejection(candidate: candidate, filter: policy.filter) {
            return .reject(rejection)
        }
        return .accept(kind: kind, sanitizedFileName: name)
    }

    private static func filterRejection(candidate: ReceiveCandidate,
                                        filter: ReceiveFilter) -> ReceiveRejection? {
        switch filter {
        case .all:
            return nil
        case .protectedOnly:
            guard let isProtected = candidate.isProtected else {
                return .protectionUnknown
            }
            return isProtected ? nil : .notProtected
        case .ratedOnly(let minimum):
            guard let rating = candidate.rating else {
                return .ratingUnknown(minimum: minimum)
            }
            return rating >= minimum
                ? nil
                : .ratingTooLow(rating: rating, minimum: minimum)
        case .protectedOrRated(let minimum):
            if candidate.isProtected == true { return nil }
            if let rating = candidate.rating, rating >= minimum { return nil }
            // لا معلومة تكفي للقبول: صرّح بالسبب الأقرب.
            if candidate.isProtected == nil && candidate.rating == nil {
                return .protectionUnknown
            }
            if let rating = candidate.rating {
                return .ratingTooLow(rating: rating, minimum: minimum)
            }
            return .notProtected
        }
    }

    // MARK: - زوج RAW+JPEG

    /// مفتاح ربط الزوج: الاسم الأساسي بأحرف كبيرة بلا امتداد.
    /// `IMG_0001.CR3` و`img_0001.jpg` يشتركان المفتاح `IMG_0001`.
    /// يعيد nil لاسم بلا أساس صالح.
    static func pairKey(fileName: String) -> String? {
        guard let name = sanitizedReceivedFileName(fileName) else { return nil }
        let base = (name as NSString).deletingPathExtension
        guard !base.isEmpty else { return nil }
        return base.uppercased()
    }

    /// هل يشكل ملفان زوج RAW+JPEG فعليًا (نفس المفتاح، نوعان مختلفان)؟
    static func isRawJpegPair(_ firstName: String, _ secondName: String) -> Bool {
        guard let firstKey = pairKey(fileName: firstName),
              let secondKey = pairKey(fileName: secondName),
              firstKey == secondKey else { return false }
        let kinds: Set<ReceiveFileKind> = [classify(fileName: firstName),
                                           classify(fileName: secondName)]
        return kinds == [.raw, .jpeg]
    }

    // MARK: - ترتيب وقت الالتقاط

    /// مقارنة ترتيب الالتقاط: وقت الالتقاط أولًا، وعند غيابه وقت
    /// الوصول، ثم وقت الوصول كفاصل، ثم الاسم لثبات الترتيب.
    /// FTP لا يحمل وقت التقاط؛ يُستخرج لاحقًا من EXIF عند التكامل
    /// ويُمرر هنا، وحتى يتوفر فالترتيب بوقت الوصول بصراحة.
    static func captureOrderIsBefore(captureA: Date?, receivedA: Date, nameA: String,
                                     captureB: Date?, receivedB: Date, nameB: String) -> Bool {
        let keyA = captureA ?? receivedA
        let keyB = captureB ?? receivedB
        if keyA != keyB { return keyA < keyB }
        if receivedA != receivedB { return receivedA < receivedB }
        return nameA.uppercased() < nameB.uppercased()
    }

    /// ترتيب أي عناصر بمفاتيح التقاط/وصول/اسم مستخرجة منها.
    static func sortedByCaptureOrder<T>(
        _ items: [T],
        captureDate: (T) -> Date?,
        receivedAt: (T) -> Date,
        fileName: (T) -> String
    ) -> [T] {
        items.sorted {
            captureOrderIsBefore(captureA: captureDate($0), receivedA: receivedAt($0),
                                 nameA: fileName($0),
                                 captureB: captureDate($1), receivedB: receivedAt($1),
                                 nameB: fileName($1))
        }
    }

    // MARK: - السرعة والتقدم

    /// سرعة من بايتات فعلية وزمن فعلي — لا تقدير ولا رقم مخترع.
    static func bytesPerSecond(bytes: Int64, elapsed: TimeInterval) -> Double {
        guard bytes > 0, elapsed > 0 else { return 0 }
        return Double(bytes) / elapsed
    }

    /// عينة سرعة: بايتات تراكمية عند لحظة.
    struct SpeedSample: Equatable, Sendable {
        var date: Date
        var cumulativeBytes: Int64
        init(date: Date, cumulativeBytes: Int64) {
            self.date = date
            self.cumulativeBytes = cumulativeBytes
        }
    }

    /// سرعة نافذة منزلقة من عينات تراكمية: فرق البايتات بين أول
    /// عينة داخل النافذة وآخر عينة، على فرق زمنهما. أقل من عينتين
    /// أو زمن صفري يعني صفرًا صريحًا لا رقمًا مُخمّنًا.
    static func windowedBytesPerSecond(samples: [SpeedSample],
                                       window: TimeInterval,
                                       now: Date) -> Double {
        let sorted = samples.sorted { $0.date < $1.date }
        let inWindow = sorted.filter { now.timeIntervalSince($0.date) <= window }
        guard let first = inWindow.first, let last = inWindow.last,
              first.date < last.date else { return 0 }
        return bytesPerSecond(bytes: last.cumulativeBytes - first.cumulativeBytes,
                              elapsed: last.date.timeIntervalSince(first.date))
    }

    /// نسبة تقدم مقيّدة بين 0 و1؛ مجموع مجهول أو صفري يعني 0.
    static func progressFraction(receivedBytes: Int64, totalBytes: Int64) -> Double {
        guard totalBytes > 0, receivedBytes > 0 else { return 0 }
        return min(1, Double(receivedBytes) / Double(totalBytes))
    }

    /// تنسيق سرعة بأرقام غربية كما يفضّل المستخدم: «12.4 MB/s».
    static func formattedSpeed(bytesPerSecond speed: Double) -> String {
        guard speed > 0 else { return "0 B/s" }
        if speed < 1_024 { return String(format: "%.0f B/s", speed) }
        if speed < 1_024 * 1_024 { return String(format: "%.1f KB/s", speed / 1_024) }
        if speed < 1_024 * 1_024 * 1_024 {
            return String(format: "%.1f MB/s", speed / (1_024 * 1_024))
        }
        return String(format: "%.2f GB/s", speed / (1_024 * 1_024 * 1_024))
    }

    // MARK: - كلمة مرور آمنة وبيانات دخول

    /// أبجدية كلمة المرور المولدة: بلا محارف ملتبسة (0/O و1/l/I)
    /// لأنها تُكتب يدويًا على شاشة الكاميرا.
    static let passwordAlphabet =
        "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789"

    /// توليد كلمة مرور من مولّد نظام آمن (SystemRandomNumberGenerator).
    /// الطول يُقيّد بين 8 و64. لا تُحفظ هنا ولا في أي مكان: الحفظ
    /// مسؤولية التكامل عبر Keychain (`KeychainSecretStore`) فقط.
    static func generatePassword(length: Int = 16) -> String {
        var generator = SystemRandomNumberGenerator()
        return generatePassword(length: length, using: &generator)
    }

    /// توليد بمولّد مُمرر — للاختبار الحتمي. الاختيار بلا انحياز
    /// عبر `next(upperBound:)`.
    static func generatePassword<G: RandomNumberGenerator>(
        length: Int, using generator: inout G
    ) -> String {
        let clamped = min(64, max(8, length))
        let alphabet = Array(passwordAlphabet)
        var result = ""
        result.reserveCapacity(clamped)
        for _ in 0..<clamped {
            let index = Int(generator.next(upperBound: UInt64(alphabet.count)))
            result.append(alphabet[index])
        }
        return result
    }

    /// اسم مستخدم صالح لخادم الاستقبال: 3...32 محرفًا من حروف
    /// وأرقام ونقطة وشرطة وشرطة سفلية، لا يبدأ بنقطة.
    static func isValidUsername(_ username: String) -> Bool {
        guard (3...32).contains(username.count), !username.hasPrefix(".") else {
            return false
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        return username.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// كلمة مرور مضبوطة يدويًا صالحة: 8...64 محرفًا، بلا مسافات
    /// ولا محارف تحكم (تُكتب على الكاميرا وتُرسل في سطر FTP واحد).
    static func isValidPassword(_ password: String) -> Bool {
        guard (8...64).contains(password.count) else { return false }
        return password.unicodeScalars.allSatisfy { $0.value > 0x20 && $0.value != 0x7F }
    }

    /// مطابقة بيانات دخول بزمن ثابت: لا تسريب لموضع أول اختلاف
    /// عبر توقيت الرد، ولا قصر دائرة بين الاسم وكلمة المرور.
    static func credentialsMatch(providedUsername: String, providedPassword: String,
                                 expectedUsername: String, expectedPassword: String) -> Bool {
        let userOK = constantTimeEqual(providedUsername, expectedUsername)
        let passwordOK = constantTimeEqual(providedPassword, expectedPassword)
        return userOK && passwordOK
    }

    static func constantTimeEqual(_ first: String, _ second: String) -> Bool {
        let firstBytes = Array(first.utf8)
        let secondBytes = Array(second.utf8)
        var difference = firstBytes.count ^ secondBytes.count
        let count = max(firstBytes.count, secondBytes.count)
        for index in 0..<count {
            let a: UInt8 = index < firstBytes.count ? firstBytes[index] : 0
            let b: UInt8 = index < secondBytes.count ? secondBytes[index] : 0
            difference |= Int(a ^ b)
        }
        return difference == 0
    }
}
