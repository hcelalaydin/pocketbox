import SwiftUI
import SwiftTerm
import UIKit

/// Hosts a session's long-lived TerminalView. SwiftUI may rebuild this
/// representable at any time; the terminal view itself is never recreated.
/// A UIView can only live in one place, so when another window (iPad) shows
/// the same tab, this one shows a placeholder until it is activated again.
struct TerminalHostView: UIViewRepresentable {
    let session: TerminalSession
    let model: AppModel
    var focus = true
    var reclaimToken = 0

    func makeUIView(context: Context) -> TerminalContainerView {
        TerminalContainerView()
    }

    func updateUIView(_ container: TerminalContainerView, context: Context) {
        container.backgroundColor = TerminalTheme.uiColor(model.appearance.theme.background)
        let view = session.terminalView
        let wantsKeyBar = !(model.hardwareKeyboardConnected && model.appearance.hideKeyBarWithKeyboard)
        let hasKeyBar = view.inputAccessoryView is KeyBarHostView
        if wantsKeyBar != hasKeyBar {
            view.inputAccessoryView = wantsKeyBar ? KeyBarHostView(session: session, model: model) : nil
            if view.isFirstResponder { view.reloadInputViews() }
        }
        container.show(view, focus: focus, reclaim: context.coordinator.lastToken != reclaimToken)
        context.coordinator.lastToken = reclaimToken
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var lastToken = 0
    }
}

final class TerminalContainerView: UIView {
    private weak var current: TerminalView?
    private let placeholder = UIButton(configuration: .gray())

    override init(frame: CGRect) {
        super.init(frame: frame)
        var configuration = UIButton.Configuration.gray()
        configuration.title = "Open in another window"
        configuration.subtitle = "Tap to show it here"
        configuration.image = UIImage(systemName: "macwindow.on.rectangle")
        configuration.imagePlacement = .top
        configuration.imagePadding = 8
        configuration.titleAlignment = .center
        placeholder.configuration = configuration
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        placeholder.isHidden = true
        placeholder.addAction(UIAction { [weak self] _ in
            guard let self, let view = self.current else { return }
            self.attach(view, focus: true)
        }, for: .primaryActionTriggered)
        addSubview(placeholder)
        NSLayoutConstraint.activate([
            placeholder.centerXAnchor.constraint(equalTo: centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ view: TerminalView, focus: Bool, reclaim: Bool) {
        if current === view && view.superview === self {
            if focus && !view.isFirstResponder && window?.isKeyWindow == true {
                DispatchQueue.main.async { _ = view.becomeFirstResponder() }
            }
            return
        }
        if current !== view || reclaim || view.superview == nil {
            attach(view, focus: focus)
        } else {
            placeholder.isHidden = false
        }
    }

    private func attach(_ view: TerminalView, focus: Bool) {
        if let current, current !== view, current.superview === self { current.removeFromSuperview() }
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        insertSubview(view, belowSubview: placeholder)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 4),
            view.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -4),
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
        ])
        current = view
        placeholder.isHidden = true
        if focus {
            DispatchQueue.main.async { _ = view.becomeFirstResponder() }
        }
    }

    /// Called when another window takes the terminal view away.
    override func willRemoveSubview(_ subview: UIView) {
        super.willRemoveSubview(subview)
        if subview === current { placeholder.isHidden = false }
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
