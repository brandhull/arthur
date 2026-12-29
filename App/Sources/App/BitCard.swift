import SwiftUI
import ArthurKit

/// One Bit as a card: very subtle fill plus the same hairline rounded border
/// the app's text fields use.
struct BitCard: View {
    let bit: Bit
    let isArchive: Bool
    let config: Config
    @ObservedObject var bits: BitsStore
    let scheme: ColorScheme
    let fontSize: CGFloat

    @State private var isEditing = false
    @State private var draft = ""
    @State private var isSaving = false
    @State private var copied = false
    @State private var isExpanded = false

    /// Long Bits are cut short so the list reads as a series of cards.
    private var isLong: Bool { bit.text.count > 240 || bit.text.filter(\.isNewline).count >= 6 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isEditing {
                PlainTextEditor(text: $draft, fontSize: fontSize, scheme: scheme, focusToken: 1)
                    .frame(minHeight: 110, maxHeight: 320)
                HStack(spacing: 10) {
                    Spacer()
                    PillActionButton(label: "Cancel", scheme: scheme) { isEditing = false }
                    PillActionButton(label: isSaving ? "Saving…" : "Save", scheme: scheme, action: save)
                        .disabled(isSaving)
                }
            } else {
                Text(bit.text)
                    .font(.system(size: fontSize))
                    .lineSpacing(3)
                    .lineLimit(isLong && !isExpanded ? 6 : nil)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { if !isArchive { beginEditing() } }

                HStack(spacing: 4) {
                    Text(bit.displayDate)
                        .font(.system(size: metaSize))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(Theme.secondaryText(scheme))
                    if isLong { action(isExpanded ? "Less" : "More") { isExpanded.toggle() } }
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
        draft = bit.text
        isEditing = true
    }

    private func save() {
        let newText = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newText.isEmpty, newText != bit.text else {
            isEditing = false
            return
        }
        isSaving = true
        Task {
            let ok = await bits.saveEdit(bit, text: newText, config: config)
            isSaving = false
            if ok { isEditing = false }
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
