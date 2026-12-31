#if DEBUG
import Foundation
import SwiftData
import UIKit

/// بذرة اختبار واجهة فقط: تعمل حصرًا عند وسيط الإقلاع
/// ‎-wasla.seedDemo‎ (اختبارات UI والفحص البصري)، فتُنشئ جلسة
/// «اختبار-واجهة» بصور JPEG مولّدة عبر مسار الاستيراد الحقيقي
/// نفسه، حتى تُفحص المكتبة والمحرر والتصدير بصور فعلية لا شاشة
/// فارغة. في الاستخدام العادي لا تُستدعى ولا تظهر أي بيانات وهمية.
enum UITestSeed {
    static let sessionName = "اختبار-واجهة"

    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-wasla.seedDemo")
    }

    @MainActor
    static func seedIfRequested(modelContext: ModelContext,
                                sessions: [SessionRecord]) -> UUID? {
        guard isRequested else { return nil }
        if let existing = sessions.first(where: { $0.name == sessionName }) {
            if ProcessInfo.processInfo.arguments.contains("-wasla.resetChart"),
               UserDefaults.standard.string(forKey: "wasla.qaSeedID") == existing.id.uuidString,
               let rows = try? modelContext.fetch(FetchDescriptor<PhotoRecord>()),
               let data = try? JSONEncoder().encode(EditSettings()),
               let chart = rows.first(where: { $0.sessionID == existing.id && $0.fileName == "SEED0002.jpg" }),
               rows.filter({ $0.sessionID == existing.id }).count == 18,
               rows.filter({ $0.sessionID == existing.id }).allSatisfy({ $0.fileName.hasPrefix("SEED") }) {
                chart.editJSON = data
                try? modelContext.save()
            }
            return existing.id
        }
        let session = SessionRecord(name: sessionName)
        modelContext.insert(session)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WaslaSeed", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        var fingerprints: Set<String> = []
        let isos = [250, 800, 1600, 3200, 6400]
        for index in 0..<18 {
            guard let data = syntheticJPEG(index: index) else { continue }
            let url = directory.appendingPathComponent(
                String(format: "SEED%04d.jpg", index + 1))
            guard (try? data.write(to: url, options: [.atomic])) != nil
            else { continue }
            let outcome = SessionImporter.importOne(
                url: url, sessionID: session.id,
                existing: fingerprints, allowDuplicates: false)
            if case .imported(let file) = outcome {
                fingerprints.insert(file.fingerprint)
                let record = PhotoRecord(
                    id: file.id, sessionID: session.id,
                    fileName: file.fileName, format: file.format,
                    fileSize: file.fileSize,
                    iso: isos[index % isos.count],
                    importedAt: Date().addingTimeInterval(
                        Double(index) * 2),
                    fingerprint: file.fingerprint,
                    relativePath: file.relativePath,
                    previewWidth: file.previewWidth,
                    previewHeight: file.previewHeight,
                    hasPreview: file.hasPreview,
                    editJSON: (try? JSONEncoder().encode(
                        EditSettings())) ?? Data())
                record.captureDate = record.importedAt
                record.sourceRaw = "import"
                modelContext.insert(record)
            }
        }
        do {
            try modelContext.save()
            UserDefaults.standard.set(session.id.uuidString, forKey: "wasla.qaSeedID")
            return session.id
        } catch {
            DiagnosticLog.shared.logError(
                .session, source: "بذرة اختبار",
                message: "تعذّر حفظ جلسة اختبار الواجهة.", error: error)
            return nil
        }
    }

    /// صورة ملعب تجريدية مولّدة: عشب وخطوط وكرة، بألوان تتغير
    /// مع الفهرس حتى تتميز المصغرات في الشبكة واللقطات.
    private static func syntheticJPEG(index: Int) -> Data? {
        let size = CGSize(width: 900, height: 600)
        let renderer = UIGraphicsImageRenderer(size: size)
        let hue = CGFloat(index % 8) / 8
        let image = renderer.image { context in
            let cg = context.cgContext
            UIColor(hue: 0.33, saturation: 0.55,
                    brightness: 0.35 + hue * 0.25, alpha: 1).setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            if index == 1 {
                for y in 0..<32 {
                    for x in 0..<64 {
                        let hue = CGFloat(x % 16) / 16
                        let v = CGFloat((x * 11 + y * 17) % 31 + 1) / 32
                        UIColor(hue: hue, saturation: 0.68, brightness: v, alpha: 1).setFill()
                        cg.fill(CGRect(x: CGFloat(194 + x * 8), y: CGFloat(172 + y * 8), width: 8, height: 8))
                    }
                }
            }
            UIColor(white: 1, alpha: 0.85).setStroke()
            cg.setLineWidth(6)
            cg.strokeEllipse(in: CGRect(x: 330, y: 180,
                                        width: 240, height: 240))
            cg.stroke(CGRect(x: 45, y: 45, width: 810, height: 510))
            UIColor(hue: hue, saturation: 0.8,
                    brightness: 0.9, alpha: 1).setFill()
            let ballX = 110 + CGFloat((index * 97) % 680)
            cg.fillEllipse(in: CGRect(x: ballX, y: 390,
                                      width: 90, height: 90))
            cg.fill(CGRect(x: 390, y: 220, width: 55, height: 170))
        }
        return image.jpegData(compressionQuality: 0.9)
    }
}

#endif
