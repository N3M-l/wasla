import SwiftUI

/// الكاميرا: كاميرات المستخدم أولًا، ثم الماركات المفتوحة وطرق ربطها
/// وحالة كل ماركة بصدق، والحقوق.
///
/// لا ماركة هنا «مدعومة» بعد: الربط الفعلي غير منفذ، والحالة المعروضة
/// هي «مخطط — يحتاج محرك ربط واختبار جهاز» حتى يثبت العكس باختبار فعلي.
struct CameraView: View {
    var body: some View {
        List {
            Section("كاميراتك — أولوية الاختبار الأولى") {
                ForEach(PriorityCameras.usersBodies) { camera in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(camera.name).font(.title3)
                        Text(camera.status.rawValue).foregroundStyle(.secondary)
                        Text(camera.note).font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
            }

            Section("الماركات المفتوحة") {
                ForEach(CameraBrandCatalog.all) { brand in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(brand.displayName).font(.title3)
                        Text(brand.status.rawValue).foregroundStyle(.secondary)
                        Text("طرق الربط المحتملة: " + brand.connectionMethods.map(\.rawValue).joined(separator: "، "))
                            .font(.callout)
                        Text(brand.vendorInterfaceNote)
                            .font(.callout).foregroundStyle(.secondary)
                        Text("صيغ RAW: " + brand.rawExtensions.joined(separator: "، "))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
            }

            Section("الربط") {
                Text("فعّل الواي فاي في الكاميرا أو وصّلها بـ USB، ثم اخترها من قائمة الاتصال في شاشة التصوير — أيًا كانت ماركتها.")
                Text("الربط الفعلي غير منفذ بعد. يحتاج محرك ربط: محركًا موحدًا متعدد الماركات بترخيصه التجاري لأوسع تغطية، أو واجهة الشركة الرسمية حيث توجد باعتمادها، ثم اختبارًا على كل كاميرا قبل وعد الدعم.")
                    .foregroundStyle(.secondary)
                Text("«أغلب الكاميرات» هدف يُثبت ماركة ماركة وموديلًا موديلًا باختبار جهاز حقيقي، لا وعد جاهز.")
                    .foregroundStyle(.secondary)
            }

            Section("الحقوق والتراخيص") {
                Text("كل مكتبة خارجية تُستخدم وفق رخصتها وتُذكر هنا باسمها ومصدرها. أسماء الماركات والموديلات علامات لأصحابها، واستخدامها هنا للتوافق فقط.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("الكاميرا")
    }
}
