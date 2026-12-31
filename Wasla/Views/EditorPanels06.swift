import SwiftUI

/// لوحات المرحلة 06: منحنى درجات، مزج ألوان HSL، تدرج ألوان،
/// قص واستقامة — بمرجع المحرر البصري: ألواح محايدة، لون نعناعي
/// للمفعّل، منزلقات بقيم رقمية وإعادة ضبط بالضغط المزدوج.

/// صف منزلق مستقل للوحات 06 بنفس شكل منزلقات المحرر.
enum EditorLabels {
    private static let english = [
        "تعديل":"Edit","قص":"Crop","أقنعة":"Masks","أنماط":"Presets","تقييم":"Rate",
        "الإضاءة":"Light","اللون":"Color","المنحنى":"Curve","التأثيرات":"Effects",
        "التفاصيل":"Detail","إزالة النويز":"Noise","البصريات":"Optics",
        "التعريض":"Exposure","التباين":"Contrast","الإضاءات":"Highlights","الظلال":"Shadows",
        "الأبيض":"Whites","الأسود":"Blacks","الحرارة":"Temp","الصبغة":"Tint",
        "الحيوية":"Vibrance","التشبع":"Saturation","مزج الألوان":"Mixer","تدرج الألوان":"Grading",
        "توازن اللون":"White balance","الملمس":"Texture","الوضوح":"Clarity","إزالة الضباب":"Dehaze",
        "تظليل الحواف":"Vignette","الحدة":"Sharpen","حفظ التفاصيل":"Detail",
        "نويز الإضاءة":"Luminance","نويز اللون":"Color","ضوضاء الإضاءة":"Luminance",
        "ضوضاء اللون":"Color","درجة اللون":"Hue","السطوع":"Luminance","القوة":"Strength",
        "التوازن":"Balance","الاستقامة":"Straighten","الوسط":"Midtones","قوة نويز AI":"AI strength",
        "بداية أفقية":"Start X","بداية عمودية":"Start Y","نهاية أفقية":"End X","نهاية عمودية":"End Y",
        "نعومة التدرج":"Softness","نعومة الحافة":"Feather","حجم الفرشاة":"Brush size",
        "مركز أفقي":"Center X","مركز عمودي":"Center Y","نصف قطر أفقي":"Radius X","نصف قطر عمودي":"Radius Y",
        "الأقنعة":"Masks","التحكم":"Controls","قص وسجل":"Crop & log","الشكل":"Shape",
        "التعديلات":"Adjustments","تقليل النويز":"Denoise"
    ]
    static func localized(_ key: String, _ locale: Locale) -> String {
        locale.language.languageCode?.identifier == "en" ? english[key] ?? key : key
    }
}

struct PanelSliderRow: View {
    @Environment(\.locale) private var locale
    private var caption: String { EditorLabels.localized(title, locale) }
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var gradient: [Color]? = nil
    var resetValue: Double = 0
    var format: (Double) -> String = { String(format: "%+.0f", $0.rounded()) }
    let onEditingChanged: (Bool) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(caption)
                .font(WaslaTheme.studio(14))
                .lineLimit(1).minimumScaleFactor(0.72)
                .frame(width: 78, alignment: .leading)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { reset() }
                .accessibilityHint("اضغط مرتين لإعادة الضبط")
                .accessibilityAction(named: Text("إعادة الضبط")) { reset() }
            EditorSlider(value: $value, range: range, gradient: gradient,
                         accessibilityLabel: caption,
                         accessibilityValue: format(value),
                         onEditingChanged: onEditingChanged)
                .frame(maxWidth: .infinity)
            Text(format(value))
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundStyle(WaslaTheme.accent)
                .lineLimit(1).minimumScaleFactor(0.75)
                .environment(\.layoutDirection, .leftToRight)
                .frame(width: 48, alignment: .trailing)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { reset() }
                .accessibilityIdentifier("editor-slider-value")
        }
    }

    private func reset() {
        onEditingChanged(true)
        value = resetValue
        onEditingChanged(false)
    }
}

