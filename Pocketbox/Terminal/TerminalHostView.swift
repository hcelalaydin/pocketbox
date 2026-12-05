import SwiftUI
import SwiftTerm
import UIKit

/// Hosts a session's long-lived TerminalView. SwiftUI may rebuild this
/// representable at any time; the terminal view itself is never recreated.
struct TerminalHostView: UIViewRepresentable {
    let session: TerminalSession
    let model: AppModel
    var focusOnAppear = true

    func makeUIView(context: Context) -> TerminalContainerView {
        let container = TerminalContainerView()
        container.backgroundColor = TerminalTheme.uiColor(model.appearance.theme.background)
        return container
    }

    func updateUIView(_ container: TerminalContainerView, context: Context) {
        container.backgroundColor = TerminalTheme.uiColor(model.appearance.theme.background)
        let view = session.terminalView
        if view.inputAccessoryView as? KeyBarHostView == nil {
            view.inputAccessoryView = KeyBarHostView(session: session, model: model)
        }
        container.show(view, focus: focusOnAppear)
    }
}

final class TerminalContainerView: UIView {
    private weak var current: TerminalView?

    func show(_ view: TerminalView, focus: Bool) {
        guard current !== view else { return }
        let wasFirstResponder = current?.isFirstResponder ?? false
        current?.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 4),
            view.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -4),
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
        ])
        current = view
        if focus || wasFirstResponder {
            DispatchQueue.main.async { _ = view.becomeFirstResponder() }
        }
    }
}

/// Wraps the SwiftUI key bar so it can be a terminal's inputAccessoryView.
final class KeyBarHostView: UIInputView {
    private let host: UIHostingController<KeyBar>

    init(session: TerminalSession, model: AppModel) {
        host = UIHostingController(rootView: KeyBar(session: session, model: model))
        super.init(frame: CGRect(x: 0, y: 0, width: 400, height: 48), inputViewStyle: .keyboard)
        allowsSelfSizing = true
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.view.topAnchor.constraint(equalTo: topAnchor),
            host.view.bottomAnchor.constraint(equalTo: bottomAnchor),
            host.view.heightAnchor.constraint(equalToConstant: 48),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
