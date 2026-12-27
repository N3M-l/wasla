import SwiftUI
import UIKit

/// شاشة تشخيص: سجل أخطاء وأحداث الاتصال والنقل والاستقبال
/// والتصدير والجلسات، مع تصفية وبحث ومسح بتأكيد وتصدير
/// تقرير كامل بمشاركة iOS الأصلية أو النسخ. لا أسرار هنا —
/// محجوبة قبل الحفظ في DiagnosticLog.
struct DiagnosticsView: View {
    @ObservedObject private var log = DiagnosticLog.shared
    @Environment(\.dismiss) private var dismiss

    @State private var category: DiagnosticCategory?
    @State private var level: DiagnosticLevel?
    @State private var query = ""
    @State private var confirmClear = false
    @State private var shareFile: ShareFile?
    @State private var copied = false
    @State private var exportError: String?

    private var visible: [DiagnosticEntry] {
        DiagnosticLog.filtered(
            Array(log.entries.reversed()),
            category: category, level: level, query: query)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            filters
            WaslaHairline()
            if visible.isEmpty {
                emptyState
            } else {
                List(visible) { entry in
                    row(entry)
                        .listRowBackground(WaslaTheme.panel)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .accessibilityIdentifier("diagnostics-list")
            }
            WaslaHairline()
            actions
        }
        .waslaScreen()
        .confirmationDialog(
            "مسح سجل التشخيص كاملًا؟ لا يمكن التراجع.",
            isPresented: $confirmClear, titleVisibility: .visible) {
            Button("مسح السجل", role: .destructive) { log.clear() }
                .accessibilityIdentifier("diagnostics-clear-confirm")
            Button("إلغاء", role: .cancel) {}
        }
        .sheet(item: $shareFile) { file in
            ShareSheet(items: [file.url])
        }
        .alert("تعذّر تصدير التقرير",
               isPresented: Binding(
                get: { exportError != nil },
                set: { if !$0 { exportError = nil } })) {
            Button("حسنًا", role: .cancel) { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("التشخيص")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("أخطاء وأحداث الاتصال والنقل — \(log.entries.count) سجل")
                    .font(.caption2)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            WaslaIconButton(icon: "xmark", label: "إغلاق") { dismiss() }
                .accessibilityIdentifier("diagnostics-close")
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
    }

    private var filters: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Picker("النوع", selection: $category) {
                    Text("كل الأنواع").tag(DiagnosticCategory?.none)
                    ForEach(DiagnosticCategory.allCases) { item in
                        Text(item.arabicName).tag(Optional(item))
                    }
                }
                .pickerStyle(.menu)
                .frame(minHeight: 44)
                .accessibilityIdentifier("diagnostics-filter-category")
                Picker("المستوى", selection: $level) {
                    Text("كل المستويات").tag(DiagnosticLevel?.none)
                    ForEach(DiagnosticLevel.allCases) { item in
                        Text(item.arabicName).tag(Optional(item))
                    }
                }
                .pickerStyle(.menu)
                .frame(minHeight: 44)
                .accessibilityIdentifier("diagnostics-filter-level")
                Spacer(minLength: 0)
            }
            TextField("بحث في الرسائل والمصدر", text: $query)
                .textFieldStyle(.roundedBorder)
                .frame(minHeight: 44)
                .accessibilityIdentifier("diagnostics-search")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 30))
                .foregroundStyle(WaslaTheme.textSecondary)
            Text(log.entries.isEmpty
                 ? "لا أخطاء مسجلة. أي خطأ اتصال أو نقل أو تصدير سيظهر هنا تلقائيًا."
                 : "لا نتائج مطابقة للتصفية الحالية.")
                .font(.subheadline)
                .foregroundStyle(WaslaTheme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .accessibilityIdentifier("diagnostics-empty")
    }

    private func row(_ entry: DiagnosticEntry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(entry.level.arabicName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(color(for: entry.level))
                    .lineLimit(1)
                Text(entry.category.arabicName)
                    .font(.caption2)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(1)
                Text(entry.source)
                    .font(.caption2)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(entry.date.formatted(
                    date: .abbreviated, time: .standard))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .lineLimit(1)
            }
            Text(entry.message)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            if !entry.detail.isEmpty {
                Text(entry.detail)
                    .font(.caption)
                    .foregroundStyle(WaslaTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .frame(minHeight: 44, alignment: .leading)
    }

    private func color(for level: DiagnosticLevel) -> Color {
        switch level {
        case .error: return WaslaTheme.danger
        case .warning: return WaslaTheme.warning
        case .info: return WaslaTheme.textSecondary
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            WaslaPrimaryButton(title: "تصدير تقرير الأخطاء",
                               icon: "square.and.arrow.up") {
                do {
                    shareFile = ShareFile(url: try log.writeReportFile())
                } catch {
                    exportError = error.localizedDescription
                }
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("diagnostics-export")

            Button {
                UIPasteboard.general.string = log.reportText()
                copied = true
            } label: {
                Text(copied ? "نُسخ" : "نسخ التقرير")
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("diagnostics-copy")

            Spacer(minLength: 0)

            Button(role: .destructive) {
                confirmClear = true
            } label: {
                Text("مسح")
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(WaslaTheme.danger)
            .disabled(log.entries.isEmpty)
            .opacity(log.entries.isEmpty ? 0.35 : 1)
            .accessibilityIdentifier("diagnostics-clear")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(WaslaTheme.panel)
    }
}

private struct ShareFile: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}
