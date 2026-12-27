import SwiftUI
import ArthurKit

/// Baserow token, the Bits table, and appearance. Saved on Done.
struct SettingsView: View {
    @ObservedObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var token = ""
    @State private var databaseText = ""
    @State private var tableId: Int?
    @State private var tables: [BaserowTable] = []
    @State private var tableError: String?
    @State private var appearance: AppearanceMode = .platformDefault

    private var databaseId: Int? { Int(databaseText.trimmingCharacters(in: .whitespaces)) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Baserow") {
                    SecureField("API token", text: $token)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    TextField("Database ID", text: $databaseText)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                    Picker("Bits table", selection: $tableId) {
                        Text("Select a table").tag(Int?.none)
                        // The saved table stays selectable while the list loads or fails.
                        if let tableId, !tables.contains(where: { $0.id == tableId }) {
                            Text("Table \(String(tableId))").tag(Int?.some(tableId))
                        }
                        ForEach(tables) { Text($0.name).tag(Int?.some($0.id)) }
                    }
                    if let tableError {
                        Text(tableError).font(.caption).foregroundStyle(.red)
                    }
                }
                Section("Appearance") {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(AppearanceMode.allCases) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                Section {
                    Text("Arthur \(AppVersion.display)").font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { save() } }
            }
            .onAppear(perform: load)
            .task(id: "\(token)|\(databaseText)") { await loadTables() }
        }
        #if os(macOS)
        .frame(width: 440, height: 380)
        #endif
    }

    private func load() {
        token = store.config.baserowToken
        databaseText = store.config.bitsDatabaseId.map(String.init) ?? ""
        tableId = store.config.bitsTableId
        appearance = store.config.appearance
    }

    private func loadTables() async {
        tableError = nil
        guard !token.isEmpty, let databaseId else { tables = []; return }
        // Wait for typing to pause; a newer edit cancels this one.
        try? await Task.sleep(nanoseconds: 500_000_000)
        guard !Task.isCancelled else { return }
        do {
            tables = try await BaserowClient(token: token.trimmingCharacters(in: .whitespaces)).listTables(databaseId: databaseId)
        } catch {
            guard !Task.isCancelled else { return }
            tables = []
            tableError = error.localizedDescription
        }
    }

    private func save() {
        store.config.appearance = appearance
        var new = store.config
        new.baserowToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        new.bitsDatabaseId = databaseId
        new.bitsTableId = tableId
        if new != store.config {
            new.save()
            store.config = new
        } else {
            store.objectWillChange.send()
        }
        dismiss()
    }
}
