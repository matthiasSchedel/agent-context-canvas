import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct CanvasView: NSViewRepresentable {
    let bridge: BridgeController

    func makeCoordinator() -> Coordinator {
        Coordinator(bridge: bridge)
    }

    func makeNSView(context: Context) -> WKWebView {
        if let existing = bridge.persistentCanvasWebView as? CanvasWebView {
            existing.navigationDelegate = context.coordinator
            existing.onDropFiles = { urls, point in
                bridge.addFiles(urls, at: point)
            }
            bridge.webView = existing
            return existing
        }

        let contentController = WKUserContentController()
        contentController.add(bridge, name: "bridge")

        let config = WKWebViewConfiguration()
        config.userContentController = contentController

        let webView = CanvasWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        bridge.persistentCanvasWebView = webView
        bridge.webView = webView
        webView.onDropFiles = { urls, point in
            bridge.addFiles(urls, at: point)
        }

        if let url = Bundle.main.url(forResource: "canvas", withExtension: "html") {
            bridge.notifyCanvasLoadStarted()
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            bridge.notifyCanvasLoadFailed()
        }

        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        bridge.webView = nsView
        _ = context
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let bridge: BridgeController

        init(bridge: BridgeController) {
            self.bridge = bridge
        }

        func webView(
            _ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error
        ) {
            _ = webView
            _ = navigation
            _ = error
            bridge.notifyCanvasLoadFailed()
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            _ = webView
            _ = navigation
            _ = error
            bridge.notifyCanvasLoadFailed()
        }
    }
}

final class CanvasWebView: WKWebView {
    var onDropFiles: (([URL], CGPoint) -> Void)?

    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        registerForDraggedTypes([
            .fileURL,
            .URL,
            .string,
            NSPasteboard.PasteboardType(UTType.fileURL.identifier),
            NSPasteboard.PasteboardType(UTType.plainText.identifier),
            NSPasteboard.PasteboardType(UTType.utf8PlainText.identifier),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFileURLs(from: sender.draggingPasteboard).isEmpty ? [] : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFileURLs(from: sender.draggingPasteboard).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = droppedFileURLs(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }

        let local = convert(sender.draggingLocation, from: nil)
        onDropFiles?(urls, CGPoint(x: local.x, y: bounds.height - local.y))
        return true
    }

    private func droppedFileURLs(from pasteboard: NSPasteboard) -> [URL] {
        var urls: [URL] = []

        if let direct = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] {
            urls.append(contentsOf: direct.filter(\.isFileURL))
        }

        for item in pasteboard.pasteboardItems ?? [] {
            let rawValues = [
                item.string(forType: .fileURL),
                item.string(forType: .URL),
                item.string(forType: .string),
                item.string(forType: NSPasteboard.PasteboardType(UTType.fileURL.identifier)),
                item.string(forType: NSPasteboard.PasteboardType(UTType.plainText.identifier)),
                item.string(forType: NSPasteboard.PasteboardType(UTType.utf8PlainText.identifier)),
            ].compactMap { value in
                value?.trimmingCharacters(in: .whitespacesAndNewlines)
            }

            for raw in rawValues where !raw.isEmpty {
                if let url = URL(string: raw), url.isFileURL {
                    urls.append(url)
                    continue
                }
                let expanded = (raw as NSString).expandingTildeInPath
                let pathURL = URL(fileURLWithPath: expanded)
                if FileManager.default.fileExists(atPath: pathURL.path) {
                    urls.append(pathURL)
                }
            }
        }

        var seenPaths = Set<String>()
        return urls.compactMap { url in
            let normalized = url.standardizedFileURL
            let path = normalized.path
            guard !path.isEmpty, seenPaths.insert(path).inserted else { return nil }
            return normalized
        }
    }
}
