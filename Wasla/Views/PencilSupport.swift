import SwiftUI
import UIKit

/// قلم آيباد (المرحلة 10): نقر مزدوج على القلم يبدّل قبل/بعد
/// في المحرر، وعصر القلم (Pencil Pro) يبدّل إخفاء اللوحات.
/// على أجهزة بلا قلم لا يفعل شيئًا ولا يحجب اللمس.
struct PencilInteractionView: UIViewRepresentable {
    var onDoubleTap: () -> Void
    var onSqueeze: () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        let interaction = UIPencilInteraction()
        interaction.delegate = context.coordinator
        view.addInteraction(interaction)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onDoubleTap = onDoubleTap
        context.coordinator.onSqueeze = onSqueeze
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onDoubleTap: onDoubleTap, onSqueeze: onSqueeze)
    }

    final class Coordinator: NSObject, UIPencilInteractionDelegate {
        var onDoubleTap: () -> Void
        var onSqueeze: () -> Void
        init(onDoubleTap: @escaping () -> Void,
             onSqueeze: @escaping () -> Void) {
            self.onDoubleTap = onDoubleTap
            self.onSqueeze = onSqueeze
        }
        func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
            onDoubleTap()
        }
        @available(iOS 17.5, *)
        func pencilInteraction(_ interaction: UIPencilInteraction,
                               didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
            if squeeze.phase == .ended { onSqueeze() }
        }
    }
}
