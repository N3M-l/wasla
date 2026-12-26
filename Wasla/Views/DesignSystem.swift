import SwiftUI

/// نظام تصميم وَصلة — مرجع المحرر البصري الملزم (2026-12-27):
/// أسود/رمادي داكن جدًا، ألواح ‎#1c1c1e‎ تقريبًا، أحمر مرجاني
/// ‎#FF4D4D‎ تقريبًا للتمييز والتصدير والحالة المفعّلة فقط،
/// نص أبيض وقيم رمادية. خطوط صغيرة مهنية وأشرطة نحيفة بأيقونات
/// بدل العناوين الضخمة، كما في مرجعَي الآيفون والآيباد.
enum WaslaTheme {
    /// خلفية الشاشات: أسود تقريبًا كما في المرجع.
    static let background = Color(red: 0.035, green: 0.035, blue: 0.04)
    /// الألواح والأشرطة: ‎#1c1c1e‎ تقريبًا.
    static let panel = Color(red: 0.11, green: 0.11, blue: 0.118)
    /// لوح مرتفع: حالة محددة أو عنصر فوق لوح (‎#2c2c2e‎ تقريبًا).
    static let panelElevated = Color(red: 0.173, green: 0.173, blue: 0.18)
    /// خطوط فاصلة رفيعة.
    static let hairline = Color.white.opacity(0.14)
    static let textPrimary = Color.white.opacity(0.94)
    /// قيم المنزلقات والنصوص الثانوية: رمادي كما في المرجع.
    static let textSecondary = Color.white.opacity(0.55)
    /// الأحمر المرجاني ‎#FF4D4D‎: تصدير وتمييز ومفعّل فقط، باقتصاد.
    static let accent = Color(red: 1.0, green: 0.302, blue: 0.302)
    /// تعبئة حمراء خفيفة لخلفية العنصر المفعّل.
    static let accentSoft = accent.opacity(0.16)
    /// تحذير فقط، لا لون أزرار عام.
    static let warning = Color(red: 0.95, green: 0.62, blue: 0.25)
    /// رفض/حذف: أعمق قليلًا من لون التمييز حتى لا يلتبس به.
    static let danger = Color(red: 0.92, green: 0.30, blue: 0.32)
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

/// شريط علوي نحيف أسود: عنوان صغير ووصف اختياري، بلا عنوان تنقل ضخم.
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
            .background(WaslaTheme.background)
            WaslaHairline()
        }
    }
}

/// زر أيقونة بهدف لمس 44×44 على الأقل، كما في أشرطة المرجع.
/// المفعّل بالأحمر المرجاني، والمعطّل باهت بوضوح.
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
        .opacity(isDisabled ? 0.30 : 1)
        .disabled(isDisabled)
        .accessibilityLabel(label)
    }
}

/// زر أساسي أحمر ممتلئ كما زر «تصدير» في المرجع — للفعل الأساسي
/// الوحيد في الشاشة، لا يُستخدم بانتشار.
struct WaslaPrimaryButton: View {
    let title: String
    var icon: String? = nil
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 38)
            .background(WaslaTheme.accent,
                        in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isDisabled ? 0.35 : 1)
        .disabled(isDisabled)
        .accessibilityLabel(title)
    }
}
