import AppKit
import SwiftUI

/// A plain-text editor in a monospaced font, with optional XML highlighting. Built on
/// NSTextView so that smart quotes and other substitutions, which would break a property
/// list, stay off, and so that the find bar works.
struct CodeEditor: NSViewRepresentable {
    @Binding var text: String
    var isEditable = true
    var highlightsXML = true
    /// Keeps the end of the text in view when it changes, as a log viewer should.
    var followsEnd = false

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        let textView = scrollView.documentView as! NSTextView
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.font = Self.font
        textView.typingAttributes = [.font: Self.font, .foregroundColor: NSColor.textColor]
        if highlightsXML {
            // Property lists read best with one element per line, so scroll sideways instead of wrapping.
            scrollView.hasHorizontalScroller = true
            textView.isHorizontallyResizable = true
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.textContainer?.widthTracksTextView = false
            textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        let textView = scrollView.documentView as! NSTextView
        textView.isEditable = isEditable
        if textView.string != text {
            textView.string = text
            context.coordinator.highlight(textView)
            if followsEnd { textView.scrollToEndOfDocument(nil) }
        }
    }

    static let font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeEditor

        init(_ parent: CodeEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            highlight(textView)
        }

        func highlight(_ textView: NSTextView) {
            guard let storage = textView.textStorage else { return }
            let all = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.setAttributes([.font: CodeEditor.font, .foregroundColor: NSColor.textColor], range: all)
            if parent.highlightsXML {
                for (range, color) in XMLHighlighter.colors(in: storage.string) {
                    storage.addAttribute(.foregroundColor, value: color, range: range)
                }
            }
            storage.endEditing()
        }
    }
}

/// Colors the parts of a property list's XML. Later rules paint over earlier ones.
enum XMLHighlighter {
    private struct Rule {
        let regex: NSRegularExpression
        let group: Int
        let color: NSColor
    }

    private static func rule(_ pattern: String, group: Int = 0, _ color: NSColor, options: NSRegularExpression.Options = []) -> Rule {
        Rule(regex: try! NSRegularExpression(pattern: pattern, options: options), group: group, color: color)
    }

    @MainActor private static let rules: [Rule] = [
        rule("<[^>]*>", .secondaryLabelColor),
        rule("<key>([^<]*)</key>", group: 1, .systemBlue),
        rule("<string>([^<]*)</string>", group: 1, .systemRed),
        rule("<(integer|real|date)>([^<]*)</\\1>", group: 2, .systemPurple),
        rule("<(?:true|false)\\s*/>", .systemPurple),
        rule("<\\?.*?\\?>|<!DOCTYPE[^>]*>", .tertiaryLabelColor),
        rule("<!--.*?-->", .systemGreen, options: .dotMatchesLineSeparators),
    ]

    @MainActor static func colors(in text: String) -> [(NSRange, NSColor)] {
        let all = NSRange(location: 0, length: (text as NSString).length)
        return rules.flatMap { rule in
            rule.regex.matches(in: text, range: all).compactMap { match in
                let range = match.range(at: rule.group)
                return range.location == NSNotFound ? nil : (range, rule.color)
            }
        }
    }
}
