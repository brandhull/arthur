import SwiftUI
import ArthurKit
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

/// The Emerson half of Settings: which folder holds the notes on this device,
/// and which notes new tasks go to. Shown when Emerson is chosen as the place
/// Arthur keeps its notes.
struct EmersonSettingsSection: View {
    @Binding var inboxes: [InboxDestination]
    @Binding var defaultInboxId: String?
    let scheme: ColorScheme
    let fieldFont: Font?

    @State private var folder: String? = EmersonLocation.root()
    @State private var isChosen = EmersonLocation.isChosen
    @State private var status = ""
    @State private var candidates: [CraftDocument] = []
    @State private var pickingFolder = false
    @State private var error: String?

    private var inboxBorder: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(Theme.primary(scheme).opacity(Theme.borderOpacity), lineWidth: Theme.borderWidth)
    }

    var body: some View {
        FieldLabel(title: "Emerson notes folder")
        FieldBox(scheme: scheme) {
            VStack(alignment: .leading, spacing: 4) {
                Text(folder.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "Not chosen")
                    .font(fieldFont)
                    .lineLimit(2)
                    .truncationMode(.middle)
                if !status.isEmpty {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        HStack(spacing: 12) {
            Button(folder == nil ? "Choose folder…" : "Choose a different folder…") { chooseFolder() }
            #if os(macOS)
            if isChosen {
                Button("Use Emerson's own folder") {
                    EmersonLocation.clearChoice()
                    reload()
                }
            }
            #endif
        }
        .font(fieldFont)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        #if os(iOS)
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                do { try EmersonLocation.choose(url); error = nil } catch { self.error = error.localizedDescription }
                reload()
            case .failure(let failure):
                error = failure.localizedDescription
            }
        }
        #endif
        Text(hint)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.top, 6)
        if let error {
            Text(error).font(.caption).foregroundStyle(.red).padding(.horizontal, 20).padding(.top, 4)
        }

        FieldLabel(title: "Inbox notes")
        if !inboxes.isEmpty {
            VStack(spacing: 0) {
                ForEach(inboxes) { inbox in
                    HStack {
                        Text(inbox.name).font(fieldFont)
                        Spacer()
                        Button {
                            inboxes.removeAll { $0.id == inbox.id }
                            if defaultInboxId == inbox.id { defaultInboxId = nil }
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(inbox.name)")
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    if inbox.id != inboxes.last?.id { Divider().padding(.leading, 12) }
                }
            }
            .overlay(inboxBorder)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
        FieldBox(scheme: scheme) {
            MenuFieldPicker(
                placeholder: "Add an inbox note…",
                options: candidates.filter { c in !inboxes.contains { $0.id == c.id } }
                    .map { doc in
                        (label: doc.folder.map { "\(doc.title)  ·  \($0)" } ?? doc.title, value: Optional(doc.id))
                    },
                noneValue: Optional<String>.none,
                selection: Binding(get: { nil }, set: { picked in
                    guard let picked, let doc = candidates.first(where: { $0.id == picked }) else { return }
                    inboxes.append(InboxDestination(id: doc.id, name: doc.title, url: ""))
                }),
                fontSize: Theme.inputFontSize(), scheme: scheme
            )
        }
        Text("Tasks without an inbox note go to the daily note of their due day.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.top, 6)

        if !inboxes.isEmpty {
            FieldLabel(title: "Default inbox")
            FieldBox(scheme: scheme) {
                MenuFieldPicker(
                    placeholder: "Daily note of the due day",
                    options: inboxes.map { (label: $0.name, value: Optional($0.id)) },
                    noneValue: Optional<String>.none,
                    selection: $defaultInboxId, fontSize: Theme.inputFontSize(), scheme: scheme
                )
            }
        }
        Color.clear.frame(height: 0)
            .task { reload() }
    }

    private var hint: String {
        #if os(macOS)
        "Arthur reads and writes Emerson's notes in this folder. Emerson's own folder is used unless you choose another."
        #else
        "Pick iCloud Drive › Emerson once. Arthur keeps access to it."
        #endif
    }

    private func chooseFolder() {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the folder that holds Emerson's notes"
        if panel.runModal() == .OK, let url = panel.url {
            do { try EmersonLocation.choose(url); error = nil } catch { self.error = error.localizedDescription }
            reload()
        }
        #else
        pickingFolder = true
        #endif
    }

    /// Re-reads where the folder is and what's in it.
    private func reload() {
        folder = EmersonLocation.root()
        isChosen = EmersonLocation.isChosen
        guard let folder else { status = "No folder chosen yet."; candidates = []; return }
        let backend = EmersonNotesBackend(root: folder)
        Task {
            do {
                let docs = try await backend.listDocuments()
                candidates = docs.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                status = "\(docs.count) notes found."
            } catch {
                candidates = []
                status = error.localizedDescription
            }
        }
    }
}
