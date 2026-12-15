import SwiftUI
import WebKit

/// Shows the engine's current page inside the mini browser box.
struct BrowserView: UIViewRepresentable {
    let webView: WKWebView?

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .white
        v.clipsToBounds = true
        return v
    }

    func updateUIView(_ container: UIView, context: Context) {
        guard let wv = webView else {
            container.subviews.forEach { $0.removeFromSuperview() }
            return
        }
        if wv.superview !== container {
            container.subviews.forEach { $0.removeFromSuperview() }
            wv.frame = container.bounds
            wv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.addSubview(wv)
        }
    }
}
