import SwiftUI
import WebKit

/// A web page at one width.
@MainActor
@Observable
final class Page: NSObject, Identifiable, WKNavigationDelegate, WKUIDelegate {
    /// Nominal width. On the iPhone the page is as wide as the screen.
    let width: CGFloat
    private(set) var canGoBack = false
    private(set) var url: URL?
    fileprivate var onMove: ((URL) -> Void)?
    /// A page loaded, and it wasn't an error.
    fileprivate var onLoad: (() -> Void)?
    @ObservationIgnored private var isError = false

    @ObservationIgnored let web: WKWebView
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []

    init(width: CGFloat) {
        self.width = width
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(Self.hideAstroToolbar)
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: 874), configuration: configuration)
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.isInspectable = true
        observers = [
            web.observe(\.canGoBack) { [weak self] web, _ in
                MainActor.assumeIsolated { self?.canGoBack = web.canGoBack }
            },
            // Also covers sites that change address without loading a page.
            web.observe(\.url) { [weak self] web, _ in
                MainActor.assumeIsolated {
                    guard let self, let url = web.url, url != self.url else { return }
                    self.url = url
                    self.onMove?(url)
                }
            },
        ]
    }

    /// Astro's dev toolbar covers the bottom of the page and gets into the
    /// screenshots. Its error messages are separate and still show.
    private static let hideAstroToolbar = WKUserScript(
        source: """
        const style = document.createElement("style");
        style.textContent = "astro-dev-toolbar { display: none !important; }";
        document.documentElement.append(style);
        """,
        injectionTime: .atDocumentStart, forMainFrameOnly: true)

    func snapshot() async -> UIImage? { try? await web.takeSnapshot(configuration: nil) }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if response.isForMainFrame { isError = ((response.response as? HTTPURLResponse)?.statusCode ?? 200) >= 400 }
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if !isError { onLoad?() }
    }

    /// Links that ask for a new tab open here: there are no tabs.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        webView.load(action.request)
        return nil
    }

    /// Mail, phone and app links go to the system.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
        if ["http", "https", "about", "blob", "data"].contains(scheme) { return .allow }
        await UIApplication.shared.open(url)
        return .cancel
    }
}

/// The site's pages, kept on the same address.
@MainActor
@Observable
final class Browser {
    let phone = Page(width: 402)
    let tablet = Page(width: 834)

    /// The page that moved last, so Back undoes the last move.
    private var lead: Page
    private var home: URL?

    init() {
        lead = phone
        phone.onMove = { [unowned self] url in follow(url, from: phone, to: tablet) }
        tablet.onMove = { [unowned self] url in follow(url, from: tablet, to: phone) }
    }

    var canGoBack: Bool { lead.canGoBack }

    func onLoad(_ action: @escaping () -> Void) {
        phone.onLoad = action
        tablet.onLoad = action
    }

    func pages(for widths: Widths) -> [Page] {
        switch widths {
        case .phone: return [phone]
        case .tablet: return [tablet]
        case .both: return [phone, tablet]
        }
    }

    func load(_ url: URL) {
        home = url
        phone.web.load(URLRequest(url: url))
        // An iPhone never shows the tablet page, so don't load it there.
        if UIDevice.current.userInterfaceIdiom == .pad { tablet.web.load(URLRequest(url: url)) }
    }

    func goBack() { lead.web.goBack() }

    func reload() {
        for page in [phone, tablet] where page.url != nil { page.web.reload() }
    }

    private func follow(_ url: URL, from page: Page, to other: Page) {
        guard UIDevice.current.userInterfaceIdiom == .pad, other.url != nil, other.url != url,
              other.web.url != url, url.host() == home?.host()
        else { return }
        lead = page
        other.web.load(URLRequest(url: url))
    }
}

struct PageView: UIViewRepresentable {
    let page: Page

    func makeUIView(context: Context) -> WKWebView { page.web }
    func updateUIView(_ web: WKWebView, context: Context) {}
}
