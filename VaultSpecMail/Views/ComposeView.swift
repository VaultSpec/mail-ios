import PhotosUI
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// What the composer opens with, and its title.
struct ComposeRequest: Identifiable {
    let id = UUID()
    var draft: Draft
    var title: String
}

/// Writing a message: the same fields and wording as the web's composer and Android's ComposeScreen. `onSend` returns
/// true once it's sent (the screen closes) and false if it wasn't (the screen stays, with what was written).
/// `onClose` gets the draft when there's something worth keeping, or nil; `onDiscard` closes without saving.
struct ComposeView: View {
    let initial: Draft
    let title: String
    let addresses: [String]
    let onSend: (Draft) async -> Bool
    let onClose: (Draft?) -> Void
    let onDiscard: () -> Void

    /// Attachments are encrypted with the message; this keeps one message (and its copies) a sensible size, as on the web.
    static let maxFilesBytes = 10 * 1024 * 1024
    private static let email = /^[^\s@]+@[^\s@]+\.[^\s@]+$/

    @Environment(\.palette) private var p
    @State private var from = ""
    @State private var to: [Person] = []
    @State private var cc: [Person] = []
    @State private var typingTo = ""
    @State private var typingCc = ""
    @State private var showCc = false
    @State private var subject = ""
    @State private var text = ""
    @State private var files: [VSM.OutFile] = []
    @State private var bad: String?
    @State private var tooBig = false
    @State private var sending = false
    @State private var picking = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var choosingPhotos = false
    @FocusState private var focus: Field?

    private enum Field: Hashable { case to, cc, subject, body }

    init(initial: Draft, title: String, addresses: [String], onSend: @escaping (Draft) async -> Bool,
         onClose: @escaping (Draft?) -> Void, onDiscard: @escaping () -> Void) {
        self.initial = initial
        self.title = title
        self.addresses = addresses
        self.onSend = onSend
        self.onClose = onClose
        self.onDiscard = onDiscard
        _from = State(initialValue: initial.from.isEmpty ? addresses.first ?? "" : initial.from)
        _to = State(initialValue: initial.to)
        _cc = State(initialValue: initial.cc)
        _showCc = State(initialValue: !initial.cc.isEmpty)
        _subject = State(initialValue: initial.subject)
        _text = State(initialValue: initial.text)
        _files = State(initialValue: initial.files)
    }

    private static func isEmail(_ s: String) -> Bool { s.wholeMatch(of: email) != nil }

