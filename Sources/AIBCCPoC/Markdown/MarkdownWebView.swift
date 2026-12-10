import AppKit
import SwiftUI
import WebKit

/// Renders Markdown with the bundled micromark renderer (Renderer/dist).
/// Only the renderer bundle may load; link clicks open in the browser and
/// never navigate this view (MD-05). If the renderer cannot load or run, it
/// reports failure so the panel can fall back to plain source (MD-02).
struct MarkdownWebView: NSViewRepresentable {
    let source: String
    let documentURL: URL?
    let revision: Int
    let onRendererFailure: @MainActor (String) -> Void
    /// List-search words and the ⌘F text to paint (FD-01).
    var marks = DocumentMarks.none
    /// The places the document painted, after each render or repaint.
    var onMarks: (@MainActor (MarkResult) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(onFailure: onRendererFailure)
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        context.coordinator.loadRenderer(into: webView)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onMarks = onMarks
        context.coordinator.show(source: context.coordinator.display(source), documentURL: documentURL, revision: revision,
                                 marks: marks, in: webView)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private struct Pending {
            let source: String
            let keepScroll: Bool
            let marks: DocumentMarks
        }

        private let onFailure: @MainActor (String) -> Void
        private var rendererDirectory: URL?
        private var isRendererLoaded = false
        private var pending: Pending?
        private var shownDocument: URL?
        private var shownRevision = -1
        private var shownMarks = DocumentMarks.none
        private var displayed: (source: String, display: String)?

        /// `MarkdownSource.forDisplay`, once per source: typing in the find
        /// bar redraws the reader on every key.
        func display(_ source: String) -> String {
            if let displayed, displayed.source == source { return displayed.display }
            let display = MarkdownSource.forDisplay(source)
            displayed = (source, display)
            return display
        }
        /// Only the latest call's result is reported: a late answer for an
        /// earlier document or text must not overwrite the count.
        private var calls = 0
        var onMarks: (@MainActor (MarkResult) -> Void)?
        private var readinessTimer: Task<Void, Never>?

        init(onFailure: @escaping @MainActor (String) -> Void) {
            self.onFailure = onFailure
        }

        /// Failures can surface during `makeNSView`; SwiftUI state must not be
        /// mutated synchronously there, so report on the next main-actor turn.
        private func reportFailure(_ reason: String) {
            let callback = onFailure
            Task { @MainActor in callback(reason) }
        }

        func loadRenderer(into webView: WKWebView) {
            guard let directory = Bundle.main.resourceURL?
                .appendingPathComponent(AppConstants.Paths.rendererDirectory, isDirectory: true),
                FileManager.default.fileExists(atPath: directory.appendingPathComponent(AppConstants.Paths.rendererEntry).path)
            else {
                reportFailure("renderer bundle missing")
                return
            }
            rendererDirectory = directory.standardizedFileURL
            webView.loadFileURL(directory.appendingPathComponent(AppConstants.Paths.rendererEntry), allowingReadAccessTo: directory)
            readinessTimer = Task { [weak self] in
                try? await Task.sleep(for: AppConstants.Artifacts.rendererReadyTimeout)
                guard let self, !Task.isCancelled, !self.isRendererLoaded else { return }
                self.reportFailure("renderer did not load in time")
            }
        }

        func show(source: String, documentURL: URL?, revision: Int, marks: DocumentMarks, in webView: WKWebView) {
            if revision != shownRevision || documentURL != shownDocument {
                let next = Pending(source: source, keepScroll: documentURL == shownDocument, marks: marks)
                shownRevision = revision
                shownDocument = documentURL
                shownMarks = marks
                guard isRendererLoaded else {
                    pending = next
                    return
                }
                evaluate(next, in: webView)
            } else if marks != shownMarks {
                let reveal = marks.reveal != shownMarks.reveal
                shownMarks = marks
                guard isRendererLoaded else {
                    // Painted with the document once the renderer is up.
                    pending = pending.map { Pending(source: $0.source, keepScroll: $0.keepScroll, marks: marks) }
                    return
                }
                call("aibccMark", Self.payload(marks, reveal: reveal), failsDocument: false, in: webView)
            }
        }

        private static func payload(_ marks: DocumentMarks, reveal: Bool) -> [String: Any] {
            ["terms": marks.terms, "find": marks.find, "current": marks.current, "reveal": reveal]
        }

        func webView(_ webView: WKWebView, didFinish _: WKNavigation!) {
            isRendererLoaded = true
            readinessTimer?.cancel()
            if let next = pending {
                pending = nil
                evaluate(next, in: webView)
            }
        }

        func webView(_: WKWebView, didFail _: WKNavigation!, withError error: any Error) {
            reportFailure("navigation failed: \(error.localizedDescription)")
        }

        func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: any Error) {
            reportFailure("renderer load failed: \(error.localizedDescription)")
        }

        func webViewWebContentProcessDidTerminate(_: WKWebView) {
            isRendererLoaded = false
            reportFailure("renderer process terminated")
        }

        func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            if action.navigationType == .linkActivated {
                openExternally(url)
                return .cancel
            }
            return isInsideRenderer(url) ? .allow : .cancel
        }

        private func evaluate(_ payload: Pending, in webView: WKWebView) {
            let body: [String: Any] = ["source": payload.source, "keepScroll": payload.keepScroll,
                                       "marks": Self.payload(payload.marks, reveal: false)]
            call("aibccShow", body, failsDocument: true, in: webView)
        }

        /// Runs a renderer function with a JSON argument; the latest call's
        /// paint result is reported to `onMarks`. A script error fails the
        /// document only for showing it: painting cannot take it down.
        private func call(_ function: String, _ body: [String: Any], failsDocument: Bool, in webView: WKWebView) {
            guard let data = try? JSONSerialization.data(withJSONObject: body),
                  let json = String(data: data, encoding: .utf8)
            else {
                reportFailure("could not encode document")
                return
            }
            calls += 1
            let call = calls
            webView.evaluateJavaScript("window.\(function)(\(json))") { [weak self] result, error in
                let reported = (result as? [String: Any]).flatMap { values -> MarkResult? in
                    guard let count = values["count"] as? Int, let terms = values["terms"] as? Int else { return nil }
                    return MarkResult(count: count, terms: terms)
                }
                let reason = failsDocument ? error.map { "render script failed: \($0.localizedDescription)" } : nil
                MainActor.assumeIsolated {
                    if let reason { self?.reportFailure(reason) }
                    if let reported, let self, call == self.calls { self.onMarks?(reported) }
                }
            }
        }

        private func isInsideRenderer(_ url: URL) -> Bool {
            guard url.isFileURL, let rendererDirectory else { return false }
            return url.standardizedFileURL.path.hasPrefix(rendererDirectory.path)
        }

        private func openExternally(_ url: URL) {
            guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return }
            NSWorkspace.shared.open(url)
        }
    }
}
