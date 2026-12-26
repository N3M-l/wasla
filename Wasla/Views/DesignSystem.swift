import SwiftUI

/// نظام تصميم وَصلة — أسلوب Lightroom Mobile (إعادة تصميم 2026-12-27):
/// رمادي داكن محايد لا أسود، ألواح أفتح قليلًا، نص أبيض/رمادي،
/// ولون تمييز واحد هادئ يُستخدم باقتصاد (تحديد وحالة نشطة فقط).
/// خطوط صغيرة مهنية وأشرطة نحيفة بأيقونات بدل العناوين الضخمة.
enum WaslaTheme {
    /// خلفية الشاشات: رمادي داكن محايد.
    static let background = Color(red: 0.11, green: 0.11, blue: 0.12)
    /// الألواح والأشرطة: أفتح قليلًا من الخلفية.
    static let panel = Color(red: 0.16, green: 0.16, blue: 0.17)
    /// لوح مرتفع: حالة محددة أو عنصر فوق لوح.
    static let panelElevated = Color(red: 0.21, green: 0.21, blue: 0.22)
    /// خطوط فاصلة رفيعة.
    static let hairline = Color.white.opacity(0.12)
    static let textPrimary = Color.white.opacity(0.92)
    static let textSecondary = Color.white.opacity(0.60)
    /// لون التمييز الوحيد: أزرق هادئ للتحديد والحالة النشطة فقط.
    static let accent = Color(red: 0.36, green: 0.63, blue: 0.95)
    /// تحذير/رفض فقط، لا لون أزرار عام.
    static let warning = Color(red: 0.95, green: 0.62, blue: 0.25)
    static let danger = Color(red: 0.92, green: 0.42, blue: 0.42)
}

extension View {
    /// خلفية ونص نظام التصميم على شاشة كاملة.
    func waslaScreen() -> some View {
        self
            .background(WaslaTheme.background)
            .foregroundStyle(WaslaTheme.textPrimary)
    }
}

/// خط فاصل رفيع أفقي بلون النظام.
struct WaslaHairline: View {
    var body: some View {
        Rectangle()
            .fill(WaslaTheme.hairline)
            .frame(height: 1)
    }
}

/// شريط علوي نحيف: عنوان صغير ووصف اختياري، بلا عنوان تنقل ضخم.
struct WaslaTopBar: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(WaslaTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(WaslaTheme.panel)
            WaslaHairline()
        }
    }
}

/// زر أيقونة بهدف لمس 44×44 على الأقل، كما في أشرطة Lightroom.
struct WaslaIconButton: View {
    let icon: String
    let label: String
    var isSelected: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .regular))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? WaslaTheme.accent : WaslaTheme.textPrimary)
        .opacity(isDisabled ? 0.32 : 1)
        .disabled(isDisabled)
        .accessibilityLabel(label)
    }
}
