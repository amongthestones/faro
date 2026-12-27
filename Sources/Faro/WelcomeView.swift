import SwiftUI

/// Says what runs where. Shown over the window the first time, and from the
/// Help menu after that.
struct WelcomeView: View {
    static let seenKey = "welcomed"

    let isPhonePageOn: Bool
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 60, height: 60)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Faro").font(.title.bold())
                    Text("Your sites run on this Mac. Look at them on your phone.")
                        .foregroundStyle(.secondary)
                }
            }
            part("Run your sites", "macwindow",
                 "Every site in your sites folder is listed here. Start one and it keeps running when you close Faro. Sites Claude started show up too.")
            part("Open them on iPhone and iPad", "iphone",
                 "Turn on **Phone page** in Settings and scan the code. Your phone shows what's running on this Mac, so the Mac has to be awake, with Tailscale on both.")
            part("Write down what to fix", "square.and.pencil",
                 "In the iPhone or iPad app, tap **New Note** and mark the spot. The note and a screenshot are saved in the site's folder on this Mac. **Copy for Claude** gives you the prompt to paste.")
            HStack {
                Spacer()
                if !isPhonePageOn {
                    SettingsLink { Text("Open Settings…") }
                }
                Button("Done", action: done)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 480)
    }

    private func part(_ title: LocalizedStringKey, _ image: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: image)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
