import SwiftUI
import WebKit

struct ContentView: View {
    @StateObject private var model = WebViewModel()
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                WebView(model: model)
                if let message = model.loadError {
                    VStack(spacing: 16) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.largeTitle)
                            .foregroundColor(.orange)
                        Text("页面加载失败")
                            .font(.headline)
                            .foregroundColor(.black)
                        Text(message)
                            .font(.footnote)
                            .foregroundColor(.gray)
                            .multilineTextAlignment(.center)
                        Button("重新加载") { model.retry() }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.white)
                } else if model.isLoading {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在加载…")
                            .font(.footnote)
                            .foregroundColor(.gray)
                    }
                }
            }
            .ignoresSafeArea(.container, edges: .bottom)
            HStack(spacing: 28) {
                Button { model.webView.goBack() } label: { Image(systemName: "chevron.left") }
                    .disabled(!model.canGoBack)
                Button { model.webView.goForward() } label: { Image(systemName: "chevron.right") }
                    .disabled(!model.canGoForward)
                Button { model.retry() } label: { Image(systemName: "arrow.clockwise") }
                Spacer()
                Button { model.loadHome(force: true) } label: { Image(systemName: "house") }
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
    @Published var isLoading = false
    @Published var loadError: String?
    let webView: WKWebView
    private var lastFailedURL: URL?
    private static let homeURL = URL(string: "https://muse.ai")!
    // 登录跳转域名：这些域名的所有导航（含重定向、表单提交、弹窗）都留在 App 内放行
    private static let allowedDomains = [
        "muse.ai", "meta.ai", "meta.com", "facebook.com",
        "instagram.com", "threads.net", "whatsapp.com"
    ]

    override init() {
        let config = WKWebViewConfiguration()
        // DOM 存储 / Cookie / localStorage 持久化：默认数据存储，杀 App 后登录态保留
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        // 开启 JavaScript（含页面脚本与自动开窗，如登录弹窗）
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.preferences.javaScriptEnabled = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.alwaysBounceVertical = true
        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(pullRefresh(_:)), for: .valueChanged)
        webView.scrollView.refreshControl = refresh
        // 设置 Safari UA，避免网页端把 WKWebView 当未知浏览器拦截导致白屏
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    }

    func loadHome(force: Bool = false) {
        if force || webView.url == nil {
            loadError = nil
            isLoading = true
            webView.load(URLRequest(url: Self.homeURL))
        }
    }

    func retry() {
        loadError = nil
        isLoading = true
        if let url = lastFailedURL {
            webView.load(URLRequest(url: url))
        } else if webView.url != nil {
            webView.reload()
        } else {
            webView.load(URLRequest(url: Self.homeURL))
        }
    }

    @objc private func pullRefresh(_ sender: UIRefreshControl) {
        retry()
        sender.endRefreshing()
    }

    private func syncNav() { canGoBack = webView.canGoBack; canGoForward = webView.canGoForward }

    private func handleFailure(_ error: Error) {
        let nsError = error as NSError
        // -999 是导航被新请求取消（如重定向），不是真失败，不报错
        if nsError.code == NSURLErrorCancelled { return }
        isLoading = false
        if let failing = nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL {
            lastFailedURL = failing
        }
        let urlText = lastFailedURL?.absoluteString ?? webView.url?.absoluteString ?? Self.homeURL.absoluteString
        loadError = "\(nsError.localizedDescription)\n\(urlText)\n(\(nsError.domain) \(nsError.code))\n请检查网络后点重新加载。"
        syncNav()
    }
}

extension WebViewModel: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        loadError = nil
        lastFailedURL = nil
        syncNav()
    }

    // 加载失败时显示错误文字（ContentView 覆盖层），不再白屏
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleFailure(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleFailure(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isLoading = false
        lastFailedURL = webView.url
        loadError = "网页进程已终止，请点重新加载。"
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.allow); return }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "about" || scheme == "data" || scheme == "blob" {
            decisionHandler(.allow); return
        }
        if scheme != "http" && scheme != "https" {
            if UIApplication.shared.canOpenURL(url) { UIApplication.shared.open(url) }
            decisionHandler(.cancel); return
        }
        let host = (url.host ?? "").lowercased()
        let isAllowedDomain = Self.allowedDomains.contains { host == $0 || host.hasSuffix("." + $0) }
        if isAllowedDomain {
            // 登录域名跳转/重定向/表单提交一律放行并留在 App 内
            decisionHandler(.allow); return
        }
        if navigationAction.navigationType == .linkActivated {
            // 站外链接交给系统浏览器，避免套壳里迷路
            UIApplication.shared.open(url)
            decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }
}

extension WebViewModel: WKUIDelegate {
    // 登录弹窗（window.open / target=_blank）在当前 WebView 打开，避免无响应白屏
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }
}

struct WebView: UIViewRepresentable {
    let model: WebViewModel
    func makeUIView(context: Context) -> WKWebView { model.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
