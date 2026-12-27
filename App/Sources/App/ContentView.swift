import SwiftUI
import ArthurKit

/// The whole app: a box to type a Bit into, with the recent Bits under it.
struct ContentView: View {
    @StateObject private var store = AppStore()
    @StateObject private var bits = BitsStore()
    @StateObject private var outbox = OutboxStore()
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.scenePhase) private var scenePhase

    @State private var text = ""
    @State private var isSaving = false
    @State private var focusToken = 0
    @State private var showingSettings = false

    private var scheme: ColorScheme {
        Theme.effectiveScheme(appearance: store.config.appearance, system: systemScheme)
    }
    private var fontSize: CGFloat { Theme.inputFontSize() }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 12) {
            header
            captureBox
            HStack {
                PillFilterBar(
                    items: BitsMode.allCases, label: \.rawValue,
                    selection: mode, scheme: scheme, fontSize: 14
                )
                .fixedSize(horizontal: true, vertical: true)
                Spacer()
                if bits.isLoading { ProgressView().controlSize(.small) }
                OutboxBadge(outbox: outbox, scheme: scheme)
            }
            list
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .foregroundStyle(Theme.primary(scheme))
        .background(Theme.background(scheme).ignoresSafeArea())
        .preferredColorScheme(store.config.appearance == .system ? nil : scheme)
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 460)
        .pinnedOnTop(store.config.pinOnTop)
        #endif
        .sheet(isPresented: $showingSettings) { SettingsView(store: store) }
        .task { await start() }
        .onChange(of: scenePhase) { old, new in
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
    }

    private var captureBox: some View {
        VStack(alignment: .trailing, spacing: 0) {
            ZStack(alignment: .topLeading) {
                PlainTextEditor(text: $text, fontSize: fontSize, scheme: scheme, focusToken: focusToken)
                if text.isEmpty {
                    Text("New Bit")
                        .font(.system(size: fontSize))
                        .foregroundStyle(Theme.secondaryText(scheme))
                        .padding(12)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 160)
            PillActionButton(label: isSaving ? "Saving…" : "Save", scheme: scheme, action: save)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(trimmed.isEmpty || isSaving)
                .opacity(trimmed.isEmpty || isSaving ? 0.4 : 1)
                .padding(10)
        }
        .background(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
            .fill(Theme.cardBackground(scheme)))
        .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
            .stroke(Theme.primary(scheme).opacity(Theme.borderOpacity), lineWidth: Theme.borderWidth))
    }

    @ViewBuilder
    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if let message = bits.errorMessage, store.config.isConfigured {
                    Text(message).font(.caption).foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !store.config.isConfigured {
                    placeholder("Add your Baserow token and Bits table in Settings.")
                } else if bits.bits.isEmpty && bits.errorMessage == nil {
                    placeholder(bits.isLoading ? "Loading…"
                                : bits.showingArchive ? "Nothing archived yet." : "Nothing captured yet.")
                } else {
                    ForEach(bits.bits) { bit in
                        BitCard(bit: bit, isArchive: bits.showingArchive, config: store.config,
                                bits: bits, scheme: scheme, fontSize: fontSize)
                    }
                }
            }
            .padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await bits.load(store.config) }
    }

    private func placeholder(_ message: String) -> some View {
        Text(message)
            .font(.system(size: fontSize))
            .foregroundStyle(Theme.secondaryText(scheme))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
    }

    private var mode: Binding<BitsMode> {
        Binding(
            get: { bits.showingArchive ? .archive : .bits },
            set: { new in Task { await bits.setShowingArchive(new == .archive, config: store.config) } }
        )
    }

    private func start() async {
        focusToken += 1
        outbox.configProvider = { store.config }
        outbox.onDelivered = { Task { await bits.load(store.config) } }
        await bits.load(store.config)
        await outbox.drain()
    }

    /// Sends the Bit. Offline, it is queued; on any other failure the words
    /// stay in the box.
    private func save() {
        let sending = trimmed
        guard !sending.isEmpty, !isSaving else { return }
        let original = text
        isSaving = true
        Task {
            let saved = await bits.add(text: sending, config: store.config)
            isSaving = false
            guard saved || bits.lastAddWasOffline else { return }
            if !saved {
                outbox.enqueue(OutboxItem(text: sending))
                bits.errorMessage = nil
            }
            // Anything typed while it was sending stays.
            if text == original { text = "" }
        }
    }
}

enum BitsMode: String, CaseIterable, Identifiable {
    case bits = "Bits"
    case archive = "Archive"
    var id: String { rawValue }
}
