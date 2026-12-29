import Foundation

/// Dash lists on the canvas: a line that starts with "- " is a bullet. The text
/// stays plain, so a Bit reads the same in Baserow; the editor only indents it.
/// Ranges are UTF-16, the unit the system text views use.
public enum BulletList {
    public static let marker = "- "

    public struct Edit: Equatable {
        public let range: NSRange
        public let replacement: String
    }

    /// What Return should do with this selection, or nil for an ordinary
    /// newline. Inside a bullet it starts the next one; on an empty bullet it
    /// removes the dash, which ends the list.
    public static func returnKey(in text: String, selection: NSRange) -> Edit? {
        let string = text as NSString
        guard selection.location != NSNotFound, NSMaxRange(selection) <= string.length else { return nil }
        var start = 0
        var contentsEnd = 0
        string.getLineStart(&start, end: nil, contentsEnd: &contentsEnd,
                            for: NSRange(location: selection.location, length: 0))
        let line = NSRange(location: start, length: contentsEnd - start)
        let content = string.substring(with: line)
        let markerLength = (marker as NSString).length
        // With the cursor in front of the dash, Return just pushes the line down.
        guard content.hasPrefix(marker), selection.location >= start + markerLength else { return nil }
        if selection.length == 0,
           content.dropFirst(marker.count).allSatisfy(\.isWhitespace) {
            return Edit(range: line, replacement: "")
        }
        return Edit(range: selection, replacement: "\n" + marker)
    }

    /// The bulleted paragraphs, each including its line break.
    public static func lineRanges(in text: String) -> [NSRange] {
        let string = text as NSString
        var ranges: [NSRange] = []
        var location = 0
        while location < string.length {
            let line = string.lineRange(for: NSRange(location: location, length: 0))
            if string.substring(with: line).hasPrefix(marker) { ranges.append(line) }
            location = NSMaxRange(line)
        }
        return ranges
    }
}
