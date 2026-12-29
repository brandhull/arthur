import SwiftUI

/// A plain-text editor that wraps UITextView and NSTextView directly, because
/// SwiftUI's TextEditor gets two things wrong: an empty one on iOS draws an
/// oversized caret, and on the Mac it never spellchecks.
struct PlainTextEditor: View {
    @Binding var text: String
    let fontSize: CGFloat
    let scheme: ColorScheme
    /// Takes the cursor each time this changes to a new non-zero value.
    var focusToken: Int = 0

    var body: some View {
        #if os(iOS)
        UITextViewBridge(text: $text, font: .systemFont(ofSize: fontSize), textColor: UIColor(Theme.primary(scheme)),
                         focusToken: focusToken)
            .padding(12)
        #else
        NSTextViewBridge(
            text: $text, font: .systemFont(ofSize: fontSize), textColor: NSColor(Theme.primary(scheme)),
            focusToken: focusToken
        )
        .padding(12)
        #endif
    }
}

#if os(iOS)
import UIKit

private struct UITextViewBridge: UIViewRepresentable {
    @Binding var text: String
    let font: UIFont
    let textColor: UIColor
    let focusToken: Int

    func makeUIView(context: Context) -> UITextView {
        // TextKit 1, not the default TextKit 2 — TextKit 2 lays long text out
        // lazily from estimated heights, which made long notes blank out,
        // bounce, and lose the cursor while typing.
        let view = UITextView(usingTextLayoutManager: false)
        view.font = font
        view.textColor = textColor
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = true
        view.isEditable = true
        view.isUserInteractionEnabled = true
        // Explicit rather than relying on UITextView's own default — .default
        // lets the system infer behavior from context, which wasn't reliably
        // showing squiggly underlines in testing; .yes forces it on
        // unconditionally, the same certainty macOS's isContinuousSpell-
        // CheckingEnabled = true gives on the other platform.
        view.spellCheckingType = .yes
        view.autocorrectionType = .default
        view.delegate = context.coordinator
        view.text = text
        // Putting the keyboard away: dragging the text down dismisses it, and
        // a button above the keyboard does the same on demand.
        view.keyboardDismissMode = .interactive
        // iPad keyboards have their own hide key; iPhone ones don't.
        if UIDevice.current.userInterfaceIdiom == .phone {
            // A rounded button in the same shape as the cards, sitting
            // on a keyboard-styled strip with breathing room around it.
            let bar = UIInputView(frame: CGRect(x: 0, y: 0, width: 0, height: 56), inputViewStyle: .keyboard)
            bar.allowsSelfSizing = true
            let button = KeyboardHideButton(type: .system)
            let glyph = UIImage(systemName: "keyboard.chevron.compact.down",
                                withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .regular))
            button.setImage(glyph, for: .normal)
            button.accessibilityLabel = "Hide keyboard"
            button.tintColor = UIColor { t in UIColor(Theme.primary(t.userInterfaceStyle == .dark ? .dark : .light)) }
            button.backgroundColor = UIColor { t in UIColor(Theme.cardBackground(t.userInterfaceStyle == .dark ? .dark : .light)) }
            button.layer.cornerRadius = Theme.cornerRadius
            button.layer.cornerCurve = .continuous
            button.layer.borderWidth = Theme.borderWidth
            button.layer.borderColor = UIColor.separator.cgColor
            button.addAction(UIAction { [weak view] _ in view?.resignFirstResponder() }, for: .touchUpInside)
            button.translatesAutoresizingMaskIntoConstraints = false
            bar.addSubview(button)
            NSLayoutConstraint.activate([
                button.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -12),
                button.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
                // Sized from the glyph, so the space around it is the same on
                // every side.
                button.widthAnchor.constraint(equalToConstant: (glyph?.size.width ?? 24) + 20),
                button.heightAnchor.constraint(equalToConstant: (glyph?.size.height ?? 20) + 20)
            ])
            view.inputAccessoryView = bar
        }
        return view
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        // Brandon: on iPad specifically, several words into typing in Quick
        // Capture, already-typed text would visually vanish — cursor still
        // visible and advancing, still able to keep typing, but the glyphs
        // themselves gone. Root cause: overwriting `.text` while iOS has an
        // active "marked text" session (the underlined candidate from
        // autocorrect/predictive typing) corrupts the text view's visual
        // layer without breaking the underlying input session — a
        // documented UIKit hazard, and far more likely on iPad because its
        // predictive-text bar suggests (and marks) far more aggressively
        // than iPhone's. `updateUIView` fires on effectively every SwiftUI
        // re-render, so `uiView.text = text` was firing mid-composition
        // constantly. Skipping the whole sync while marked text is pending
        // is the standard fix — the delegate callback below still keeps
        // `text` current once the candidate is committed/dismissed and
        // markedTextRange clears, so nothing is lost, just deferred.
        guard uiView.markedTextRange == nil else { return }
        // A disabled editor stops being
        // editable, which also drops the keyboard if this had focus.
        let enabled = context.environment.isEnabled
        if uiView.isEditable != enabled { uiView.isEditable = enabled }
        if uiView.text != text { uiView.text = text }
        if uiView.font != font { uiView.font = font }
        if uiView.textColor != textColor { uiView.textColor = textColor }
        if focusToken != context.coordinator.focused, focusToken != 0, enabled {
            context.coordinator.focused = focusToken
            DispatchQueue.main.async { uiView.becomeFirstResponder() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        var focused = 0
        init(text: Binding<String>) { self.text = text }
        func textViewDidChange(_ textView: UITextView) {
            text.wrappedValue = textView.text
        }
    }
}

