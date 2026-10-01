import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

/// What the Phone button shows: a QR code to scan with the phone camera and
/// the tailnet URL, or, for a site bound only to loopback, a way to restart
/// it reachable.
struct PhonePopover: View {
    let row: ListenerRow
    let routes: [PhoneRoute]
    let dismiss: () -> Void

    @EnvironmentObject private var store: PortsStore
    @State private var copied = false
    /// Remembered across servers: whichever network the phone was on last.
    @AppStorage(Preferences.phoneRouteKey) private var preferredRoute = PhoneRoute.Kind.wifi.rawValue

    private var route: PhoneRoute? {
        routes.first { $0.id == preferredRoute } ?? routes.first
    }

    var body: some View {
        VStack(spacing: 12) {
            if routes.count > 1 {
                Picker("Network", selection: $preferredRoute) {
                    ForEach(routes) { route in
                        Text(route.kind.rawValue).tag(route.id)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .help("Wi-Fi works when the phone is on the same network. Tailscale works anywhere, with Tailscale on the phone.")
            }

            if let url = route?.url {
                if let image = QRCode.image(for: url) {
                    Image(nsImage: image)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 180, height: 180)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 8).fill(.white))
                        .accessibilityLabel("QR code for \(url)")
                }

                Text(verbatim: url.replacingOccurrences(of: "http://", with: ""))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Button {
                    copyToPasteboard(url)
                    copied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy URL", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(minWidth: 110)
                }
                .controlSize(.large)
                .tint(copied ? Palette.statusListening : nil)

                Text("Safari warns that the connection isn't secure because dev servers use plain http. It's your own Mac, so it's safe to continue.")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Image(systemName: "iphone.slash")
                    .font(.system(size: 28))
                    .foregroundStyle(.tertiary)
                Text("Local only")
                    .font(.system(size: 13, weight: .semibold))
                Text("This server was started without --host, so the phone can't reach it.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Restart with --host") {
                    dismiss()
                    store.restart(row)
                }
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 240)
    }
}

enum QRCode {
    static func image(for string: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let cgImage = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return NSImage(cgImage: cgImage, size: output.extent.size)
    }
}
