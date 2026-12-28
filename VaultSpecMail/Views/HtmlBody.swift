import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Senders whose images you chose to load. Held in memory while Mail is open; never written to the device.
@Observable
final class ImagesAllowed {
    static let shared = ImagesAllowed()
    private(set) var senders: Set<String> = []
    func allow(_ sender: String) { senders.insert(sender.lowercased()) }
    func allowed(_ sender: String) -> Bool { senders.contains(sender.lowercased()) }
}

/// A message's HTML in a web view that can't do anything but show it: no JavaScript, no storage, no network until
/// you allow images for the sender (so a tracking pixel can't tell when you open it), and links open in your browser,
/// never inside Mail. The HTML was already cleaned on the device (HTML.clean). A plain note reads in the reader's own
/// colours; mail its sender laid out is on a card, recoloured in dark mode unless it's a dark design already.
struct MailHTMLBody: View {
    let messageId: String
    let html: String
    let sender: String
    @Environment(\.palette) private var p
    @State private var height: CGFloat = 40

    var body: some View {
        let allowed = ImagesAllowed.shared.allowed(sender)
        let designed = HTML.isDesigned(html)
        VStack(alignment: .leading, spacing: Space.md) {
            if HTML.hasRemote(html) && !allowed {
                HStack(spacing: 10) {
                    PhIcon(.image, size: 16, color: p.muted)
                    Text("Images aren't loaded, so the sender can't tell when you open this.")
                        .font(Fonts.bodySmall).foregroundStyle(p.body).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { ImagesAllowed.shared.allow(sender) } label: {
                        Text("Load images").font(Fonts.bodySmall.weight(.semibold)).foregroundStyle(p.accentText)
                            .frame(minHeight: 44).padding(.horizontal, Space.sm).contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                }
                .padding(.leading, 14).padding(.trailing, Space.xs)
                .background(p.surface, in: .rect(cornerRadius: Radius.small))
                .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(p.outline, lineWidth: 1))
            }
            let recoloured = designed && p.dark ? DarkMail.recolour(html, surface: 0x152035, text: 0xEEF1F7) : nil
            let look = recoloured != nil ? PageLook(background: "#152035", text: "#EEF1F7", link: "#A9BFF2", padding: "16px", dark: true)
                     : designed ? PageLook(background: "#FFFFFF", text: "#16213A", link: "#24448A", padding: "16px")
                                : PageLook(background: nil, text: p.dark ? "#C8CFDD" : "#34405A", link: p.dark ? "#A9BFF2" : "#24448A", padding: "0")
            let page = LockedWebView(page: PageLook.page(recoloured ?? (designed ? DarkMail.asDrawn(html) : html), network: allowed, look: look), network: allowed, background: !designed ? nil : recoloured != nil ? UIColor(p.surface) : .white, height: $height)
                .frame(height: height)
                .id("\(messageId)-\(allowed)-\(p.dark)")
            if designed {
                page
                    .background(recoloured != nil ? p.surface : Color.white, in: .rect(cornerRadius: Radius.large))
                    .clipShape(.rect(cornerRadius: Radius.large))
                    .overlay(RoundedRectangle(cornerRadius: Radius.large).stroke(p.outline, lineWidth: 1))
            } else {
                page
            }
        }
    }
}

/// The page's colours: a designed message's own page, or the reader's colours (no background) for a plain note.
private struct PageLook {
    let background: String?
    let text: String
    let link: String
    let padding: String
    var dark = false

    static func page(_ body: String, network: Bool, look: PageLook) -> String {
        let img = network ? "data: https:" : "data:"
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src \(img); font-src data:">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>html,body{margin:0;background:\(look.background ?? "transparent");color:\(look.text)}body{padding:\(look.padding);font:17px/1.55 -apple-system,sans-serif;overflow-wrap:anywhere;-webkit-text-size-adjust:100%}
        img{max-width:100%;height:auto}table{max-width:100%!important}a{color:\(look.link)}\(look.dark ? "img{filter:drop-shadow(0 0 1px rgba(255,255,255,.7))}" : "")</style></head><body>\(body)</body></html>
        """
    }
}

/// Blocks every load but the page itself and inline data, or with images allowed, images over HTTPS too: a second lock
/// behind the page's Content-Security-Policy.
@MainActor
private enum Rules {
    private static var compiled: [Bool: WKContentRuleList] = [:]

    static func list(network: Bool) async -> WKContentRuleList? {
        if let r = compiled[network] { return r }
        var rules: [[String: Any]] = [
            ["trigger": ["url-filter": ".*"], "action": ["type": "block"]],
            // Content-rule regexes have no alternation, so one rule per scheme
            ["trigger": ["url-filter": "^about:"], "action": ["type": "ignore-previous-rules"]],
            ["trigger": ["url-filter": "^data:"], "action": ["type": "ignore-previous-rules"]],
        ]
        if network {
            rules.append(["trigger": ["url-filter": "^https:", "resource-type": ["image"]], "action": ["type": "ignore-previous-rules"]])
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rules), let json = String(data: data, encoding: .utf8) else { return nil }
        let list = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "vsm-\(network ? "images" : "none")",
                                                                                       encodedContentRuleList: json)
        compiled[network] = list
        return list
    }
}

private struct LockedWebView: UIViewRepresentable {
    let page: String
    let network: Bool
    /// The card's colour, or none to show the reader behind it.
    let background: UIColor?
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(height: $height) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.dataDetectorTypes = []
        config.allowsInlineMediaPlayback = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.suppressesIncrementalRendering = true
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.isOpaque = background != nil
        view.backgroundColor = background ?? .clear
        view.scrollView.backgroundColor = background ?? .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.bounces = false
        view.allowsLinkPreview = false
        let page = page, network = network
        Task {
            // Nothing loads until the blocking rules are in place
            guard let rules = await Rules.list(network: network) else { return }
            view.configuration.userContentController.add(rules)
            view.loadHTMLString(page, baseURL: nil)
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let height: Binding<CGFloat>
        init(height: Binding<CGFloat>) { self.height = height }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            // Links open in the browser (or Mail's own compose, later); the page itself is the only thing loaded here
            if action.navigationType == .linkActivated, let url = action.request.url {
                if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { await UIApplication.shared.open(url) }
                return .cancel
            }
            let scheme = action.request.url?.scheme?.lowercased()
            return action.targetFrame?.isMainFrame == true && (scheme == "about" || scheme == nil) ? .allow : .cancel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            measure(webView)
            // Images and fonts can still change the size a moment later
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                measure(webView)
            }
        }

        private func measure(_ webView: WKWebView) {
            // The page's own scripts are off; this runs in the app's own script world, which they can't reach
            webView.evaluateJavaScript("Math.max(document.body.scrollHeight, document.documentElement.scrollHeight)", in: nil, in: .defaultClient) { result in
                let h = (try? result.get() as? NSNumber).map { CGFloat(truncating: $0) } ?? webView.scrollView.contentSize.height
                if h > 0, abs(h - self.height.wrappedValue) > 1 { self.height.wrappedValue = h }
            }
        }
    }
}

/// A decrypted attachment, handed to Files from memory.
struct DecryptedFile: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    let file: MimeReader.File

    init(file: MimeReader.File) { self.file = file }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.featureUnsupported) }

    /// Its type from the name, then from the message, so Files shows the right icon and app.
    var contentType: UTType {
        let ext = (file.name as NSString).pathExtension
        return (ext.isEmpty ? nil : UTType(filenameExtension: ext)) ?? UTType(mimeType: file.type) ?? .data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: file.data) }
}