// MARK: - منحنى الدرجات

/// منحنى خمس نقاط تُسحب عموديًا، بخلفية شبكة وهيستوغرام ضمني
/// خفيف، وزر تصفير. السحب يدخل مكدس التراجع عبر onEditingChanged.
struct CurveEditorView: View {
    @Binding var points: [CurvePoint]
    let onEditingChanged: (Bool) -> Void
    @State private var draggingIndex: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geometry in
                let size = geometry.size
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(WaslaTheme.background)
                    grid(size: size)
                    curvePath(size: size)
                        .stroke(WaslaTheme.textPrimary, lineWidth: 2)
                    ForEach(Array(points.enumerated()), id: \.offset) { pair in
                        Circle()
                            .fill(draggingIndex == pair.offset
                                  ? WaslaTheme.accent : Color.white)
                            .frame(width: 16, height: 16)
                            .overlay(Circle().strokeBorder(
                                Color.black.opacity(0.5), lineWidth: 1))
                            .position(x: CGFloat(pair.element.x) * size.width,
                                      y: (1 - CGFloat(pair.element.y))
                                          * size.height)
                            .highPriorityGesture(dragGesture(index: pair.offset,
                                                 size: size))
                            .accessibilityLabel(
                                "نقطة منحنى \(pair.offset + 1)")
                            .accessibilityValue(
                                "\(Int((pair.element.y * 100).rounded()))")
                    }
                }
                .environment(\.layoutDirection, .leftToRight)
            }
            .frame(height: 190)
            .accessibilityIdentifier("editor-curve")
            HStack(spacing: 8) {
                Text("اسحب النقاط — الظلال يسارًا والإضاءات يمينًا")
                    .font(.caption2)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("تصفير المنحنى") {
                    onEditingChanged(true)
                    points = CurvePoint.identity
                    onEditingChanged(false)
                }
                .font(.subheadline)
                .frame(minHeight: 44)
                .foregroundStyle(WaslaTheme.accent)
                .disabled(points == CurvePoint.identity)
                .accessibilityIdentifier("editor-curve-reset")
            }
        }
    }

    private func grid(size: CGSize) -> some View {
        Path { path in
            for step in 1...3 {
                let x = size.width * CGFloat(step) / 4
                let y = size.height * CGFloat(step) / 4
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
        }
        .stroke(WaslaTheme.hairline, lineWidth: 1)
    }

    private func curvePath(size: CGSize) -> Path {
        let sorted = points.sorted { $0.x < $1.x }
        var path = Path()
        guard let first = sorted.first else { return path }
        path.move(to: CGPoint(x: CGFloat(first.x) * size.width,
                              y: (1 - CGFloat(first.y)) * size.height))
        for point in sorted.dropFirst() {
            path.addLine(to: CGPoint(x: CGFloat(point.x) * size.width,
                                     y: (1 - CGFloat(point.y)) * size.height))
        }
        return path
    }

    private func dragGesture(index: Int, size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { gesture in
                if draggingIndex == nil {
                    draggingIndex = index
                    onEditingChanged(true)
                }
                guard points.indices.contains(index), size.height > 0
                else { return }
                let y = 1 - Double(gesture.location.y / size.height)
                points[index].y = min(max(y, 0), 1)
            }
            .onEnded { _ in
                draggingIndex = nil
                onEditingChanged(false)
            }
    }
}

// MARK: - مزج الألوان HSL

/// دوائر قنوات الألوان الثماني كما مرجع اللون، والمختارة بإطار،
/// وتحتها درجة/تشبع/سطوع القناة.
struct HSLPanel: View {
    @Binding var hsl: HSLAdjustments
    let onEditingChanged: (Bool) -> Void
    @State private var selected = "red"