    /// Typed addresses count once they look whole, like the web: on a comma, space or semicolon, or when the field is left.
    private func add(_ raw: String, into list: inout [Person]) -> String {
        let parts = raw.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }).map(String.init)
        let wrong = parts.filter { !Self.isEmail($0) }
        bad = wrong.first
        for e in parts where Self.isEmail(e) && !list.contains(where: { $0.email.caseInsensitiveCompare(e) == .orderedSame }) {
            list.append(Person(name: String(e.split(separator: "@").first ?? ""), email: e))
        }
        return wrong.joined(separator: " ")
    }

    /// While typing: a comma, semicolon or space finishes the addresses before it. What comes after is still being
    /// typed, so it stays in the field untouched (replacing the whole field mid-word could lose fast keystrokes).
    private func addFinished(_ raw: String, into list: inout [Person]) -> String {
        guard let cut = raw.lastIndex(where: { $0 == "," || $0 == ";" || $0.isWhitespace }) else { return raw }
        let rest = String(raw[raw.index(after: cut)...])
        let kept = add(String(raw[..<cut]), into: &list)
        return kept.isEmpty ? rest : kept + " " + rest
    }

    private func withTyped(_ list: [Person], _ typed: String) -> [Person] {
        let t = typed.trimmingCharacters(in: .whitespaces)
        guard Self.isEmail(t), !list.contains(where: { $0.email.caseInsensitiveCompare(t) == .orderedSame }) else { return list }
        return list + [Person(name: String(t.split(separator: "@").first ?? ""), email: t)]
    }

    private var current: Draft {
        Draft(id: initial.id, from: from, to: withTyped(to, typingTo), cc: withTyped(cc, typingCc), subject: subject, text: text,
              inReplyTo: initial.inReplyTo, references: initial.references, files: files)
    }

    private var everyone: [Person] { withTyped(to, typingTo) + withTyped(cc, typingCc) }

    private func close() {
        let d = current
        onClose(d.worthKeeping || !typingTo.trimmingCharacters(in: .whitespaces).isEmpty ? d : nil)
    }

    private func send() {
        typingTo = add(typingTo, into: &to)
        typingCc = add(typingCc, into: &cc)
        guard !to.isEmpty || !cc.isEmpty else { bad = bad ?? ""; return }
        sending = true
        let d = current
        Task { if !(await onSend(d)) { sending = false } }
    }

    private func attach(_ picked: [VSM.OutFile]) {
        let next = files + picked.filter { f in !files.contains { $0.name == f.name && $0.data.count == f.data.count } }
        tooBig = next.reduce(0) { $0 + $1.data.count } > Self.maxFilesBytes
        if !tooBig { files = next }
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Hairline()
            ScrollView {
                VStack(spacing: 0) {
                    fromRow
                    Hairline()
                    RecipientRow(label: "To", list: $to, typing: $typingTo, focus: $focus, field: .to,
                                 add: { typingTo = add(typingTo, into: &to) }, separated: { typingTo = addFinished(typingTo, into: &to) }) {
                        if !showCc { TextAction(label: "Cc") { showCc = true; focus = .cc } }
                    }
                    Hairline()
                    if showCc {
                        RecipientRow(label: "Cc", list: $cc, typing: $typingCc, focus: $focus, field: .cc,
                                     add: { typingCc = add(typingCc, into: &cc) }, separated: { typingCc = addFinished(typingCc, into: &cc) }) { EmptyView() }
                        Hairline()
                    }
                    if let bad {
                        Text(bad.isEmpty ? "Add someone to send to." : "“\(bad)” isn't an email address.")
                            .font(Fonts.bodySmall).foregroundStyle(p.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Space.xl).padding(.vertical, Space.sm)
                    }
                    FieldRow(label: "Subject") {
                        TextField("", text: $subject, prompt: Text("Subject").foregroundStyle(p.faint))
                            .font(Fonts.bodyLarge).foregroundStyle(p.text)
                            .textInputAutocapitalization(.sentences)
                            .focused($focus, equals: .subject)
                            .submitLabel(.next)
                            .onSubmit { focus = .body }
                            .accessibilityLabel("Subject")
                    }
                    Hairline()
                    TextField("", text: $text, prompt: Text("Write your message").foregroundStyle(p.faint), axis: .vertical)
                        .font(Fonts.bodyLarge).foregroundStyle(p.text)
                        .lineLimit(10...)
                        .textInputAutocapitalization(.sentences)
                        .focused($focus, equals: .body)
                        .frame(maxWidth: .infinity, minHeight: 220, alignment: .topLeading)
                        .padding(.horizontal, Space.xl).padding(.vertical, Space.lg)
                        .contentShape(.rect)
                        .onTapGesture { focus = .body }
                        .accessibilityLabel("Message")
                    if !files.isEmpty || tooBig {
                        VStack(alignment: .leading, spacing: Space.sm) {
                            Flow(spacing: Space.sm) {
                                ForEach(Array(files.enumerated()), id: \.offset) { _, f in
                                    FileChip(file: f) { files.removeAll { $0 == f }; tooBig = false }
                                }
                            }
                            if tooBig { Text("Attachments can add up to 10 MB.").font(Fonts.bodySmall).foregroundStyle(p.danger) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Space.xl).padding(.bottom, Space.lg)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            Hairline()
            footer
        }
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(p.background.ignoresSafeArea())
        .interactiveDismissDisabled()
        .task {
            try? await Task.sleep(for: .milliseconds(350))
            focus = initial.to.isEmpty ? .to : .body
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task {
                let picked = await Task.detached(priority: .userInitiated) { urls.compactMap(Self.read) }.value
                attach(picked)
            }
        }
        .photosPicker(isPresented: $choosingPhotos, selection: $photos, matching: .any(of: [.images, .videos]))
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            Task {
                var picked: [VSM.OutFile] = []
                for (i, item) in items.enumerated() {
                    guard var data = try? await item.loadTransferable(type: Data.self) else { continue }
                    let type = item.supportedContentTypes.first ?? .jpeg
                    // Where a photo was taken stays on this device
                    if type.conforms(to: .image), let clean = Self.withoutLocation(data) { data = clean }
                    let ext = type.preferredFilenameExtension ?? "jpg"
                    picked.append(VSM.OutFile(name: "Photo \(files.count + i + 1).\(ext)", type: type.preferredMIMEType ?? "application/octet-stream", data: data))
                }
                attach(picked)
            }
        }
    }

    /// The same image with its GPS metadata removed (the rest of the metadata, like orientation, is kept), copied
    /// without re-encoding where possible; an image with no location comes back unchanged. nil when it can't be read
    /// as an image (then it's attached as the file it is).
    nonisolated static func withoutLocation(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        func hasLocation(_ d: Data) -> Bool {
            guard let s = CGImageSourceCreateWithData(d as CFData, nil) else { return true }
            return (0..<CGImageSourceGetCount(s)).contains { (CGImageSourceCopyPropertiesAtIndex(s, $0, nil) as? [CFString: Any])?[kCGImagePropertyGPSDictionary] != nil }
        }
        if !hasLocation(data) { return data }
        // One frame: copy it as it is, with the image's own metadata minus GPS (the flag only applies when the
        // metadata is passed in)
        if count == 1, let meta = CGImageSourceCopyMetadataAtIndex(source, 0, nil) {
            let out = NSMutableData()
            if let dest = CGImageDestinationCreateWithData(out, type, 1, nil),
               CGImageDestinationCopyImageSource(dest, source, [kCGImageDestinationMetadata: meta, kCGImageMetadataShouldExcludeGPS: true] as CFDictionary, nil),
               !hasLocation(out as Data) { return out as Data }
        }
        // Otherwise (several frames, or the copy kept it): write each frame again with GPS cleared
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, type, count, nil) else { return nil }
        for i in 0..<count {
            var props = (CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]) ?? [:]
            props[kCGImagePropertyGPSDictionary] = kCFNull
            CGImageDestinationAddImageFromSource(dest, source, i, props as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest), !hasLocation(out as Data) else { return nil }
        return out as Data
    }

    nonisolated private static func read(_ url: URL) -> VSM.OutFile? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        return VSM.OutFile(name: url.lastPathComponent, type: type, data: data)
    }

    // MARK: Parts

    private var toolbar: some View {
        HStack(spacing: Space.xs) {
            ToolButton(icon: .arrowLeft, label: "Save draft and close", color: p.text) { close() }
                .disabled(sending)
            Text(title).font(Fonts.titleMedium).foregroundStyle(p.text)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            Menu {
                Button { choosingPhotos = true } label: { Label("Photo library", systemImage: "photo.on.rectangle") }
                Button { picking = true } label: { Label("Choose files", systemImage: "folder") }
            } label: {
                PhIcon(.paperclip, size: 20, color: p.muted).frame(width: 44, height: 44).contentShape(.rect)
            }
            .accessibilityLabel("Attach files")
            .disabled(sending)
            ToolButton(icon: .trash, label: "Discard") { onDiscard() }
                .disabled(sending)
            if sending {
                HStack(spacing: Space.sm) {
                    ProgressView().controlSize(.small).tint(p.accentText)
                    Text("Sending").font(Fonts.label).foregroundStyle(p.muted)
                }
                .padding(.horizontal, Space.lg).frame(minHeight: 44)
            } else {
                PrimaryButton(title: "Send", icon: .send) { send() }
                    .disabled(everyone.isEmpty && typingTo.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(.horizontal, Space.sm)
        .frame(minHeight: 64)
    }

    @ViewBuilder private var fromRow: some View {
        if addresses.count > 1 {
            Menu {
                ForEach(addresses, id: \.self) { a in
                    Button { from = a } label: { if a == from { Label(a, systemImage: "checkmark") } else { Text(a) } }
                }
            } label: {
                FieldRow(label: "From") {
                    HStack {
                        Text(from).font(Fonts.bodyLarge).foregroundStyle(p.text).lineLimit(3).multilineTextAlignment(.leading)
                        Spacer()
                        PhIcon(.caretDown, size: 16, color: p.muted)
                    }
                }
                .contentShape(.rect)
            }
            .accessibilityLabel("From \(from)")
        } else {
            FieldRow(label: "From") { Text(from).font(Fonts.bodyLarge).foregroundStyle(p.body).lineLimit(3) }
        }
    }

    /// What happens to it, said plainly before it's sent (the web's wording).
    private var footer: some View {
        let all = everyone
        let outside = all.filter { !isVaultSpecAddress($0.email) }
        let e2e = !all.isEmpty && outside.isEmpty
        let said = if all.isEmpty { "Mail to VaultSpec addresses is end-to-end encrypted." }
            else if e2e { "End-to-end encrypted with post-quantum keys" }
            else if outside.count == all.count { "Outside VaultSpec, so it's sent over TLS." }
            else { "\(outside.map(\.email).joined(separator: ", ")) \(outside.count > 1 ? "are" : "is") outside VaultSpec, so it's sent over TLS." }
        return HStack(spacing: 6) {
            if e2e { PhIcon(.lock, size: 13, color: p.success) }
            Text(said).font(e2e ? Fonts.bodySmall.weight(.medium) : Fonts.bodySmall).foregroundStyle(e2e ? p.success : p.muted)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.xl).padding(.vertical, Space.md)
        .accessibilityElement(children: .combine)
    }
}

private struct FieldRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content
    @Environment(\.palette) private var p
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the accessibility text sizes the label goes above the field instead of beside it
        let big = typeSize.isAccessibilitySize
        AnyLayout(big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 0))) {
            Text(label).font(Fonts.bodyMedium).foregroundStyle(p.muted).frame(width: big ? nil : 64, alignment: .leading)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, big ? Space.sm : 0)
        .frame(minHeight: 52)
    }
}

