import SwiftUI
import ArthurKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// A Bit's text as read on a card. SwiftUI's Text can't hang-indent, so each
/// line is its own Text, and a dash line keeps its dash in a column of its own.
struct BulletText: View {
    let text: String
    let fontSize: CGFloat

    static let lineSpacing: CGFloat = 3

    /// The height of this many lines.
    static func height(lines: Int, fontSize: CGFloat) -> CGFloat {
        #if os(iOS)
        let line = UIFont.systemFont(ofSize: fontSize).lineHeight
        #else
        let line = NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: fontSize))
        #endif
        return line * CGFloat(lines) + lineSpacing * CGFloat(lines - 1)
    }

    var body: some View {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        VStack(alignment: .leading, spacing: Self.lineSpacing) {
            ForEach(lines.indices, id: \.self) { index in
                let line = lines[index]
                if line.hasPrefix(BulletList.marker) {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(BulletList.marker).fixedSize()
                        wrapped(String(line.dropFirst(BulletList.marker.count)))
                    }
                    .padding(.leading, (fontSize * 0.75).rounded())
                } else {
                    wrapped(line)
                }
            }
        }
        .font(.system(size: fontSize))
        .lineSpacing(Self.lineSpacing)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// An empty line still takes up its height.
    private func wrapped(_ line: String) -> some View {
        Text(line.isEmpty ? " " : line).fixedSize(horizontal: false, vertical: true)
    }
}
