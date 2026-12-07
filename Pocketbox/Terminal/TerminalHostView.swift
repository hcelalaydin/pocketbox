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
        container.show(session.terminalView, focus: focus, reclaim: context.coordinator.lastToken != reclaimToken)
        context.coordinator.lastToken = reclaimToken
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var lastToken = 0
    }
}

final class TerminalContainerView: UIView {
    private weak var current: SessionTerminalView?
    private var wantsFocus = false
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
            self.wantsFocus = true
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

    func show(_ view: SessionTerminalView, focus: Bool, reclaim: Bool) {
        let requestFocus = focus && (!wantsFocus || reclaim)
        wantsFocus = focus
        if current === view && view.superview === self {
            if requestFocus { focusTerminal(view) }
            return
        }
        if current !== view || reclaim || view.superview == nil {
            attach(view, focus: focus)
        } else {
            placeholder.isHidden = false
        }
    }

    private func attach(_ view: SessionTerminalView, focus: Bool) {
        if let current, current !== view, current.superview === self { current.removeFromSuperview() }
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        insertSubview(view, belowSubview: placeholder)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 4),
            view.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -4),
            view.topAnchor.constraint(equalTo: topAnchor),
            // SwiftUI reserves space for the keyboard and the key bar before sizing this view.
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        current = view
        placeholder.isHidden = true
        if focus { focusTerminal(view) }
    }

    private func focusTerminal(_ view: SessionTerminalView) {
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view, self.wantsFocus, view.superview === self,
                  self.window?.isKeyWindow == true, !view.isFirstResponder,
                  !view.keyboardWasDismissed else { return }
            _ = view.becomeFirstResponder()
        }
    }

    /// Called when another window takes the terminal view away.
    override func willRemoveSubview(_ subview: UIView) {
        super.willRemoveSubview(subview)
        if subview === current { placeholder.isHidden = false }
    }
}

/// Publishes UIKit keyboard focus so SwiftUI can lay out the terminal key bar.
final class SessionTerminalView: TerminalView {
    var keyboardFocusChanged: ((Bool) -> Void)?
    private(set) var keyboardWasDismissed = false

    func dismissKeyboard() {
        if resignFirstResponder() { keyboardWasDismissed = true }
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        keyboardWasDismissed = false
        keyboardFocusChanged?(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        keyboardFocusChanged?(false)
        return true
    }
}