    private static let channelColors: [(name: String, label: String,
                                        color: Color)] = [
        ("red", "أحمر", .red), ("orange", "برتقالي", .orange),
        ("yellow", "أصفر", .yellow), ("green", "أخضر", .green),
        ("aqua", "سماوي", .cyan), ("blue", "أزرق", .blue),
        ("purple", "بنفسجي", .purple), ("magenta", "وردي", .pink),
    ]

    private var channelBinding: Binding<HSLChannelAdjustment> {
        Binding(get: { hsl.channel(named: selected) },
                set: { hsl.setChannel($0, named: selected) })
    }

    private var activeColor: Color {
        Self.channelColors.first { $0.name == selected }?.color ?? .red
    }

    private var hueStops: [Color] {
        let channels = Self.channelColors
        let index = channels.firstIndex { $0.name == selected } ?? 0
        return [channels[(index + channels.count - 1) % channels.count].color,
                activeColor, channels[(index + 1) % channels.count].color]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44, maximum: 54), spacing: 0)], spacing: 0) {
                    ForEach(Self.channelColors, id: \.name) { channel in
                        Button { selected = channel.name } label: {
                            Circle().fill(channel.color)
                                .frame(width: 22, height: 22)
                                .padding(3)
                                .overlay(Circle().stroke(selected == channel.name
                                    ? WaslaTheme.textPrimary : .clear, lineWidth: 1.5))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("قناة \(channel.label)")
                        .accessibilityIdentifier("editor-hsl-channel-\(channel.name)")
                        .accessibilityAddTraits(selected == channel.name ? .isSelected : [])
                    }
                }
            PanelSliderRow(
                title: "درجة اللون",
                value: Binding(get: { channelBinding.wrappedValue.hue },
                               set: { channelBinding.wrappedValue.hue = $0 }),
                range: -100...100, gradient: hueStops,
                onEditingChanged: onEditingChanged)
            PanelSliderRow(
                title: "التشبع",
                value: Binding(
                    get: { channelBinding.wrappedValue.saturation },
                    set: { channelBinding.wrappedValue.saturation = $0 }),
                range: -100...100, gradient: [.gray, activeColor],
                onEditingChanged: onEditingChanged)
            PanelSliderRow(
                title: "السطوع",
                value: Binding(
                    get: { channelBinding.wrappedValue.luminance },
                    set: { channelBinding.wrappedValue.luminance = $0 }),
                range: -100...100, gradient: [.black, activeColor, .white],
                onEditingChanged: onEditingChanged)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor-hsl")
    }
}

// MARK: - تدرج الألوان

/// تدرج ظلال/وسط/إضاءات: اختيار المنطقة ثم درجة اللون وقوته،
/// وتوازن يزيح نقطة الوسط.
struct GradingPanel: View {
    @Environment(\.locale) private var locale
    @Binding var grading: ColorGrading
    let onEditingChanged: (Bool) -> Void
    @State private var zone = "shadows"

    private var wheelBinding: Binding<GradeWheel> {
        Binding(
            get: {
                switch zone {
                case "midtones": return grading.midtones
                case "highlights": return grading.highlights
                default: return grading.shadows
                }
            },
            set: { value in
                switch zone {
                case "midtones": grading.midtones = value
                case "highlights": grading.highlights = value
                default: grading.shadows = value
                }
            })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("تدرج الألوان")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            HStack(spacing: 8) {
                zoneButton("shadows", label: "الظلال")
                zoneButton("midtones", label: "الوسط")
                zoneButton("highlights", label: "الإضاءات")
            }
            PanelSliderRow(
                title: "درجة اللون",
                value: Binding(get: { wheelBinding.wrappedValue.hue },
                               set: { wheelBinding.wrappedValue.hue = $0 }),
                range: 0...360,
                gradient: [.red, .yellow, .green, .cyan, .blue,
                           .purple, .red],
                format: { "\(Int($0.rounded()))°" },
                onEditingChanged: onEditingChanged)
            PanelSliderRow(
                title: "القوة",
                value: Binding(get: { wheelBinding.wrappedValue.strength },
                               set: { wheelBinding.wrappedValue.strength = $0 }),
                range: 0...100,
                format: { "\(Int($0.rounded()))" },
                onEditingChanged: onEditingChanged)
            PanelSliderRow(
                title: "التوازن", value: $grading.balance,
                range: -100...100, onEditingChanged: onEditingChanged)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor-grading")
    }

