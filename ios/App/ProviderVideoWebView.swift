import BorcuhaCore
import SwiftUI
import WebKit

enum ProviderVideoFailure: Equatable {
    case embeddingDisabled, unavailable, identity, network, playback
}

enum ProviderVideoState: Equatable {
    case loading, ready, failed(ProviderVideoFailure)
}

struct ProviderVideoWebView: View {
    let link: MaterialVideoLink
    let onStateChange: (ProviderVideoState) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = true

    var body: some View {
        Group {
            if visible {
                Surface(link: link, active: scenePhase == .active, onStateChange: onStateChange)
                    .id(link)
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }
}

private extension ProviderVideoWebView {
    struct Surface: UIViewRepresentable {
        let link: MaterialVideoLink
        let active: Bool
        let onStateChange: (ProviderVideoState) -> Void

        func makeCoordinator() -> Player { Player(link: link, onStateChange: onStateChange) }

        func makeUIView(context: Context) -> WKWebView {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.allowsInlineMediaPlayback = true
            configuration.allowsPictureInPictureMediaPlayback = false
            configuration.mediaTypesRequiringUserActionForPlayback = .all
            if link.provider == .youtube {
                configuration.userContentController.add(context.coordinator, name: Player.messageName)
            }

            let webView = WKWebView(frame: .zero, configuration: configuration)
            webView.backgroundColor = .black
            webView.underPageBackgroundColor = .black
            webView.scrollView.isScrollEnabled = false
            webView.scrollView.contentInsetAdjustmentBehavior = .never
            webView.navigationDelegate = context.coordinator
            context.coordinator.update(webView, active: active)
            return webView
        }

        func updateUIView(_ webView: WKWebView, context: Context) {
            context.coordinator.onStateChange = onStateChange
            context.coordinator.update(webView, active: active)
        }

        static func dismantleUIView(_ webView: WKWebView, coordinator: Player) {
            coordinator.dismantle(webView)
        }
    }

    @MainActor
    final class Player: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        static let messageName = "materialVideoState"

        let link: MaterialVideoLink
        var onStateChange: (ProviderVideoState) -> Void

        private var state = ProviderVideoState.loading
        private var started = false
        private var active: Bool?
        private var appOrigin: URL?
        private var wrapperNavigationPending = false
        private var disposed = false
        private var timeout: Task<Void, Never>?

        init(link: MaterialVideoLink, onStateChange: @escaping (ProviderVideoState) -> Void) {
            self.link = link
            self.onStateChange = onStateChange
        }

        func update(_ webView: WKWebView, active: Bool) {
            guard active != self.active else { return }
            self.active = active
            webView.isHidden = !active
            if active {
                webView.setAllMediaPlaybackSuspended(false, completionHandler: nil)
                if !started { load(webView) }
                if state == .loading { startTimeout() }
            } else {
                timeout?.cancel()
                webView.pauseAllMediaPlayback(completionHandler: nil)
                webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
                webView.closeAllMediaPresentations(completionHandler: nil)
            }
        }

        func dismantle(_ webView: WKWebView) {
            disposed = true
            timeout?.cancel()
            webView.isHidden = true
            webView.navigationDelegate = nil
            webView.configuration.userContentController.removeScriptMessageHandler(forName: Self.messageName)
            webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
            webView.closeAllMediaPresentations(completionHandler: nil)
            webView.stopLoading()
            webView.loadHTMLString("", baseURL: nil)
        }

        private func load(_ webView: WKWebView) {
            started = true
            switch link.provider {
            case .vk:
                webView.load(URLRequest(url: link.embedURL))
            case .youtube:
                guard let bundleID = Bundle.main.bundleIdentifier?.lowercased(),
                      let origin = URL(string: "https://\(bundleID)"), origin.host == bundleID,
                      var embed = URLComponents(url: link.embedURL, resolvingAgainstBaseURL: false) else {
                    publish(.failed(.identity))
                    return
                }
                embed.queryItems = [
                    URLQueryItem(name: "playsinline", value: "1"),
                    URLQueryItem(name: "enablejsapi", value: "1"),
                    URLQueryItem(name: "origin", value: origin.absoluteString),
                ]
                guard let embedURL = embed.url else {
                    publish(.failed(.identity))
                    return
                }
                appOrigin = origin
                wrapperNavigationPending = true
                // WKWebView uses the local page's base URL as the embed's referrer.
                webView.loadHTMLString(Self.youtubePage(embedURL), baseURL: origin)
            }
        }

        private func startTimeout() {
            timeout?.cancel()
            timeout = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(25)) }
                catch { return }
                guard let self, self.state == .loading else { return }
                self.publish(.failed(.network))
            }
        }

        private func publish(_ next: ProviderVideoState) {
            guard state != next else { return }
            if case .failed = state { return }
            timeout?.cancel()
            state = next
            Task { @MainActor [weak self] in
                guard let self, !self.disposed, self.state == next else { return }
                self.onStateChange(next)
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard link.provider == .youtube, message.name == Self.messageName, message.frameInfo.isMainFrame,
                  message.frameInfo.securityOrigin.protocol == "https",
                  message.frameInfo.securityOrigin.host == appOrigin?.host else { return }
            if let event = message.body as? String, event == "ready" {
                publish(.ready)
            } else if let code = message.body as? Int {
                switch code {
                case 101, 150: publish(.failed(.embeddingDisabled))
                case 100: publish(.failed(.unavailable))
                case 153: publish(.failed(.identity))
                default: publish(.failed(.playback))
                }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            if link.provider == .youtube, active == true, action.navigationType == .linkActivated,
               action.targetFrame?.isMainFrame != false, let source = action.sourceFrame.request.url,
               MaterialVideoLink.isEmbedNavigation(source, for: .youtube), Self.isYouTubePage(url) {
                // These links belong to the official player and are only opened on a viewer's tap.
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
                return .cancel
            }
            guard let target = action.targetFrame else { return .cancel }
            if target.isMainFrame {
                if link.provider == .vk, MaterialVideoLink.isEmbedNavigation(url, for: .vk) { return .allow }
                if link.provider == .youtube, wrapperNavigationPending, isWrapperURL(url) {
                    wrapperNavigationPending = false
                    return .allow
                }
                if link.provider == .vk, state == .loading, action.navigationType == .other {
                    publish(.failed(.unavailable))
                }
                return .cancel
            }
            if url.absoluteString == "about:blank" { return .allow }
            if link.provider == .youtube, action.sourceFrame.isMainFrame {
                return MaterialVideoLink.isEmbedNavigation(url, for: .youtube) ? .allow : .cancel
            }
            // The provider can load its own child frames for captions and ads.
            return url.scheme == "https" && url.user == nil && url.password == nil ? .allow : .cancel
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            guard let url = response.response.url else { return .cancel }
            if response.isForMainFrame {
                if link.provider == .youtube { return isWrapperURL(url) ? .allow : .cancel }
                guard MaterialVideoLink.isEmbedNavigation(url, for: .vk) else {
                    publish(.failed(.unavailable))
                    return .cancel
                }
            }
            guard MaterialVideoLink.isEmbedNavigation(url, for: link.provider),
                  let status = (response.response as? HTTPURLResponse)?.statusCode, status >= 400 else { return .allow }
            publish(.failed([401, 403, 404, 410].contains(status) ? .unavailable : .network))
            return .cancel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if link.provider == .vk { publish(.ready) }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            handleNavigationError(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            handleNavigationError(error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            publish(.failed(.playback))
        }

        private func handleNavigationError(_ error: any Error) {
            let error = error as NSError
            if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
            publish(.failed(.network))
        }

        private func isWrapperURL(_ url: URL) -> Bool {
            if url.absoluteString == "about:blank" { return true }
            return url.scheme == "https" && url.host == appOrigin?.host && url.port == nil &&
                url.user == nil && url.password == nil && (url.path.isEmpty || url.path == "/") &&
                url.query == nil && url.fragment == nil
        }

        private static func isYouTubePage(_ url: URL) -> Bool {
            if MaterialVideoLink(url.absoluteString)?.provider == .youtube { return true }
            guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil || url.port == 443,
                  let host = url.host, ["www.youtube.com", "m.youtube.com", "youtube.com", "youtu.be"].contains(host) else { return false }
            let path = url.path
            return path.isEmpty || ["/", "/watch", "/playlist"].contains(path) ||
                ["/shorts/", "/live/", "/@", "/channel/", "/c/", "/user/"].contains { path.hasPrefix($0) }
        }

        private static func youtubePage(_ url: URL) -> String {
            let source = url.absoluteString
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            let nonce = UUID().uuidString
            return """
                <!doctype html>
                <html lang="ru"><head>
                <meta name="viewport" content="width=device-width, initial-scale=1">
                <meta name="referrer" content="strict-origin-when-cross-origin">
                <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'nonce-\(nonce)' https://www.youtube.com; style-src 'nonce-\(nonce)'; frame-src https://www.youtube.com https://m.youtube.com https://www.youtube-nocookie.com">
                <style nonce="\(nonce)">html,body{height:100%;margin:0;background:#000}iframe{display:block;width:100%;height:100%;border:0}</style>
                </head><body>
                <iframe id="player" title="YouTube" src="\(source)" allow="encrypted-media; fullscreen" allowfullscreen></iframe>
                <script nonce="\(nonce)">
                  function onYouTubeIframeAPIReady() {
                    const notify = data => window.webkit.messageHandlers.\(messageName).postMessage(data);
                    new YT.Player('player', { events: {
                      onReady: () => notify('ready'),
                      onError: event => notify(event.data)
                    }});
                  }
                </script>
                <script nonce="\(nonce)" src="https://www.youtube.com/iframe_api"></script>
                </body></html>
                """
        }
    }
}
