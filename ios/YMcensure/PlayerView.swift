import SwiftUI
import WebKit

/// Веб-версия Яндекс Музыки с вшитым скриптом подмены.
struct PlayerView: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = true
        config.defaultWebpagePreferences.preferredContentMode = .desktop

        if let url = Bundle.main.url(forResource: "inject-ios", withExtension: "js"),
           let source = try? String(contentsOf: url, encoding: .utf8) {
            let script = WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
            config.userContentController.addUserScript(script)
        }

        let web = WKWebView(frame: .zero, configuration: config)
        web.allowsBackForwardNavigationGestures = true
        // версия сайта для компьютера: мобильная предлагает поставить приложение вместо плеера
        web.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        context.coordinator.web = web
        context.coordinator.start()
        web.load(URLRequest(url: URL(string: "https://music.yandex.ru/")!))
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        weak var web: WKWebView?
        private let list = CensorList()
        private var timer: Timer?

        func start() {
            list.refresh { [weak self] _ in self?.push() }
            timer = Timer.scheduledTimer(withTimeInterval: 10 * 60, repeats: true) { [weak self] _ in
                self?.list.refresh { _ in self?.push() }
            }
        }

        /// Отдаёт странице текст списка замен
        private func push() {
            guard let web = web, let text = list.text else { return }
            web.callAsyncJavaScript("return window.__ymcLoad ? window.__ymcLoad(text) : null",
                                    arguments: ["text": text], in: nil, in: .page) { _ in }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            push()
        }

        // окна, которые сайт открывает отдельно (вход, оплата), открываем в том же окне
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
            return nil
        }
    }
}
