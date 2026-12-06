// MacTrailerSheet.swift — a movie's trailer inside the app: YouTube's own
// player in a sheet over the title's page, as the Apple TV plays it over its
// page. XCDYouTubeKit (the Apple TV's stream resolver) is not in the Mac
// target and YouTube breaks it often; the embedded player is the robust
// route. It plays at once, has its own full screen, and Escape or Done
// closes it; a video YouTube does not let other sites play says so, with a
// button that opens it on YouTube.
import Foundation
import AppKit
import SwiftUI
import WebKit
import PopcornKit

/// The trailer a page shows in its sheet.
struct MacTrailer: Identifiable, Equatable {
    let videoID: String
    let title: String

    var id: String { videoID }

    /// nil when the movie's trailer names no YouTube video.
    init?(movie: Movie) {
        guard let videoID = movie.trailerVideoID else { return nil }
        self.videoID = videoID
        title = movie.title
    }

    /// The video on YouTube, for the browser.
    var watchURL: URL { URL(string: "https://www.youtube.com/watch?v=\(videoID)")! }
}

struct MacTrailerSheet: View {
    let trailer: MacTrailer
    @Environment(\.dismiss) private var dismiss
    /// The player could not play this video here (YouTube's error, no network).
    @State private var failed = false

    var body: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                Color.black
                if failed {
                    unavailable
                } else {
                    MacTrailerWebView(videoID: trailer.videoID, onFailure: { failed = true }, onEscape: { dismiss() })
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
        }
        .background(Color.black)
        .frame(minWidth: 720, idealWidth: 960, maxWidth: 1600)
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Trailer")
                    .font(MacGlassFont.small)
                    .foregroundStyle(GlassPalette.secondaryText)
                Text(verbatim: trailer.title)
                    .font(MacGlassFont.bodyEmphasis)
                    .foregroundStyle(GlassPalette.primaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            Button {
                NSWorkspace.shared.open(trailer.watchURL)
                dismiss()
            } label: {
                Label("Trailer.OpenOnYouTube", systemImage: "arrow.up.right.square")
            }
            .glassActionStyle()
            .help(Text("Trailer.OpenOnYouTube"))
            Button("Close") { dismiss() }
                .glassActionStyle(prominent: true)
                // Escape, even while the player has the keyboard
                // (`MacTrailerWebView.onEscape`).
                .keyboardShortcut(.cancelAction)
        }
        .controlSize(.large)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var unavailable: some View {
        VStack(spacing: 14) {
            Image(systemName: "play.slash")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(GlassPalette.secondaryText)
            Text("Trailer.Unavailable")
                .font(MacGlassFont.bodyEmphasis)
                .foregroundStyle(GlassPalette.primaryText)
            Text("Trailer.Unavailable.Detail")
                .font(MacGlassFont.caption)
                .foregroundStyle(GlassPalette.secondaryText)
                .multilineTextAlignment(.center)
            Button {
                NSWorkspace.shared.open(trailer.watchURL)
                dismiss()
            } label: {
                Label("Trailer.OpenOnYouTube", systemImage: "arrow.up.right.square")
            }
            .glassActionStyle()
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .padding(.top, 4)
        }
        .padding(40)
    }
}

/// YouTube's IFrame player in a web view: it starts at once, with sound,
/// and has its own full screen. YouTube asks an app's web view to say who
/// embeds it: the page is served from an origin named after the app (its
/// bundle id), which the player gets as its referrer and `origin`. Any link
/// the player opens (YouTube's logo, « Watch on YouTube ») goes to the
/// browser, never inside the sheet.
private struct MacTrailerWebView: NSViewRepresentable {
    let videoID: String
    let onFailure: () -> Void
    let onEscape: () -> Void

