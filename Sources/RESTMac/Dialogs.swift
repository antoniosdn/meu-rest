import AppKit

@MainActor enum Dialogs {
    private static func run(_ alert: NSAlert, focus: NSView? = nil) async -> NSApplication.ModalResponse {
        if let focus { alert.layout(); alert.window.initialFirstResponder = focus }
        if let w = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), w.attachedSheet == nil {
            return await alert.beginSheetModal(for: w)
        }
        return alert.runModal()
    }
    static func info(_ title: String, _ detail: String) async {
        let a = NSAlert(); a.messageText = title; a.informativeText = detail
        _ = await run(a)
    }
    static func confirm(_ title: String, _ detail: String, button: String) async -> Bool {
        let a = NSAlert(); a.alertStyle = .warning; a.messageText = title; a.informativeText = detail
        a.addButton(withTitle: button).hasDestructiveAction = true
        a.addButton(withTitle: "Cancelar").keyEquivalent = "\u{1b}"
        return await run(a) == .alertFirstButtonReturn
    }
    static func text(_ title: String, initial: String = "", button: String) async -> String? {
        let a = NSAlert(); a.messageText = title
        a.addButton(withTitle: button)
        a.addButton(withTitle: "Cancelar").keyEquivalent = "\u{1b}"
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24)); f.stringValue = initial
        a.accessoryView = f
        guard await run(a, focus: f) == .alertFirstButtonReturn else { return nil }
        let v = f.stringValue.trimmingCharacters(in: .whitespaces)
        return v.isEmpty ? nil : v
    }
}
