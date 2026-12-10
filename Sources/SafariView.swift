import SwiftUI
import SafariServices
import CoreImage
import CoreImage.CIFilterBuiltins

/// Renders the OAuth `authUrl` as a QR code.
///
/// Same URL as the browser flow, just presented for scanning — useful when the
/// in-app browser cannot complete a WeChat jump, or when the user would rather
/// authorise from another device. No separate endpoint is involved.
struct QRCodeView: View {
    let text: String

    var body: some View {
        Group {
            if let image = QRCodeView.makeImage(text) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.white)
                    )
            } else {
                Text("二维码生成失败")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
        }
    }

    static func makeImage(_ text: String) -> UIImage? {
        guard !text.isEmpty, let data = text.data(using: .utf8) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "H"

        guard let output = filter.outputImage else { return nil }
        // Upscale before rasterising: a 1× CI image renders blurry at any
        // reasonable display size.
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let context = CIContext()
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// In-app Safari for the OAuth authorisation page.
///
/// Why `SFSafariViewController` and not the alternatives:
///
/// - **Not `WKWebView`**: it has its own cookie jar, so a user already signed in
///   on Safari would have to log in again, and "Sign in with WeChat" frequently
///   fails inside a bare web view.
/// - **Not `ASWebAuthenticationSession`**: it wants a callback URL scheme, and
///   this flow does not use one — the app polls `auth/token` instead. Passing
///   nil is only allowed from iOS 17.4, and this app targets 15.
/// - **Not external Safari**: leaving the app means the user has to come back
///   manually, and there is no "done" affordance tied to the login sheet.
///
/// `SFSafariViewController` shares Safari's cookies and password autofill,
/// handles the jump out to the WeChat app and back, and gives the sheet a
/// natural 完成 button.
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    var onFinish: (() -> Void)? = nil

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let config = SFSafariViewController.Configuration()
        config.entersReaderIfAvailable = false
        config.barCollapsingEnabled = true

        let vc = SFSafariViewController(url: url, configuration: config)
        vc.preferredControlTintColor = UIColor(red: 0.231, green: 0.541, blue: 0.941, alpha: 1)
        vc.dismissButtonStyle = .done
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let onFinish: (() -> Void)?
        init(onFinish: (() -> Void)?) { self.onFinish = onFinish }

        func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
            onFinish?()
        }
    }
}


/// System share sheet. Used to hand a log file to Files / WeChat / Mail.
///
/// `ShareLink` is iOS 16+, and this app targets 15, so the UIKit controller is
/// wrapped directly. Sharing a file URL rather than a string keeps the filename
/// and lets the receiver save it as .log instead of a text blob.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
