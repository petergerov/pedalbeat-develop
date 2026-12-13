import SwiftUI
#if canImport(MessageUI)
import MessageUI
#endif

/// Feedback in the app's bottom bar: a mail to pedalbeat@gerov.com (`Feedback`) with the details that help to answer.
/// iPhone / iPad: Mail's compose sheet, else any mail app through `mailto:`; with no mail app the address to copy.
/// Mac: the default mail app.
struct FeedbackButton: View {
    @Environment(\.openURL) private var openURL
    @State private var composing = false
    @State private var showAddress = false
    private let host = "PedalBeat app"

    var body: some View {
        Button(action: send) {
            Label("Feedback", systemImage: "envelope")
        }
        .buttonStyle(.borderless)
        .help("Send feedback, a question or a bug report to \(Feedback.address)")
        #if os(iOS)
        .sheet(isPresented: $composing) { MailComposer(host: host).ignoresSafeArea() }
        #endif
        .alert("Feedback", isPresented: $showAddress) {
            Button("Copy Address") { copyAddress() }
            Button("OK", role: .cancel) {}
        } message: {
            Text("Write to \(Feedback.address): ideas, questions, bugs. Thank you!")
        }
    }

    private func send() {
        #if os(iOS)
        if MFMailComposeViewController.canSendMail() { composing = true; return }
        #endif
        guard let url = Feedback.mailURL(host: host) else { showAddress = true; return }
        openURL(url) { accepted in if !accepted { showAddress = true } }
    }

    private func copyAddress() {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Feedback.address, forType: .string)
        #else
        UIPasteboard.general.string = Feedback.address
        #endif
    }
}

#if os(iOS)
/// Mail's compose sheet, filled in.
private struct MailComposer: UIViewControllerRepresentable {
    let host: String
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let vc = MFMailComposeViewController()
        vc.setToRecipients([Feedback.address])
        vc.setSubject(Feedback.subject)
        vc.setMessageBody(Feedback.body(host: host), isHTML: false)
        vc.mailComposeDelegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: MFMailComposeViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(dismiss: dismiss) }

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let dismiss: DismissAction
        init(dismiss: DismissAction) { self.dismiss = dismiss }
        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult,
                                   error: Error?) {
            dismiss()
        }
    }
}
#endif
