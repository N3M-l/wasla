import Foundation

/// أدلة ربط عربية لكل طراز أولوية ولكل ماركة — خطوات عملية من قوائم
/// الكاميرات كما هي معروفة عمومًا، مع تصريح أن أسماء القوائم تختلف
/// بالفيرموير واللغة، وأن الدليل لا يعني دعمًا مثبتًا: كل طراز
/// «يحتاج اختبار جهاز» حتى ينجح اتصال وتصفح ونقل فعلي عليه.
struct CameraGuide: Identifiable, Equatable {
    let id: String
    let title: String
    let brandID: String
    /// طرق يُجرَّب بها هذا الطراز أولًا، بترتيب الأفضلية العملية.
    let transports: [CameraTransportKind]
    let steps: [String]
    let notes: [String]
}

enum CameraGuides {
    static let priority: [CameraGuide] = [
        CameraGuide(
            id: "canon-r3", title: "Canon EOS R3", brandID: "canon",
            transports: [.ptpIP, .ftp, .usb],
            steps: [
                "واي فاي: من قائمة الشبكة فعّل Wi-Fi، ثم «الاتصال بالهاتف/الكمبيوتر» أو نقطة وصول الكاميرا، ودوّن عنوان IP الظاهر وأدخله في وَصلة مع المنفذ 15740.",
                "شبكة سلكية: وصّل كابل Ethernet، فعّل الشبكة السلكية من قائمة الاتصال، وخذ عنوان IP من حالة الشبكة.",
                "FTP: من إعدادات نقل FTP في الكاميرا أدخل عنوان خادمك واسم المستخدم وكلمة المرور، أو صِل وَصلة بخادم FTP نفسه للتصفح والتنزيل.",
                "USB: وصّل كابل USB-C واختر وضع الاستيراد/PTP إن سألت الكاميرا، ثم ابحث في وَصلة عن كاميرات USB.",
            ],
            notes: [
                "CCAPI الرسمي من كانون يدعم R3 لكنه يحتاج تفعيلًا بأداة كانون واعتماد مطوّر؛ لم يُدمج بعد.",
                "قد تطلب الكاميرا تأكيد الاقتران على شاشتها عند أول اتصال PTP/IP.",
            ]),
        CameraGuide(
            id: "canon-r6", title: "Canon EOS R6", brandID: "canon",
            transports: [.ptpIP, .usb],
            steps: [
                "واي فاي: فعّل Wi-Fi من قائمة الشبكة، اختر الاتصال بالهاتف أو نقطة وصول الكاميرا، ودوّن عنوان IP وأدخله في وَصلة (منفذ 15740).",
                "USB: وصّل كابل USB-C واختر وضع الاستيراد/PTP إن ظهر، ثم ابحث عن كاميرات USB في وَصلة.",
                "بلوتوث R6 للاقتران والتحكم الخفيف عبر تطبيق كانون؛ لا ينقل ملفات RAW، فلا تعتمد عليه للنقل.",
            ],
            notes: [
                "لا منفذ Ethernet في R6 الأصلية؛ الشبكة السلكية غير متاحة لها.",
                "CCAPI يدعم R6 بعد تفعيله بأداة كانون؛ لم يُدمج بعد لشرط الاعتماد.",
            ]),
        CameraGuide(
            id: "canon-5d", title: "Canon EOS 5D (كل الأجيال)", brandID: "canon",
            transports: [.usb],
            steps: [
                "حدّد الجيل أولًا: 5D وMark II وMark III بلا واي فاي مدمج غالبًا؛ Mark IV فيها واي فاي وNFC وGPS.",
                "USB هو الطريق المضمون لكل الأجيال: كابل USB ووضع PTP/استيراد، ثم بحث USB في وَصلة.",
                "Mark IV واي فاي: فعّل Wi-Fi من قائمة الاتصال ودوّن IP وجرّب PTP/IP منفذ 15740.",
                "الأجيال الأقدم: قارئ بطاقة CF/SD مع استيراد المجلد الخارجي في شاشة المباراة أسرع وأضمن من أي ربط.",
            ],
            notes: [
                "جيل كاميرتك غير محسوم عندنا؛ الدليل يغطي الكل ولا يفترض جيلًا.",
                "لا CCAPI لأجيال 5D؛ الاعتماد على PTP/USB القياسي فقط.",
            ]),
        CameraGuide(
            id: "canon-1dx", title: "Canon EOS-1D X (كل الأجيال)", brandID: "canon",
            transports: [.usb, .ftp, .ptpIP],
            steps: [
                "حدّد الجيل: الأصلي وMark II شبكتهما Ethernet سلكية أساسًا (وFTP)، وMark III فيه واي فاي مدمج وEthernet وFTP.",
                "Ethernet/FTP: وصّل الكابل، فعّل الشبكة من قائمة الاتصال، واضبط خادم FTP أو دوّن IP للتجربة عبر PTP/IP.",
                "Mark III واي فاي: فعّل Wi-Fi ودوّن IP وجرّب PTP/IP منفذ 15740.",
                "USB متاح لكل الأجيال للتصفح والتنزيل عبر كابل.",
            ],
            notes: [
                "جيل كاميرتك غير محسوم؛ طريقة الربط تختلف جذريًا بين الأجيال فلا نفترض.",
                "CCAPI يدعم 1D X Mark III فقط من هذه العائلة وبعد تفعيل كانون؛ لم يُدمج بعد.",
            ]),
    ]

