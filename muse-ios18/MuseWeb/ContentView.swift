import SwiftUI
import WebKit

struct ContentView: View {
    @StateObject private var model = WebViewModel()
    var body: some View {
        VStack(spacing: 0) {
            WebView(model: model)
                .ignoresSafeArea(.container, edges: .bottom)
            HStack(spacing: 28) {
                Button { model.webView.goBack() } label: { Image(systemName: "chevron.left") }
                    .disabled(!model.canGoBack)
                Button { model.webView.goForward() } label: { Image(systemName: "chevron.right") }
                    .disabled(!model.canGoForward)
                Button { model.webView.reload() } label: { Image(systemName: "arrow.clockwise") }
                Spacer()
                Button { model.loadHome() } label: { Image(systemName: "house") }
            }
            .font(.title3)
            .padding(.horizontal, 20).padding(.vertical, 10)
            .background(.bar)
        }
        .onAppear { model.loadHome() }
    }
}

final class WebViewModel: NSObject, ObservableObject {
    @Published var canGoBack = false
    @Published var canGoForward = false
    let webView: WKWebView
    override init() {
        let config = WKWebViewConfiguration()
        // 登录 Cookie 持久化：用默认数据存储，杀 App 后登录态保留
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true   // 边缘滑动返回
        webView.scrollView.alwaysBounceVertical = true
        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(pullRefresh(_:)), for: .valueChanged)
        webView.scrollView.refreshControl = refresh
        // 伪装成 Safari，避免网页端把 WKWebView 当未知浏览器拦截（不绕过官方 App 的系统版本拦截）
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    }
    func loadHome() {
        if webView.url == nil {
            webView.load(URLRequest(url: URL(string: "https://muse.ai")!))
        }
    }
    @objc private func pullRefresh(_ sender: UIRefreshControl) {
        webView.reload(); sender.endRefreshing()
    }
    private func syncNav() { canGoBack = webView.canGoBack; canGoForward = webView.canGoForward }
}

extension WebViewModel: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { syncNav() }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { syncNav() }
    // 外链（非 muse.ai / 登录域名）交给系统浏览器，避免套壳里跳不出去
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url,
           navigationAction.navigationType == .linkActivated,
           let host = url.host,
           !host.hasSuffix("muse.ai"), !host.hasSuffix("meta.ai"),
           !host.hasSuffix("facebook.com"), !host.hasSuffix("instagram.com") {
            UIApplication.shared.open(url); decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }
    // 下载（iOS 15+）：转系统处理
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction,
                 didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse,
                 didBecome download: WKDownload) { download.delegate = self }
}

extension WebViewModel: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        completionHandler(dir.appendingPathComponent(suggestedFilename))
    }
}

extension WebViewModel: WKUIDelegate {
    // 文件上传 <input type=file>：WKWebView 系统自带选择器，此处只需处理弹窗与新窗口
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        presentAlert(message); completionHandler()
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        presentAlert(message); completionHandler(true)
    }
    private func presentAlert(_ message: String) {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let root = scene.windows.first?.rootViewController else { return }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        root.present(alert, animated: true)
    }
}

struct WebView: UIViewRepresentable {
    let model: WebViewModel
    func makeUIView(context: Context) -> WKWebView { model.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
