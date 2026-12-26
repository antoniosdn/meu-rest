import SwiftUI
import RESTCore

// Aspas e traços "inteligentes" quebram JSON; desligados só neste app.
for k in ["NSAutomaticQuoteSubstitutionEnabled", "NSAutomaticDashSubstitutionEnabled", "NSAutomaticTextReplacementEnabled", "NSAutomaticSpellingCorrectionEnabled"] {
    UserDefaults.standard.set(false, forKey: k)
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) { model.saveNow() }
}

struct EnvCommands: Commands {
    @ObservedObject var model: AppModel
    var body: some Commands {
        CommandMenu("Ambiente") {
            ForEach(Array(model.data.envs.prefix(9).enumerated()), id: \.element.id) { i, e in
                Toggle(e.name, isOn: Binding(get: { model.data.activeEnv == e.id }, set: { _ in model.data.activeEnv = e.id }))
                    .keyboardShortcut(KeyEquivalent(Character(String(i + 1))))
            }
            Divider()
            Button("Editar ambientes…") { model.showEnvs = true }.keyboardShortcut("e", modifiers: [.command, .option])
        }
    }
}

struct RESTMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        Window("Meu REST", id: "principal") { MainView(model: delegate.model).frame(minWidth: 860, minHeight: 560) }
            .defaultSize(width: 1180, height: 780)
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button("Nova requisição") { delegate.model.newRequest() }.keyboardShortcut("n")
                    Button("Nova coleção…") { Task { await delegate.model.newGroup() } }.keyboardShortcut("n", modifiers: [.command, .shift])
                    Button("Colar cURL") { Task { await delegate.model.pasteCurl() } }.keyboardShortcut("v", modifiers: [.command, .shift])
                }
                TextEditingCommands()
                CommandMenu("Requisição") {
                    Button("Enviar") { delegate.model.send() }.keyboardShortcut(.return)
                    Button("Cancelar envio") { delegate.model.cancel() }.keyboardShortcut(".")
                    Divider()
                    Button("Copiar como cURL") { Task { await delegate.model.copyCurl(hideSecrets: false) } }.keyboardShortcut("c", modifiers: [.command, .shift])
                    Button("Copiar cURL sem credenciais") { Task { await delegate.model.copyCurl(hideSecrets: true) } }
                }
                EnvCommands(model: delegate.model)
            }
    }
}
RESTMacApp.main()
