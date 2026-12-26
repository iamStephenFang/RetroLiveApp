import SafariServices
import SwiftUI

/// A web page presented inside the app instead of the system browser.
struct InAppBrowserItem: Identifiable {
    let id = UUID()
    let url: URL

    init(url: URL) {
        self.url = url
    }
}

/// Wraps `SFSafariViewController` so help links stay in the app.
struct InAppBrowserView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.preferredControlTintColor = .label
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

extension View {
    func inAppBrowser(item: Binding<InAppBrowserItem?>) -> some View {
        sheet(item: item) { page in
            InAppBrowserView(url: page.url)
                .ignoresSafeArea()
        }
    }
}