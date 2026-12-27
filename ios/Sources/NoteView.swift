import SwiftUI

/// What a note starts from: how the page looked when New Note was tapped.
struct Draft: Identifiable {
    let id = UUID()
    let picture: UIImage?
    let page: String
    let width: String

    @MainActor
    init(pages: [Page]) async {
        var pictures: [UIImage] = []
        for page in pages {
            if let picture = await page.snapshot() { pictures.append(picture) }
        }
        picture = Self.sideBySide(pictures)
        let url = pages.first?.url
        page = pages.isEmpty ? "" : (url?.path(percentEncoded: false)).flatMap { $0.isEmpty ? nil : $0 } ?? "/"
        width = pages.map { "\(Int($0.web.bounds.width))" }.joined(separator: " and ")
    }

    private static func sideBySide(_ pictures: [UIImage]) -> UIImage? {
        guard pictures.count > 1 else { return pictures.first }
        let gap: CGFloat = 20
        let size = CGSize(
            width: pictures.reduce(-gap) { $0 + $1.size.width + gap },
            height: pictures.map(\.size.height).max() ?? 0
        )
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor.systemGray.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            var x: CGFloat = 0
            for picture in pictures {
                picture.draw(at: CGPoint(x: x, y: 0))
                x += picture.size.width + gap
            }
        }
    }
}

/// The quick note: type or dictate, then send. Mark is for pointing at things.
struct NoteView: View {
    let draft: Draft
    let site: String

    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var marks: [SiteNote.Mark] = []
    @State private var isMarking = false
    @State private var isDiscarding = false
    @State private var error: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(draft.picture == nil ? "What needs fixing?" : "What's wrong here?", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                        .focused($isFocused)
                }
                if let picture = draft.picture {
                    Section {
                        HStack(spacing: 12) {
                            Image(uiImage: picture)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 44, height: 72, alignment: .top)
                                .clipShape(.rect(cornerRadius: 6))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading) {
                                Text("Screenshot")
                                Text(detail)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(marks.isEmpty ? "Mark" : "Edit Marks") { isMarking = true }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .fixedSize()
                        }
                    }
                }
            }
            .navigationTitle("New Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") {
                        if hasContent { isDiscarding = true } else { dismiss() }
                    }
                    .confirmationDialog("Discard this note?", isPresented: $isDiscarding, titleVisibility: .visible) {
                        Button("Discard", role: .destructive) { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send", systemImage: "arrow.up", action: send)
                        .disabled(!hasContent)
                }
            }
            .alert("Couldn't Save the Note", isPresented: $error.isPresent(), presenting: error) { _ in } message: { Text($0) }
        }
        .interactiveDismissDisabled(hasContent)
        .onAppear { isFocused = true }
        .fullScreenCover(isPresented: $isMarking) {
            if let picture = draft.picture {
                MarkView(picture: picture, marks: $marks)
            }
        }
    }

    private var hasContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !marks.isEmpty
    }

    private var detail: String {
        let place = draft.page == "/" ? "Home page" : draft.page
        guard !marks.isEmpty else { return place }
        return marks.count == 1 ? "\(place), 1 mark" : "\(place), \(marks.count) marks"
    }

    private func send() {
        let note = SiteNote(
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            marks: marks,
            page: draft.page,
            width: draft.width,
            device: UIDevice.current.model
        )
        let picture = draft.picture.map { Pin.draw(marks, on: $0) }?.jpegData(compressionQuality: 0.8)
        do {
            try store.add(NoteUpload(note: note, picture: picture), site: site)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Tap each thing that's wrong and say what it is.
struct MarkView: View {
    let picture: UIImage
    @Binding var marks: [SiteNote.Mark]

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: UUID?

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let width = min(geometry.size.width, picture.size.width * 1.5)
                let height = width * picture.size.height / picture.size.width
                ScrollView {
                    Image(uiImage: picture)
                        .resizable()
                        .frame(width: width, height: height)
                        .accessibilityLabel("Screenshot")
                        .accessibilityIdentifier("screenshot")
                        .onTapGesture { point in add(x: point.x / width, y: point.y / height) }
                        .overlay {
                            ForEach(Array(marks.enumerated()), id: \.element.id) { index, mark in
                                Pin(number: index + 1)
                                    .position(x: mark.x * width, y: mark.y * height)
                                    .allowsHitTesting(false)
                            }
                        }
                        .frame(maxWidth: .infinity)
                }
            }
            .safeAreaInset(edge: .bottom) { list }
            .navigationTitle("Tap What's Wrong")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private var list: some View {
        if !marks.isEmpty {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(Array(marks.enumerated()), id: \.element.id) { index, mark in
                            HStack(spacing: 12) {
                                Pin(number: index + 1)
                                TextField("What's wrong here?", text: text(of: mark.id))
                                    .focused($focus, equals: mark.id)
                                    .submitLabel(.done)
                                Button("Remove Mark \(index + 1)", systemImage: "xmark.circle.fill") {
                                    marks.removeAll { $0.id == mark.id }
                                }
                                .labelStyle(.iconOnly)
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 44, minHeight: 44)
                            }
                            .id(mark.id)
                        }
                    }
                    .padding(.leading, 16)
                    .padding(.vertical, 8)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: marks.count) { proxy.scrollTo(marks.last?.id) }
            }
            // Three rows, then it scrolls: the picture needs the room.
            .frame(height: CGFloat(min(marks.count, 3)) * 56 + 8)
            .glassEffect(.regular, in: .rect(cornerRadius: 28))
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
    }

    private func add(x: Double, y: Double) {
        let mark = SiteNote.Mark(x: x, y: y, text: "")
        marks.append(mark)
        Task { focus = mark.id }
    }

    /// By ID, since a row can outlive its mark for a moment.
    private func text(of id: UUID) -> Binding<String> {
        Binding(
            get: { marks.first { $0.id == id }?.text ?? "" },
            set: { text in
                if let index = marks.firstIndex(where: { $0.id == id }) { marks[index].text = text }
            }
        )
    }
}

struct Pin: View {
    let number: Int

    var body: some View {
        Text(number, format: .number)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(.blue, in: .circle)
            .overlay { Circle().stroke(.white, lineWidth: 2.5) }
            .shadow(radius: 3)
            .accessibilityLabel("Mark \(number)")
    }

    /// The same pins, drawn into the picture that goes to the Mac.
    @MainActor
    static func draw(_ marks: [SiteNote.Mark], on picture: UIImage) -> UIImage {
        guard !marks.isEmpty else { return picture }
        return UIGraphicsImageRenderer(size: picture.size).image { _ in
            picture.draw(at: .zero)
            for (index, mark) in marks.enumerated() {
                let renderer = ImageRenderer(content: Pin(number: index + 1).padding(6))
                renderer.scale = 3
                guard let pin = renderer.uiImage else { continue }
                pin.draw(at: CGPoint(
                    x: mark.x * picture.size.width - pin.size.width / 2,
                    y: mark.y * picture.size.height - pin.size.height / 2
                ))
            }
        }
    }
}