/// The keyboard symbol draws slightly left of its own center, which shows as
/// uneven padding inside the button; this shifts it back.
private final class KeyboardHideButton: UIButton {
    override func layoutSubviews() {
        super.layoutSubviews()
        if let imageView { imageView.center.x = bounds.midX }
    }
}
#endif

#if os(macOS)
import AppKit

private struct NSTextViewBridge: NSViewRepresentable {
    @Binding var text: String
    let font: NSFont
    let textColor: NSColor
    let focusToken: Int

    func makeNSView(context: Context) -> NSScrollView {
        // TextKit 1, not the default TextKit 2 — TextKit 2 lays long text out
        // lazily from estimated heights, which made long notes blank out,
        // bounce, and lose the cursor while typing.
        let textView = NSTextView(usingTextLayoutManager: false)
        textView.font = font
        textView.textColor = textColor
        textView.drawsBackground = false
        textView.isEditable = true
        textView.isRichText = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        // The actual fix — see PlainTextEditor's own doc comment for why
        // this was never on in the first place (native TextEditor gave no
        // way to set it, and NSTextView doesn't default to true when
        // created programmatically instead of via a nib).
        textView.isContinuousSpellCheckingEnabled = true
        textView.isGrammarCheckingEnabled = true
        textView.isAutomaticSpellingCorrectionEnabled = true
        textView.delegate = context.coordinator
        textView.string = text

        let scrollView = NSScrollView()
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        // Without this, the scroller track/thumb stayed visibly drawn in
        // the corner even when there was nothing to scroll (an empty or
        // short capture box) — autohidesScrollers is what tells AppKit to
        // only actually show it while scrolling/content overflows, rather
        // than keeping it permanently present just because
        // hasVerticalScroller made one exist.
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? NSTextView else { return }
        // Same class of bug as UITextViewBridge's identical guard (see its
        // comment) — overwriting .string while AppKit has an active marked-
        // text session (IME composition, e.g. CJK input) is the AppKit
        // equivalent hazard. Less likely to trigger via plain autocorrect
        // on Mac, but cheap to guard against for the same reason.
        guard !textView.hasMarkedText() else { return }
        let enabled = context.environment.isEnabled
        if textView.isEditable != enabled { textView.isEditable = enabled }
        if textView.isSelectable != enabled { textView.isSelectable = enabled }
        if textView.string != text { textView.string = text }
        if textView.font != font { textView.font = font }
        if textView.textColor != textColor { textView.textColor = textColor }
        if focusToken != context.coordinator.focused, focusToken != 0, enabled {
            context.coordinator.focused = focusToken
            DispatchQueue.main.async { textView.window?.makeFirstResponder(textView) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var focused = 0
        init(text: Binding<String>) { self.text = text }
        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text.wrappedValue = textView.string
        }
    }
}
#endif