private struct TextAction: View {
    let label: String
    let action: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        Button(action: action) {
            Text(label).font(Fonts.label).foregroundStyle(p.accentText).padding(.horizontal, Space.md).frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Add \(label)")
    }
}

/// Addresses as chips (a green lock on VaultSpec ones: end to end), then the field for the next one.
private struct RecipientRow<Field: Hashable, Trailing: View>: View {
    let label: String
    @Binding var list: [Person]
    @Binding var typing: String
    var focus: FocusState<Field?>.Binding
    let field: Field
    let add: () -> Void
    let separated: () -> Void
    @ViewBuilder let trailing: Trailing
    @Environment(\.palette) private var p
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let big = typeSize.isAccessibilitySize
        AnyLayout(big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .top, spacing: 0))) {
            Text(label).font(Fonts.bodyMedium).foregroundStyle(p.muted).frame(width: big ? nil : 64, alignment: .leading).padding(.top, big ? Space.sm : 15)
            Flow(spacing: 6, fillLast: true) {
                ForEach(list, id: \.email) { person in chip(person) }
                TextField("", text: $typing, prompt: Text(list.isEmpty ? "name@vaultspecmail.com" : "").foregroundStyle(p.faint))
                    .font(Fonts.bodyLarge).foregroundStyle(p.text)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused(focus, equals: field)
                    .onSubmit(add)
                    // Finished addresses turn into chips once typing pauses: changing the field while keys are still
                    // arriving (the chip moves the field to a new line) would drop the next keystrokes
                    .task(id: typing) {
                        guard typing.contains(where: { $0 == "," || $0 == ";" || $0 == " " }) else { return }
                        try? await Task.sleep(for: .milliseconds(600))
                        if !Task.isCancelled { separated() }
                    }
                    .onChange(of: focus.wrappedValue) { old, now in if old == field && now != field { add() } }
                    .frame(minWidth: 140, minHeight: 36)
                    .accessibilityLabel("\(label) addresses")
            }
            .padding(.vertical, Space.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing.padding(.top, 4)
        }
        .padding(.leading, Space.xl).padding(.trailing, Space.sm)
        .frame(minHeight: 52)
    }

    private func chip(_ person: Person) -> some View {
        let e2e = isVaultSpecAddress(person.email)
        return HStack(spacing: 4) {
            HStack(spacing: 4) {
                if e2e { PhIcon(.lock, size: 12, color: p.success) }
                Text(person.email).font(Fonts.bodySmall).foregroundStyle(p.text).lineLimit(1).truncationMode(.middle)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(e2e ? "\(person.email), VaultSpec address: end-to-end encrypted" : "\(person.email), outside VaultSpec: sent over TLS")
            Button { list.removeAll { $0.email == person.email } } label: {
                PhIcon(.x, size: 13, color: p.muted).frame(width: 32, height: 32).contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Remove \(person.email)")
        }
        .padding(.leading, 10)
        .frame(maxWidth: 240, minHeight: 32)
        .background(e2e ? p.success.opacity(0.12) : p.raised, in: .capsule)
        .overlay(Capsule().stroke(e2e ? p.success.opacity(0.35) : p.outline, lineWidth: 1))
    }
}

private struct FileChip: View {
    let file: VSM.OutFile
    let onRemove: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        HStack(spacing: 6) {
            PhIcon(.paperclip, size: 14, color: p.muted)
            Text(file.name).font(Fonts.bodySmall).foregroundStyle(p.text).lineLimit(1).truncationMode(.middle).frame(maxWidth: 200, alignment: .leading)
            Text(MimeReader.size(file.data.count)).font(Fonts.bodySmall).foregroundStyle(p.muted)
            Button(action: onRemove) { PhIcon(.x, size: 13, color: p.muted).frame(width: 40, height: 40).contentShape(.rect) }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Remove \(file.name)")
        }
        .padding(.leading, 12)
        .frame(minHeight: 40)
        .background(p.raised, in: .capsule)
        .overlay(Capsule().stroke(p.outline, lineWidth: 1))
    }
}

