import SwiftUI
import ArthurKit

private enum BitsMode: String, CaseIterable, Identifiable {
    case bits = "Bits"
    case archive = "Archive"
    var id: String { rawValue }
}

/// The saved Bits as cards, newest first, and the Archive. A page in the main
/// window, in place of the canvas.
struct BitsListView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var bits: BitsStore
    let scheme: ColorScheme

    private var fontSize: CGFloat { Theme.inputFontSize() }

    /// The Bit open on the full page, if any.
    @State private var openID: Int?

    var body: some View {
        Group {
            if let bit = bits.bits.first(where: { $0.id == openID }) {
                VStack(alignment: .leading, spacing: 8) {
                    if let message = bits.errorMessage {
                        Text(message).font(.caption).foregroundStyle(.red)
                    }
                    card(bit, isFull: true)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                list
            }
        }
        .padding(.top, 4)
        .foregroundStyle(Theme.primary(scheme))
        .task { await bits.load(store.config) }
    }

    private func card(_ bit: Bit, isFull: Bool) -> some View {
        BitCard(bit: bit, isArchive: bits.showingArchive, config: store.config,
                bits: bits, scheme: scheme, fontSize: fontSize, isFull: isFull,
                toggleFull: { openID = isFull ? nil : bit.id })
    }

    private var list: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                PillFilterBar(
                    items: BitsMode.allCases, label: \.rawValue,
                    selection: mode, scheme: scheme, fontSize: 14
                )
                .fixedSize(horizontal: true, vertical: true)
                if bits.isLoading { ProgressView().controlSize(.small) }
                Spacer()
            }
            .padding(.horizontal, 20)
            ScrollView {
                LazyVStack(spacing: 10) {
                    if let message = bits.errorMessage {
                        Text(message).font(.caption).foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if bits.bits.isEmpty && bits.errorMessage == nil {
                        Text(bits.isLoading ? "Loading…"
                             : bits.showingArchive ? "Nothing archived yet." : "Nothing captured yet.")
                            .font(.system(size: fontSize))
                            .foregroundStyle(Theme.secondaryText(scheme))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(bits.bits) { bit in
                        card(bit, isFull: false)
                    }
                }
                .padding(.leading, 20)
                .padding(.trailing, 14)
                .padding(.bottom, 16)
            }
            .refreshable { await bits.load(store.config) }
        }
    }

    private var mode: Binding<BitsMode> {
        Binding(
            get: { bits.showingArchive ? .archive : .bits },
            set: { new in Task { await bits.setShowingArchive(new == .archive, config: store.config) } }
        )
    }
}
