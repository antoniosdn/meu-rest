import SwiftUI
import RESTCore

@MainActor final class CodeHandle {
    weak var view: NSTextView?
    func find() {
        guard let view else { return }
        view.window?.makeFirstResponder(view)
        let i = NSMenuItem(); i.tag = NSTextFinder.Action.showFindInterface.rawValue
        view.performTextFinderAction(i)
    }
}

/// Texto monoespaçado com cores de JSON e busca (⌘F).
struct CodeView: NSViewRepresentable {
    var text: String
    var json = true
    var handle: CodeHandle?
    /// Nulo: só leitura.
    var onChange: ((String) -> Void)?

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeView
        init(_ p: CodeView) { parent = p }
        func textDidChange(_ n: Notification) {
            guard let v = n.object as? NSTextView else { return }
            parent.onChange?(v.string); CodeView.color(v, parent.json)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let s = NSTextView.scrollableTextView(), v = s.documentView as! NSTextView
        v.delegate = context.coordinator
        v.isEditable = onChange != nil; v.isSelectable = true; v.allowsUndo = true; v.isRichText = false
        v.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        v.textContainerInset = NSSize(width: 6, height: 8)
        v.usesFindBar = true; v.isIncrementalSearchingEnabled = true
        v.isAutomaticQuoteSubstitutionEnabled = false; v.isAutomaticDashSubstitutionEnabled = false
        v.isAutomaticTextReplacementEnabled = false; v.isAutomaticSpellingCorrectionEnabled = false
        v.isContinuousSpellCheckingEnabled = false; v.isGrammarCheckingEnabled = false; v.isAutomaticLinkDetectionEnabled = false
        v.setAccessibilityLabel(onChange == nil ? "Resposta" : "Body")
        set(v)
        return s
    }
    func updateNSView(_ s: NSScrollView, context: Context) {
        let old = context.coordinator.parent
        context.coordinator.parent = self
        let v = s.documentView as! NSTextView
        handle?.view = v
        // Durante a composição de acento o texto da tela ainda não é o definitivo.
        guard !v.hasMarkedText() else { return }
        if v.string != text { set(v); v.undoManager?.removeAllActions(withTarget: v.textStorage as Any) }
        else if old.json != json { Self.color(v, json) }
    }
    private func set(_ v: NSTextView) {
        v.string = text
        v.setSelectedRange(NSRange(location: 0, length: 0)); v.scrollToBeginningOfDocument(nil)
        Self.color(v, json)
    }
    static func color(_ v: NSTextView, _ json: Bool) {
        guard let st = v.textStorage, !v.hasMarkedText() else { return }
        let all = NSRange(location: 0, length: st.length)
        st.beginEditing()
        st.setAttributes([.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor.labelColor], range: all)
        // Acima disso colorir trava a tela; o texto aparece sem cor.
        if json, st.length < 600_000 {
            for (r, k) in JSONText.spans(st.string) where NSMaxRange(r) <= all.length {
                let c: NSColor = switch k { case .key: .systemBlue; case .string: .systemGreen; case .number: .systemOrange; case .word: .systemPurple }
                st.addAttribute(.foregroundColor, value: c, range: r)
            }
        }
        st.endEditing()
        v.typingAttributes = [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor.labelColor]
    }
}
