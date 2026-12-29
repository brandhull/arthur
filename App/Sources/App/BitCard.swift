import SwiftUI
import ArthurKit

/// One Bit as a card: very subtle fill plus the same hairline rounded border
/// the app's text fields use. With `isFull` it is the whole page instead.
struct BitCard: View {
    let bit: Bit
    let isArchive: Bool
    let config: Config
    @ObservedObject var bits: BitsStore
    let scheme: ColorScheme
    let fontSize: CGFloat
    var isFull = false
    /// Opens the Bit on the full page, or closes it again.
    let toggleFull: () -> Void

    @State private var isSaving = false
    @State private var copied = false
    @State private var isExpanded = false
    @State private var textHeight: CGFloat = 0

    /// The store holds the draft, so an edit carries over to the full page.
    private var isEditing: Bool { bits.drafts[bit.id] != nil }

    private var draft: Binding<String> {
        Binding(get: { bits.drafts[bit.id] ?? "" },
                set: { if isEditing { bits.drafts[bit.id] = $0 } })
    }

    /// Long Bits are cut short so the list reads as a series of cards.
    private var cutHeight: CGFloat { BulletText.height(lines: 6, fontSize: fontSize) }
    private var isLong: Bool { textHeight > cutHeight + 1 }

    private var showsFullButton: Bool { isFull || isEditing || isLong }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isEditing {
                PlainTextEditor(text: draft, fontSize: fontSize, scheme: scheme, focusToken: 1)
                    .frame(minHeight: 110, maxHeight: isFull ? .infinity : 320)
                    .padding(.trailing, 18)
                HStack(spacing: 10) {
                    Spacer()
                    PillActionButton(label: "Cancel", scheme: scheme) { bits.drafts[bit.id] = nil }
                    PillActionButton(label: isSaving ? "Saving…" : "Save", scheme: scheme, action: save)
                        .keyboardShortcut(isFull ? KeyboardShortcut(.return, modifiers: .command) : nil)
                        .disabled(isSaving)
                }
            } else {
                if isFull {
                    ScrollView { reading }
                } else {
                    reading
                        .frame(maxHeight: isExpanded ? nil : cutHeight, alignment: .top)
                        .clipped()
                        .mask(fade)
                        .contentShape(Rectangle())
                        .onTapGesture { if !isArchive { beginEditing() } }
                }

                HStack(spacing: 4) {
                    Text(bit.displayDate)
                        .font(.system(size: metaSize))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(Theme.secondaryText(scheme))
                    if isLong && !isFull { action(isExpanded ? "Less" : "More") { isExpanded.toggle() } }
                    Spacer()
                    if !isArchive { action("Edit", beginEditing) }
                    action(copied ? "Copied" : "Copy", copy)
                    action(isArchive ? "Restore" : "Archive") {
                        Task { await bits.setArchived(bit, archived: !isArchive, config: config) }
                    }
                    action("Delete") {
                        Task { await bits.delete(bit, config: config) }
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.primary(scheme).opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Theme.primary(scheme).opacity(Theme.borderOpacity), lineWidth: Theme.borderWidth)
        )
        .overlay(alignment: .topTrailing) {
            if showsFullButton { fullButton }
        }
    }

    private var reading: some View {
        BulletText(text: bit.text, fontSize: fontSize)
            .padding(.trailing, 18)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { textHeight = $0 }
    }

    /// Fades the last line of a cut-short Bit.
    private var fade: some View {
        LinearGradient(
            stops: [.init(color: .black, location: isLong && !isExpanded ? 0.75 : 1),
                    .init(color: isLong && !isExpanded ? .clear : .black, location: 1)],
            startPoint: .top, endPoint: .bottom
        )
    }

    private var fullButton: some View {
        Button(action: toggleFull) {
            Image(systemName: isFull ? "arrow.down.right.and.arrow.up.left"
                                     : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: metaSize, weight: .medium))
                .foregroundStyle(Theme.secondaryText(scheme))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Escape closes the full page, unless an edit is open.
        .keyboardShortcut(isFull && !isEditing ? KeyboardShortcut.cancelAction : nil)
        .help(isFull ? "Back to the list" : "Open full page")
        .accessibilityLabel(isFull ? "Back to the list" : "Open full page")
    }

    /// The date and the actions share one small size so the row stays on one line.
    private var metaSize: CGFloat { fontSize * 0.75 }

    private func action(_ title: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(title)
                .font(.system(size: metaSize, weight: .medium))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(Theme.secondaryText(scheme))
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func beginEditing() {
        bits.drafts[bit.id] = bit.text
    }

    private func save() {
        let newText = draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newText.isEmpty, newText != bit.text else {
            bits.drafts[bit.id] = nil
            return
        }
        isSaving = true
        Task {
            let ok = await bits.saveEdit(bit, text: newText, config: config)
            isSaving = false
            if ok { bits.drafts[bit.id] = nil }
        }
    }

    private func copy() {
        #if os(iOS)
        UIPasteboard.general.string = bit.text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(bit.text, forType: .string)
        #endif
        copied = true
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            copied = false
        }
    }
}
