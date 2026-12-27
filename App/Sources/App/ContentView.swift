import SwiftUI
import ArthurKit

/// The opening screen: a blank canvas to type a Bit on. The saved Bits are
/// one button away.
struct ContentView: View {
    @StateObject private var store = AppStore()
    @StateObject private var bits = BitsStore()
    @StateObject private var outbox = OutboxStore()
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.scenePhase) private var scenePhase

    @State private var text = ""
    @State private var session = CaptureSession()
    /// What Save is sending right now, so it isn't lost if the app quits.
    @State private var sending = ""
    @State private var status: String?
    @State private var saveError: String?
    @State private var isSaving = false
    @State private var focusToken = 0
    @State private var showingSettings = false
    @State private var showingList = false

    private var scheme: ColorScheme {
        Theme.effectiveScheme(appearance: store.config.appearance, system: systemScheme)
    }
    private var fontSize: CGFloat { Theme.inputFontSize() }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            header
            if showingList {
                BitsListView(store: store, bits: bits, scheme: scheme)
            } else {
                canvas
                footer
            }
        }
        .foregroundStyle(Theme.primary(scheme))
        .background(Theme.background(scheme).ignoresSafeArea())
        .preferredColorScheme(store.config.appearance == .system ? nil : scheme)
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 320)
        .pinnedOnTop(store.config.pinOnTop)
        #endif
        .sheet(isPresented: $showingSettings) { SettingsView(store: store) }
        .task { await start() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                await autosave()
            }
        }
        .onChange(of: text) { keepDraft() }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            Task { await autosave() }
        }
        #endif
        .onChange(of: scenePhase) { old, new in
            #if os(iOS)
            if new == .background { autosaveInBackground() }
            #endif
            guard new == .active else { return }
            // Back from the background: ready to type again.
            if old == .background { focusToken += 1 }
            Task {
                await outbox.drain()
                await bits.load(store.config)
            }
        }
        .onChange(of: store.config.bitsTableId) { Task { await bits.load(store.config) } }
        .onChange(of: store.config.baserowToken) { Task { await bits.load(store.config) } }
    }

    private var header: some View {
        HStack(spacing: 18) {
            Button {
                showingList.toggle()
                if !showingList { focusToken += 1 }
            } label: {
                Image(systemName: showingList ? "square.and.pencil" : "list.bullet")
            }
            .keyboardShortcut("l", modifiers: .command)
            .help(showingList ? "Back to writing" : "Bits")
            .accessibilityLabel(showingList ? "Back to writing" : "Bits")
            Spacer()
            #if os(macOS)
            Button {
                store.config.pinOnTop.toggle()
                store.config.save()
            } label: {
                Image(systemName: store.config.pinOnTop ? "pin.fill" : "pin")
            }
            .help("Keep on top")
            #endif
            Button { showingSettings = true } label: { Image(systemName: "gearshape") }
                .keyboardShortcut(",", modifiers: .command)
                .help("Settings")
                .accessibilityLabel("Settings")
        }
        .font(.system(size: fontSize))
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 8)
    }

    /// No box or border: the window itself is the page.
    private var canvas: some View {
        PlainTextEditor(text: $text, fontSize: fontSize, scheme: scheme, focusToken: focusToken)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if !store.config.isConfigured {
                Text("Add your Baserow token and Bits table in Settings.")
                    .font(.caption).foregroundStyle(Theme.secondaryText(scheme))
            } else if let message = saveError {
                Text(message).font(.caption).foregroundStyle(.red).lineLimit(3)
            } else if let status {
                Text(status).font(.caption).foregroundStyle(Theme.secondaryText(scheme))
            }
            OutboxBadge(outbox: outbox, scheme: scheme)
            Spacer()
            PillActionButton(label: isSaving ? "Saving…" : "Save", scheme: scheme, action: save)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(trimmed.isEmpty || isSaving)
                // Nothing to save, no button. It keeps its space so the
                // canvas doesn't jump when you start typing.
                .opacity(trimmed.isEmpty && !isSaving ? 0 : 1)
                .accessibilityHidden(trimmed.isEmpty && !isSaving)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private func start() async {
        text = session.draft
        focusToken += 1
        outbox.configProvider = { store.config }
        outbox.onDelivered = { Task { await bits.load(store.config) } }
        await bits.load(store.config)
        await outbox.drain()
    }

    private func keepDraft() {
        session.draft = [sending, text].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private func calls(_ tableId: Int) -> (create: CaptureSession.Create, update: CaptureSession.Update) {
        let client = BitsClient(token: store.config.baserowToken, tableId: tableId)
        return ({ try await client.add(text: $0) }, { try await client.update(id: $0, text: $1) })
    }

    private func flash(_ message: String) {
        status = message
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if status == message { status = nil }
        }
    }

    /// Every minute and on leaving the app. A failure is silent: the draft is
    /// on the device and the next tick tries again.
    private func autosave() async {
        guard !isSaving, !trimmed.isEmpty, store.config.isConfigured,
              let tableId = store.config.bitsTableId else { return }
        let (create, update) = calls(tableId)
        if (try? await session.sync(trimmed, tableId: tableId, create: create, update: update)) == true {
            saveError = nil
            flash("Auto-saved")
        }
    }

    #if os(iOS)
    /// Asks iOS for the few seconds needed to finish sending.
    private func autosaveInBackground() {
        let id = UIApplication.shared.beginBackgroundTask()
        Task {
            await autosave()
            UIApplication.shared.endBackgroundTask(id)
        }
    }
    #endif

    /// Save finishes the Bit and clears the canvas. Offline with nothing sent
    /// yet, it is queued; otherwise on failure the words come back.
    private func save() {
        let words = trimmed
        guard !words.isEmpty, !isSaving else { return }
        guard store.config.isConfigured, let tableId = store.config.bitsTableId else {
            saveError = BaserowError.notConfigured.localizedDescription
            return
        }
        isSaving = true
        saveError = nil
        sending = words
        text = ""
        Task {
            let (create, update) = calls(tableId)
            var restore = false
            do {
                try await session.finish(words, tableId: tableId, create: create, update: update)
                flash("Saved")
                await bits.load(store.config)
            } catch {
                if !session.hasActiveBit, isClearlyOffline(error) {
                    outbox.enqueue(OutboxItem(text: words))
                } else {
                    restore = true
                    saveError = error.localizedDescription
                }
            }
            sending = ""
            isSaving = false
            if restore { text = text.isEmpty ? words : words + "\n" + text }
            keepDraft()
        }
    }
}
