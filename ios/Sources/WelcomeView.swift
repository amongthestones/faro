import SwiftUI

/// Says what runs where. The first screen until there's a Mac to talk to, and
/// in the More menu after that.
struct WelcomeView: View {
    var isConnected = false

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Faro").font(.largeTitle.bold())
                        Text("See the sites on your Mac, and write down what to fix.")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    part("The sites run on your Mac", "desktopcomputer",
                         "Tap one to open it. **Stop** turns it off on the Mac too. Closing it here leaves it running.")
                    part("Notes go to your Mac", "square.and.pencil",
                         "If the Mac is asleep, they wait here until it's back.")
                    if !isConnected {
                        part("Connect your Mac", "qrcode.viewfinder",
                             "In Faro on the Mac, open Settings, turn on **Phone page**, and scan the code with this device's camera. Then tap **Use this Mac in the Faro app**. Tailscale needs to be on here and on the Mac.")
                    }
                }
                .frame(maxWidth: 480, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .toolbar {
                if isConnected {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", systemImage: "checkmark") { dismiss() }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !isConnected {
                    NavigationLink("Enter Address") { AddressView() }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .padding(.bottom, 16)
                }
            }
        }
    }

    private func part(_ title: LocalizedStringKey, _ image: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Image(systemName: image)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text)
            }
        }
    }
}

/// For when the code can't be scanned.
struct AddressView: View {
    /// Adding another Mac, rather than the first.
    var isSheet = false

    @Environment(\.dismiss) private var dismiss
    @Environment(Store.self) private var store
    @State private var text = ""
    @State private var isWrong = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Form {
            Section {
                TextField("your-mac.example.ts.net", text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .focused($isFocused)
                    .onSubmit(connect)
                Button("Connect", action: connect)
                    .disabled(text.isEmpty)
            } footer: {
                if isWrong {
                    Text("That isn't a Tailscale address. It ends in .ts.net.")
                        .foregroundStyle(.red)
                } else {
                    Text("In Faro on that Mac, open Settings and turn on Phone page. The address is there, with a code you can scan with this device's camera instead.")
                }
            }
        }
        .navigationTitle(isSheet ? "Add a Mac" : "Your Mac's Address")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isSheet {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .onAppear { isFocused = true }
    }

    private func connect() {
        isWrong = !store.connect(to: text)
        if !isWrong, isSheet { dismiss() }
    }
}
