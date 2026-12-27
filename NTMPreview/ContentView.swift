import SwiftUI
import WebKit
import UIKit
import UniformTypeIdentifiers

struct ContentView: View {
    var body: some View {
        WebViewContainer()
            .ignoresSafeArea()
            .background(Color.black)
    }
}

struct WebViewContainer: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let ucc = WKUserContentController()
        ucc.add(context.coordinator, name: "bridge")
        // JS适配层：把安卓桥 AndroidBridge 映射到 iOS
        let adapter = """
        window.AndroidBridge = {
          setLandscape: function(on){ window.webkit.messageHandlers.bridge.postMessage({fn:'setLandscape', on:on}); },
          fetchUrl: function(url, cbId){ window.webkit.messageHandlers.bridge.postMessage({fn:'fetchUrl', url:url, cbId:cbId}); },
          saveFile: function(name, b64){ window.webkit.messageHandlers.bridge.postMessage({fn:'saveThemeAs', name:name, b64:b64}); return ''; },
          saveThemeAs: function(name, b64){ window.webkit.messageHandlers.bridge.postMessage({fn:'saveThemeAs', name:name, b64:b64}); },
          updateApk: function(url){ window.webkit.messageHandlers.bridge.postMessage({fn:'update', url:url}); }
        };
        """
        ucc.addUserScript(WKUserScript(source: adapter, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController = ucc

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        context.coordinator.webView = webView

        if let url = Bundle.main.url(forResource: "tool", withExtension: "html") {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate, UIDocumentPickerDelegate {
        weak var webView: WKWebView?
        private var pendingExportURL: URL?

        func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let fn = body["fn"] as? String else { return }
            switch fn {
            case "setLandscape":
                let on = body["on"] as? Bool ?? false
                DispatchQueue.main.async {
                    if on {
                        UIDevice.current.setValue(UIInterfaceOrientation.landscapeRight.rawValue, forKey: "orientation")
                    } else {
                        UIDevice.current.setValue(UIInterfaceOrientation.portrait.rawValue, forKey: "orientation")
                    }
                    UIViewController.attemptRotationToDeviceOrientation()
                }
            case "fetchUrl":
                // 校验状态码+超时+错误回传：以前403/404错误页也当成功吞掉，商城只报加载失败无从定位
                guard let urlStr = body["url"] as? String,
                      let cbId = body["cbId"] as? String else { return }
                let reply: (String, String) -> Void = { [weak self] b64, err in
                    DispatchQueue.main.async {
                        self?.webView?.callAsyncJavaScript(
                            "window.__fetchCb&&window.__fetchCb(cbId,b64,err)",
                            arguments: ["cbId": cbId, "b64": b64, "err": err],
                            in: nil, in: .page, completionHandler: nil)
                    }
                }
                guard let url = URL(string: urlStr) else { reply("", "bad-url"); return }
                var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
                req.setValue("NTMPreview/1.0.0", forHTTPHeaderField: "User-Agent")
                req.setValue("https://ntm-zhichi-plaza.app/", forHTTPHeaderField: "Referer")
                URLSession.shared.dataTask(with: req) { data, resp, error in
                    if let error = error { reply("", "net \((error as NSError).code)"); return }
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    guard code == 200, let data = data, !data.isEmpty else { reply("", "http \(code)"); return }
                    reply(data.base64EncodedString(), "")
                }.resume()
            case "saveThemeAs":
                guard let name = body["name"] as? String,
                      let b64 = body["b64"] as? String,
                      let data = Data(base64Encoded: b64) else { return }
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                do {
                    try data.write(to: tmp)
                    pendingExportURL = tmp
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self else { return }
                        let picker = UIDocumentPickerViewController(forExporting: [tmp], asCopy: true)
                        picker.delegate = self
                        self.topVC()?.present(picker, animated: true)
                    }
                } catch {}
            case "update":
                DispatchQueue.main.async { [weak self] in
                    let alert = UIAlertController(
                        title: "有新版",
                        message: "苹果版不能自动更新，请下载新版 ipa 后重新签名安装。",
                        preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: "知道了", style: .default))
                    self?.topVC()?.present(alert, animated: true)
                }
            default:
                break
            }
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {}
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {}

        // 外部链接（抖音反馈等）用系统打开
        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = navigationAction.request.url,
               let scheme = url.scheme,
               scheme == "http" || scheme == "https" {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        // JS alert
        func webView(_ webView: WKWebView,
                     runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping () -> Void) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
            topVC()?.present(alert, animated: true)
        }

        // JS prompt（上传主题填名称/作者）
        func webView(_ webView: WKWebView,
                     runJavaScriptTextInputPanelWithPrompt prompt: String,
                     defaultText: String?,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (String?) -> Void) {
            let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
            alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in
                completionHandler(alert.textFields?.first?.text)
            })
            topVC()?.present(alert, animated: true)
        }

        // JS confirm
        func webView(_ webView: WKWebView,
                     runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (Bool) -> Void) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
            alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
            topVC()?.present(alert, animated: true)
        }

        private func topVC() -> UIViewController? {
            let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
            var vc = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
            while let presented = vc?.presentedViewController { vc = presented }
            return vc
        }
    }
}