    /// دليل عام لكل ماركة توسّع — هيكل جاهز يثبت موديلًا موديلًا.
    static let brands: [CameraGuide] = [
        CameraGuide(
            id: "nikon", title: "Nikon — نيكون", brandID: "nikon",
            transports: [.ptpIP, .usb, .ftp],
            steps: [
                "فعّل Wi-Fi من قائمة الشبكة (SnapBridge/اتصال بالكمبيوتر) ودوّن IP وجرّب PTP/IP منفذ 15740.",
                "الموديلات الاحترافية فيها Ethernet وFTP: اضبطهما من قائمة الشبكة.",
                "USB بكابل ووضع PTP للتصفح والتنزيل.",
            ],
            notes: ["اقتران SnapBridge قد يربط الكاميرا بهوية عميل معينة؛ إعادة الاقتران قد تلزم."]),
        CameraGuide(
            id: "sony", title: "Sony — سوني", brandID: "sony",
            transports: [.ptpIP, .usb, .ftp],
            steps: [
                "فعّل Wi-Fi و«التحكم عن بعد» أو نقل FTP من قائمة الشبكة بحسب الموديل، ودوّن IP.",
                "USB: اختر وضع نقل الصور/PTP لا التخزين الشامل إن سألت الكاميرا.",
            ],
            notes: ["Sony Camera Remote SDK بشروط ترخيص سوني؛ لم يُدمج. PTP/IP القياسي هو المسار الحالي."]),
        CameraGuide(
            id: "fujifilm", title: "Fujifilm — فوجي فيلم", brandID: "fujifilm",
            transports: [.ptpIP, .usb],
            steps: [
                "فعّل Wi-Fi من قائمة الاتصال ودوّن IP وجرّب PTP/IP.",
                "USB بوضع قارئ بطاقة أو PTP بحسب الموديل.",
            ],
            notes: ["بروتوكول فوجي اللاسلكي فيه خصوصيات شركة؛ القياسي قد لا يكفي كل موديل."]),
        CameraGuide(
            id: "panasonic", title: "Panasonic — باناسونيك", brandID: "panasonic",
            transports: [.ptpIP, .usb, .ftp],
            steps: [
                "فعّل Wi-Fi من قائمة الشبكة ودوّن IP وجرّب PTP/IP.",
                "بعض موديلات S فيها Ethernet وFTP من قائمة الشبكة.",
                "USB بوضع PTP/استيراد.",
            ],
            notes: ["لا واجهة مطوّر عامة؛ القياسي فقط حتى اختبار موديل بعينه."]),
        CameraGuide(
            id: "om-system", title: "OM System — أولمبس سابقًا", brandID: "om-system",
            transports: [.ptpIP, .usb],
            steps: [
                "فعّل Wi-Fi من قائمة الاتصال ودوّن IP وجرّب PTP/IP.",
                "USB بوضع التخزين/PTP بحسب ما يعرضه الجسم.",
            ],
            notes: ["تطبيق الشركة يستخدم بروتوكولًا خاصًا جزئيًا؛ القياسي يحتاج إثباتًا لكل موديل."]),
        CameraGuide(
            id: "leica", title: "Leica — لايكا", brandID: "leica",
            transports: [.ptpIP, .usb],
            steps: [
                "فعّل Wi-Fi من قائمة الاتصال ودوّن IP وجرّب PTP/IP.",
                "USB-C بكابل ووضع PTP إن توفر.",
            ],
            notes: ["ملفات DNG تُستورد أصلًا في شاشة المباراة؛ الربط الحي يحتاج اختبار موديل."]),
        CameraGuide(
            id: "pentax", title: "Pentax — بنتاكس", brandID: "pentax",
            transports: [.ptpIP, .usb],
            steps: [
                "الموديلات ذات Wi-Fi: فعّله من القائمة ودوّن IP وجرّب PTP/IP.",
                "USB بكابل ووضع PTP/MSC بحسب الجسم.",
            ],
            notes: ["PEF وDNG مدعومة استيرادًا؛ الربط الحي يحتاج اختبار موديل."]),
    ]

    static var all: [CameraGuide] { priority + brands }
}
