import Foundation
import OpenSkyCore
import WebKit

/// Maps OpenSkyCore web actions onto a WKWebView (MA-01, MA-02).
@MainActor
final class WebViewActuator: NSObject {
    weak var webView: WKWebView?

    func apply(_ action: WebViewAction) async {
        guard let webView else { return }
        switch action {
        case .scrollBy(let dy):
            let script = "window.scrollBy({top: \(dy), left: 0, behavior: 'smooth'});"
            _ = try? await webView.evaluateJavaScript(script)
        case .scrollToTop:
            _ = try? await webView.evaluateJavaScript("window.scrollTo({top: 0, behavior: 'smooth'});")
        case .scrollToBottom:
            _ = try? await webView.evaluateJavaScript(
                "window.scrollTo({top: document.body.scrollHeight, behavior: 'smooth'});"
            )
        case .pageUp:
            _ = try? await webView.evaluateJavaScript(
                "window.scrollBy({top: -Math.floor(window.innerHeight * 0.9), left: 0, behavior: 'smooth'});"
            )
        case .pageDown:
            _ = try? await webView.evaluateJavaScript(
                "window.scrollBy({top: Math.floor(window.innerHeight * 0.9), left: 0, behavior: 'smooth'});"
            )
        case .goBack:
            if webView.canGoBack { webView.goBack() }
        case .goForward:
            if webView.canGoForward { webView.goForward() }
        case .zoomIn:
            webView.pageZoom = min(webView.pageZoom + 0.1, 3.0)
        case .zoomOut:
            webView.pageZoom = max(webView.pageZoom - 0.1, 0.5)
        case .resetZoom:
            webView.pageZoom = 1.0
        case .findOnPage:
            break
        case .insertText(let text):
            let escaped = text
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "'", with: "\\'")
                .replacingOccurrences(of: "\n", with: "\\n")
            let script = """
            (function(){
              var el = document.activeElement;
              if (el && (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA' || el.isContentEditable)) {
                if ('value' in el) { el.value = (el.value || '') + '\(escaped)'; }
                else { el.textContent = (el.textContent || '') + '\(escaped)'; }
                el.dispatchEvent(new Event('input', {bubbles:true}));
              }
            })();
            """
            _ = try? await webView.evaluateJavaScript(script)
        case .highlight(let label):
            let escaped = label
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "'", with: "\\'")
            let script = """
            (function(){
              var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
              while (walker.nextNode()) {
                if (walker.currentNode.textContent && walker.currentNode.textContent.indexOf('\(escaped)') !== -1) {
                  var span = document.createElement('mark');
                  span.style.background = '#ffe08a';
                  var node = walker.currentNode;
                  var parent = node.parentNode;
                  if (!parent) break;
                  parent.replaceChild(span, node);
                  span.appendChild(node);
                  span.scrollIntoView({block:'center'});
                  break;
                }
              }
            })();
            """
            _ = try? await webView.evaluateJavaScript(script)
        }
    }

    func tapNormalized(_ point: NormalizedPoint) async {
        guard let webView else { return }
        guard let viewport = ViewportSize(
            width: Double(webView.bounds.width),
            height: Double(webView.bounds.height)
        ) else { return }
        let mapped = point.mapped(to: viewport)
        let script = """
        (function(){
          var x = \(mapped.x), y = \(mapped.y);
          var el = document.elementFromPoint(x, y);
          if (!el) return null;
          el.dispatchEvent(new MouseEvent('click', {bubbles:true, clientX:x, clientY:y, view:window}));
          return (el.innerText || el.getAttribute('aria-label') || el.getAttribute('title') || '').slice(0, 80);
        })();
        """
        _ = try? await webView.evaluateJavaScript(script)
    }

    func labelAtNormalized(_ point: NormalizedPoint) async -> String? {
        guard let webView else { return nil }
        guard let viewport = ViewportSize(
            width: Double(webView.bounds.width),
            height: Double(webView.bounds.height)
        ) else { return nil }
        let mapped = point.mapped(to: viewport)
        let script = """
        (function(){
          var el = document.elementFromPoint(\(mapped.x), \(mapped.y));
          if (!el) return null;
          return (el.innerText || el.getAttribute('aria-label') || el.getAttribute('title') || '').slice(0, 120);
        })();
        """
        return try? await webView.evaluateJavaScript(script) as? String
    }
}
