import SwiftUI
import SafariServices
import WebKit

/// Full browser sheet. Safari's engine and UI, so sign-in pages (Claude,
/// Google, GitHub) work, and redirects to localhost reach Linux directly.
struct SafariSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let configuration = SFSafariViewController.Configuration()
        configuration.entersReaderIfAvailable = false
        configuration.barCollapsingEnabled = true
        let controller = SFSafariViewController(url: url, configuration: configuration)
        controller.dismissButtonStyle = .done
        controller.preferredControlTintColor = UIColor(named: "AccentColor")
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

/// Live preview of a dev server next to the terminal (iPad). Reload with one
/// tap after the AI edits a file; pop out to Safari any time.
struct PreviewPane: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene
    let url: URL
    @State private var page = PreviewPage()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button { page.webView.goBack() } label: { Image(systemName: "chevron.left") }
                    .disabled(!page.canGoBack)
                    .accessibilityLabel("Back")
                Button { page.webView.goForward() } label: { Image(systemName: "chevron.right") }
                    .disabled(!page.canGoForward)
                    .accessibilityLabel("Forward")
                Button { page.reload() } label: { Image(systemName: "arrow.clockwise") }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .accessibilityLabel("Reload")
                Text(page.currentURL?.absoluteString ?? url.absoluteString)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .tertiarySystemFill), in: .capsule)
                    .textSelection(.enabled)
                if page.autoReload {
                    Text("2s")
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color(uiColor: .secondarySystemFill), in: .capsule)
                        .fixedSize()
                        .accessibilityLabel("Auto-reload every 2 seconds")
                }
                if page.isLoading { ProgressView().controlSize(.small) }
                Menu {
                    Button { model.open(page.currentURL ?? url, in: scene, forceSafari: true) } label: {
                        Label("Open in Safari", systemImage: "safari")
                    }
                    Button { UIPasteboard.general.url = page.currentURL ?? url } label: { Label("Copy URL", systemImage: "doc.on.doc") }
                    Toggle(isOn: $page.autoReload) { Label("Reload Every 2 Seconds", systemImage: "timer") }
                } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("More")
                Button { scene.previewURL = nil } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Close preview")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.bar)
            Divider()
            if let error = page.error {
                ContentUnavailableView {
                    Label("Can't reach \(url.host() ?? "the server")", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Retry") { page.reload() }.buttonStyle(.borderedProminent)
                }
            } else {
                WebViewHost(webView: page.webView)
            }
        }
        .onAppear { page.load(url) }
        .onChange(of: url) { _, new in page.load(new) }
        .task(id: page.autoReload) {
            while page.autoReload, !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard page.autoReload, !Task.isCancelled else { return }
                if !page.webView.isLoading { page.reload() }
            }
        }
    }
}

@Observable
final class PreviewPage: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    var isLoading = false
    var canGoBack = false
    var canGoForward = false
    var currentURL: URL?
    var error: String?
    var autoReload = false
    @ObservationIgnored private var retryURL: URL?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isInspectable = true
        webView.allowsBackForwardNavigationGestures = true
        super.init()
        webView.navigationDelegate = self
    }

    func load(_ url: URL) {
        retryURL = url
        error = nil
        webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
    }

    func reload() {
        if error == nil, webView.url != nil {
            webView.reload()
        } else if let retryURL {
            load(retryURL)
        }
    }

    nonisolated static func retryTarget(for failure: NSError, currentURL: URL?, requestedURL: URL?) -> URL? {
        (failure.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? currentURL ?? requestedURL
    }

    private func sync() {
        isLoading = webView.isLoading
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        currentURL = webView.url ?? currentURL
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { sync() }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { error = nil; sync() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { sync() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        defer { sync() }
        let failure = error as NSError
        guard failure.domain != NSURLErrorDomain || failure.code != NSURLErrorCancelled else { return }
        retryURL = Self.retryTarget(for: failure, currentURL: webView.url, requestedURL: retryURL)
        self.error = "\(error.localizedDescription)\nIs the server still running in a terminal tab?"
    }
}

struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

/// Lets a URL drive `.sheet(item:)`.
struct IdentifiedURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}