    /// Seconds to wait for the player to say it is ready before the sheet
    /// says the trailer cannot play (no network, YouTube's script blocked).
    static let readyTimeout: TimeInterval = 15

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let coordinator = context.coordinator
        coordinator.onFailure = onFailure
        coordinator.onEscape = onEscape
        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.isElementFullscreenEnabled = true
        // Weakly held: the content controller keeps its handlers.
        configuration.userContentController.add(WeakScriptHandler(coordinator), name: Coordinator.messageName)
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = coordinator
        webView.uiDelegate = coordinator
        // Black under the page before it draws: no white flash in the sheet.
        webView.underPageBackgroundColor = .black
        coordinator.webView = webView
        coordinator.watchEscape()
        webView.loadHTMLString(Self.page(videoID: videoID, origin: Self.origin), baseURL: URL(string: Self.origin))
        coordinator.startReadyTimer(seconds: Self.readyTimeout)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onFailure = onFailure
        context.coordinator.onEscape = onEscape
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        // Closed: the sound stops at once, not when the view is freed.
        coordinator.stop()
        webView.pauseAllMediaPlayback(completionHandler: nil)
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Coordinator.messageName)
    }

    /// "https://com.popcorntime.mac": the page's origin, which YouTube
    /// reads as the app that embeds it.
    static var origin: String {
        "https://" + (Bundle.main.bundleIdentifier ?? "com.popcorntime.mac").lowercased()
    }

    /// The player page. `videoID` is checked (`Movie.trailerVideoID`: 11
    /// letters, digits, - and _), `origin` is the bundle id: nothing to
    /// escape.
    static func page(videoID: String, origin: String) -> String {
        """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}
        #player{position:absolute;top:0;left:0;width:100%;height:100%}</style>
        </head><body><div id="player"></div>
        <script>
        function post(kind, value) {
          window.webkit.messageHandlers.\(Coordinator.messageName).postMessage({kind: kind, value: value});
        }
        function onYouTubeIframeAPIReady() {
          new YT.Player('player', {
            width: '100%', height: '100%', videoId: '\(videoID)',
            playerVars: {autoplay: 1, playsinline: 1, rel: 0, fs: 1, origin: '\(origin)'},
            events: {
              onReady: function (event) { post('ready', 0); event.target.playVideo(); },
              onError: function (event) { post('error', event.data); }
            }
          });
        }
        </script>
        <script src="https://www.youtube.com/iframe_api" onerror="post('error', -1)"></script>
        </body></html>
        """
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        static let messageName = "trailer"

        weak var webView: WKWebView?
        var onFailure: () -> Void = {}
        var onEscape: () -> Void = {}
        private var isReady = false
        private var didFail = false
        private var readyTimer: Timer?
        private var keyMonitor: Any?

        /// Escape closes the sheet even when the player has the keyboard (a
        /// web view may keep the key for its page). Not in the player's own
        /// full screen: a window of its own, where Escape leaves it.
        func watchEscape() {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.keyCode == 53, let window = self.webView?.window,
                      event.window === window, event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return event }
                self.onEscape()
                return nil
            }
        }

        func startReadyTimer(seconds: TimeInterval) {
            readyTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
                guard let self, !self.isReady else { return }
                self.fail("no player after \(Int(seconds)) s")
            }
        }

        func stop() {
            readyTimer?.invalidate()
            readyTimer = nil
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
        }

        private func fail(_ reason: String) {
            guard !didFail else { return }
            didFail = true
            readyTimer?.invalidate()
            print("[Trailer] cannot play here: \(reason)")
            onFailure()
        }

        // MARK: Messages from the page

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
            switch kind {
            case "ready":
                isReady = true
                readyTimer?.invalidate()
            case "error":
                // 2: bad id, 5: HTML5 player error, 100: removed or
                // private, 101 / 150 / 152 / 153: not playable outside
                // YouTube; -1: the player's script did not load.
                fail("YouTube error \(body["value"] ?? "?")")
            default:
                break
            }
        }

        // MARK: Navigation

        /// The player page and YouTube's own frames load; a link that would
        /// replace the page goes to the browser.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            let isPage = action.targetFrame?.isMainFrame ?? true
            if isPage, action.navigationType == .linkActivated || action.navigationType == .other,
               let url = action.request.url, let scheme = url.scheme, scheme.hasPrefix("http"),
               url.host?.lowercased() != URL(string: MacTrailerWebView.origin)?.host {
                NSWorkspace.shared.open(url)
                return decisionHandler(.cancel)
            }
            // A link to another scheme (an app's) goes nowhere.
            if isPage, action.navigationType == .linkActivated,
               !["http", "https"].contains(action.request.url?.scheme?.lowercased() ?? "") {
                return decisionHandler(.cancel)
            }
            decisionHandler(.allow)
        }

        /// A link for a new window (YouTube's logo, its title): the browser.
        /// Web links only: the embed is third-party content, and another
        /// scheme would open an app (this one included) without a browser.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url, let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" {
                NSWorkspace.shared.open(url)
            }
            return nil
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            fail("load: \(error.localizedDescription)")
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            fail("load: \(error.localizedDescription)")
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            fail("web content process ended")
        }
    }

    /// Hands the page's messages to the coordinator without the content
    /// controller keeping it alive.
    private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
        weak var target: WKScriptMessageHandler?

        init(_ target: WKScriptMessageHandler) {
            self.target = target
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(controller, didReceive: message)
        }
    }
}