/// Lays its children out in rows, wrapping when a row is full.
struct Flow: Layout {
    var spacing: CGFloat = 8
    /// The last child (a text field) takes what's left of its row.
    var fillLast = false

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [[(Int, CGSize)]] {
        var rows: [[(Int, CGSize)]] = [[]]
        var x: CGFloat = 0
        for (i, v) in subviews.enumerated() {
            // Each child at its own width, unless that's wider than the row
            var size = v.sizeThatFits(.unspecified)
            if size.width > width { size = v.sizeThatFits(.init(width: width, height: nil)) }
            let w = min(size.width, width)
            if x > 0 && x + w > width {
                rows.append([])
                x = 0
            }
            rows[rows.count - 1].append((i, CGSize(width: w, height: size.height)))
            x += w + spacing
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        let r = rows(width, subviews)
        let height = r.reduce(0) { $0 + ($1.map(\.1.height).max() ?? 0) } + spacing * CGFloat(max(0, r.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            let h = row.map(\.1.height).max() ?? 0
            var x = bounds.minX
            for (n, (i, size)) in row.enumerated() {
                let w = fillLast && n == row.count - 1 && i == subviews.count - 1 ? bounds.maxX - x : size.width
                subviews[i].place(at: CGPoint(x: x, y: y + (h - size.height) / 2), proposal: .init(width: w, height: size.height))
                x += size.width + spacing
            }
            y += h + spacing
        }
    }
}