    private func zoneButton(_ id: String, label: String) -> some View {
        let isSelected = zone == id
        return Button {
            zone = id
        } label: {
            Text(EditorLabels.localized(label, locale))
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(isSelected ? WaslaTheme.accentSoft
                                       : WaslaTheme.background,
                            in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(
                    isSelected ? WaslaTheme.accent : WaslaTheme.hairline,
                    lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? WaslaTheme.accent
                                    : WaslaTheme.textPrimary)
        .accessibilityIdentifier("editor-zone-\(id)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - القص والاستقامة

/// قص بنسب مرجع القص (حر/أصلي/3:2/1:1/4:5/16:9) وتدوير وقلب
/// واستقامة بمقياس درجات. المستطيل يطبق فورًا على المعاينة.
struct CropPanel: View {
    @Binding var crop: CropSettings
    @Binding var straighten: Double
    /// نسبة عرض الصورة لارتفاعها لحساب مستطيل النسبة
    let imageAspect: Double
    let onEditingChanged: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            straightenScale
            PanelSliderRow(
                title: "الاستقامة", value: $straighten, range: -15...15,
                format: { String(format: "%+.1f°", $0) },
                onEditingChanged: onEditingChanged)
            aspectChips
            HStack(spacing: 8) {
                cropAction(icon: "rotate.right", label: "تدوير",
                           identifier: "editor-crop-rotate",
                           isActive: crop.quarterTurns != 0) {
                    change { crop.quarterTurns = (crop.quarterTurns + 1) % 4 }
                }
                cropAction(icon: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                           label: "قلب أفقي",
                           identifier: "editor-crop-flip-horizontal",
                           isActive: crop.flipHorizontal) {
                    change { crop.flipHorizontal.toggle() }
                }
                cropAction(icon: "arrow.up.and.down.righttriangle.up.righttriangle.down",
                           label: "قلب عمودي",
                           identifier: "editor-crop-flip-vertical",
                           isActive: crop.flipVertical) {
                    change { crop.flipVertical.toggle() }
                }
            }
            HStack(spacing: 8) {
                Button("إلغاء القص") {
                    change {
                        crop = CropSettings()
                        straighten = 0
                    }
                }
                .font(.subheadline)
                .frame(minHeight: 44)
                .foregroundStyle(WaslaTheme.danger)
                .disabled(crop.isFullFrame && straighten == 0)
                .accessibilityIdentifier("editor-crop-reset")
                Spacer(minLength: 4)
                Text(cropSummary)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(1)
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
        // contain حتى لا يطغى معرّف الحاوية على معرّفات
        // أزرار التدوير/القلب داخلها (بناء 13 واجهة)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor-crop")
    }

    private var cropSummary: String {
        let widthPercent = Int((crop.width * 100).rounded())
        let heightPercent = Int((crop.height * 100).rounded())
        return "\(crop.aspectName) — \(widthPercent)%×\(heightPercent)%"
    }

    /// مقياس استقامة بعلامات كما مرجع القص، والمؤشر أحمر.
    private var straightenScale: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack {
                HStack(spacing: 0) {
                    ForEach(-15...15, id: \.self) { degree in
                        Rectangle()
                            .fill(WaslaTheme.textSecondary
                                .opacity(degree % 5 == 0 ? 0.9 : 0.4))
                            .frame(width: 1,
                                   height: degree % 5 == 0 ? 14 : 8)
                            .frame(maxWidth: .infinity)
                    }
                }
                Rectangle()
                    .fill(WaslaTheme.accent)
                    .frame(width: 2, height: 20)
                    .offset(x: CGFloat(straighten / 15) * (width / 2 - 8))
            }
            .environment(\.layoutDirection, .leftToRight)
        }
        .frame(height: 22)
        .accessibilityHidden(true)
    }

    private var aspectChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(CropGeometry.aspectRatios, id: \.name) { aspect in
                    let isSelected = crop.aspectName == aspect.name
                    Button {
                        change {
                            var updated = crop
                            updated.aspectName = aspect.name
                            if aspect.name == "حر" {
                                crop = updated
                            } else {
                                crop = CropGeometry.applyingAspect(
                                    to: updated,
                                    imageSize: CGSize(
                                        width: imageAspect * 1000,
                                        height: 1000))
                            }
                        }
                    } label: {
                        Text(aspect.name)
                            .font(.subheadline
                                .weight(isSelected ? .semibold : .regular))
                            .lineLimit(1)
                            .frame(minWidth: 56, minHeight: 44)
                            .padding(.horizontal, 6)
                            .background(isSelected ? WaslaTheme.accentSoft
                                                   : WaslaTheme.background,
                                        in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(isSelected ? WaslaTheme.accent
                                                         : WaslaTheme.hairline,
                                              lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(isSelected ? WaslaTheme.accent
                                                : WaslaTheme.textPrimary)
                    .accessibilityLabel("نسبة قص \(aspect.name)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    private func cropAction(icon: String, label: String,
                            identifier: String, isActive: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 17))
                Text(label)
                    .font(.caption2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(isActive ? WaslaTheme.accentSoft
                                 : WaslaTheme.background,
                        in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isActive ? WaslaTheme.accent
                                       : WaslaTheme.hairline,
                              lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isActive ? WaslaTheme.accent
                                  : WaslaTheme.textPrimary)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func change(_ mutate: () -> Void) {
        onEditingChanged(true)
        mutate()
        onEditingChanged(false)
    }
}

/// اختيار مجموعات الإعدادات للصق الانتقائي (محرر ومكتبة).
struct CopyGroupsSheet: View {
    var targetCount: Int = 1
    let onApply: (Set<EditGroup>) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<EditGroup> = EditGroup.defaults

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("لصق إعدادات مختارة")
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("إلغاء") { dismiss() }
                    .font(.subheadline)
                    .frame(minWidth: 56, minHeight: 44)
            }
            .padding(.horizontal, 16)
            .background(WaslaTheme.panel)
            WaslaHairline()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(EditGroup.allCases) { group in
                        Button {
                            if selected.contains(group) {
                                selected.remove(group)
                            } else {
                                selected.insert(group)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selected.contains(group)
                                      ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(
                                        selected.contains(group)
                                            ? WaslaTheme.accent
                                            : WaslaTheme.textSecondary)
                                Text(group.rawValue)
                                    .font(.subheadline)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                            }
                            .frame(minHeight: 50)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(WaslaTheme.textPrimary)
                        .padding(.horizontal, 16)
                        .accessibilityAddTraits(selected.contains(group)
                                                ? .isSelected : [])
                        WaslaHairline()
                            .padding(.horizontal, 16)
                    }
                }
            }
            .background(WaslaTheme.background)
            WaslaHairline()
            Button {
                onApply(selected)
                dismiss()
            } label: {
                Text("تطبيق على \(targetCount) صورة")
                    .font(.headline)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(WaslaTheme.accent,
                                in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .opacity(selected.isEmpty ? 0.35 : 1)
            .disabled(selected.isEmpty)
            .padding(16)
            .background(WaslaTheme.panel)
            .accessibilityIdentifier("copy-groups-apply")
        }
        .waslaScreen()
        .presentationDetents([.medium, .large])
    }
}
