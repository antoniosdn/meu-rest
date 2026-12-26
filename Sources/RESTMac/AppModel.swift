import SwiftUI
import RESTCore

enum Selection: Hashable { case request(UUID), history(UUID) }

/// Resposta já preparada para exibição.
struct Shown: Sendable {
    static let limit = 5_000_000
    let response: Response, raw: String, encoding: String, pretty: String?, invalidJSON: Bool, truncated: Bool
    init(_ r: Response) {
        response = r
        guard !r.isBinary else { raw = ""; encoding = ""; pretty = nil; invalidJSON = false; truncated = false; return }
        let (t, e) = r.text
        encoding = e
        let p = JSONText.pretty(t), declared = r.header("Content-Type")?.lowercased().contains("json") == true
        invalidJSON = !t.isEmpty && (p != nil || declared) && !JSONText.isValid(t)
        truncated = t.utf8.count > Self.limit
        raw = truncated ? String(t.prefix(Self.limit)) : t
        pretty = p.map { $0.utf8.count > Self.limit ? String($0.prefix(Self.limit)) : $0 }
    }
}
enum Outcome { case ok(Shown), failed(String) }

@MainActor final class AppModel: ObservableObject {
    @Published var data = AppData() { didSet { if loaded { scheduleSave() } } }
    @Published var selection: Selection? { didSet { if selection != oldValue { openHistory() } } }
    /// Cópia editável de um item do histórico.
    @Published private var draft: RequestItem?
    @Published private(set) var outcomes: [UUID: Outcome] = [:]
    @Published private(set) var running: [UUID: Task<Void, Never>] = [:]
    @Published private(set) var tokenExpiry: Date?
    @Published var showEnvs = false
    private let store: Store, tokens = ProtheusTokens()
    private var loaded = false, saveTask: Task<Void, Never>?, saveFailed = false

    init() {
        // MEUREST_DIR: só para testes, usa outra pasta e outro item do Keychain.
        if let d = ProcessInfo.processInfo.environment["MEUREST_DIR"] {
            store = Store(directory: URL(fileURLWithPath: d), service: "local.meurest.teste")
        } else {
            store = Store(directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Meu REST"), service: "local.meurest")
        }
    }
    func start() async {
        guard !loaded else { return }
        let (d, warning) = store.load()
        data = d
        if data.groups.isEmpty { data.groups = [RequestGroup(name: "Geral")] }
        loaded = true
        if let r = data.groups.first(where: { !$0.requests.isEmpty })?.requests.first { selection = .request(r.id) }
        if let warning { await Dialogs.info("Atenção ao abrir os dados salvos", warning) }
    }

    // MARK: Gravação

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { try? await Task.sleep(for: .milliseconds(600)); if !Task.isCancelled { saveNow() } }
    }
    func saveNow() {
        saveTask?.cancel()
        guard loaded else { return }
        do { try store.save(data); saveFailed = false }
        catch {
            guard !saveFailed else { return }
            saveFailed = true
            Task { await Dialogs.info("Não foi possível salvar", error.localizedDescription) }
        }
    }

    // MARK: Requisição aberta

    private func locate(_ id: UUID) -> (Int, Int)? {
        for (g, grp) in data.groups.enumerated() { if let r = grp.requests.firstIndex(where: { $0.id == id }) { return (g, r) } }
        return nil
    }
    var current: RequestItem? {
        get {
            switch selection {
            case .request(let id): return locate(id).map { data.groups[$0.0].requests[$0.1] }
            case .history: return draft
            case nil: return nil
            }
        }
        set {
            guard let newValue else { return }
            switch selection {
            case .request(let id): if id == newValue.id, let (g, r) = locate(id) { data.groups[g].requests[r] = newValue }
            case .history: draft = newValue
            case nil: break
            }
        }
    }
    /// Chave da resposta e do envio: item do histórico não divide a resposta com a requisição original.
    var slot: UUID? { switch selection { case .request(let i), .history(let i): return i; case nil: return nil } }
    var isDraft: Bool { if case .history = selection { return true }; return false }
    var groupName: String? { if case .request(let id) = selection, let (g, _) = locate(id) { return data.groups[g].name }; return nil }

    private func openHistory() {
        draft = nil
        guard case .history(let id) = selection, var r = data.history.first(where: { $0.id == id })?.request else { return }
        // As senhas não ficam no histórico; vêm da requisição original, se ela ainda existir.
        AppData.fill(&r, data.split().1)
        draft = r
    }

    // MARK: Coleções

    private func add(_ r: RequestItem, to group: UUID? = nil) {
        if data.groups.isEmpty { data.groups = [RequestGroup(name: "Geral")] }
        var g = data.groups.firstIndex { $0.id == group }
        if g == nil, case .request(let id) = selection { g = locate(id)?.0 }
        data.groups[g ?? 0].requests.append(r)
        selection = .request(r.id)
    }
    private func copy(_ r: RequestItem) -> RequestItem {
        var c = r; c.id = UUID()
        for k in [\RequestItem.params, \.headers, \.form] { for i in c[keyPath: k].indices { c[keyPath: k][i].id = UUID() } }
        return c
    }
    func newRequest(in group: UUID? = nil) {
        var r = RequestItem()
        if data.envs.contains(where: { !$0.baseUrl.isEmpty }) { r.url = "{{baseUrl}}/" }
        add(r, to: group)
    }
    func duplicate(_ r: RequestItem) {
        guard let (g, _) = locate(r.id) else { return }
        var c = copy(r); c.name = r.title + " (cópia)"; add(c, to: data.groups[g].id)
    }
    func saveDraft(to group: UUID) { if let draft { add(copy(draft), to: group) } }
    func move(_ r: RequestItem, to group: UUID) {
        guard let (g, i) = locate(r.id), let t = data.groups.firstIndex(where: { $0.id == group }), t != g else { return }
        var d = data; d.groups[g].requests.remove(at: i); d.groups[t].requests.append(r); data = d
    }
    func remove(_ r: RequestItem) async {
        guard await Dialogs.confirm("Excluir “\(r.title)”?", "Não dá para desfazer.", button: "Excluir"), let (g, i) = locate(r.id) else { return }
        if selection == .request(r.id) { selection = nil }
        running[r.id]?.cancel(); outcomes[r.id] = nil
        data.groups[g].requests.remove(at: i)
    }
    func newGroup() async {
        guard let n = await Dialogs.text("Nova coleção", button: "Criar") else { return }
        data.groups.append(RequestGroup(name: n))
    }
    func rename(_ g: RequestGroup) async {
        guard let n = await Dialogs.text("Renomear coleção", initial: g.name, button: "Renomear"), let i = data.groups.firstIndex(where: { $0.id == g.id }) else { return }
        data.groups[i].name = n
    }
    func remove(_ g: RequestGroup) async {
        if !g.requests.isEmpty {
            let n = g.requests.count
            guard await Dialogs.confirm("Excluir a coleção “\(g.name)”?", n == 1 ? "A requisição dela também será excluída. Não dá para desfazer." : "As \(n) requisições dela também serão excluídas. Não dá para desfazer.", button: "Excluir") else { return }
        }
        if case .request(let id) = selection, g.requests.contains(where: { $0.id == id }) { selection = nil }
        data.groups.removeAll { $0.id == g.id }
    }
    func clearHistory() { if isDraft { selection = nil }; data.history = [] }

    // MARK: Ambientes

    var env: Env? { data.envs.first { $0.id == data.activeEnv } }
    func addEnv() -> UUID {
        let e = Env(name: data.envs.isEmpty ? "Desenvolvimento" : "Novo ambiente")
        data.envs.append(e); if data.activeEnv == nil { data.activeEnv = e.id }
        return e.id
    }
    func removeEnv(_ id: UUID) { data.envs.removeAll { $0.id == id }; if data.activeEnv == id { data.activeEnv = data.envs.first?.id } }

    func refreshExpiry() async { if let env { tokenExpiry = await tokens.expiry(env) } else { tokenExpiry = nil } }
    /// Devolve a mensagem de erro, se houver.
    func renewToken() async -> String? {
        guard let env else { return "Escolha um ambiente." }
        defer { Task { await refreshExpiry() } }
        do { _ = try await tokens.token(env, forceNew: true); return nil } catch { return error.localizedDescription }
    }

    // MARK: Envio

    func send() {
        guard !showEnvs, let slot, running[slot] == nil, let r = current else { return }
        let env = env, tokens = tokens
        running[slot] = Task {
            let start = Date(); var status: Int?, ms = 0
            do {
                let shown = try await Task.detached { [task = Task { try await Runner.run(r, env: env, tokens: tokens) }] in
                    Shown(try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() })
                }.cancellable()
                status = shown.response.status; ms = shown.response.ms
                outcomes[slot] = .ok(shown)
            } catch is CancellationError { running[slot] = nil; return }
            catch { ms = Int(Date().timeIntervalSince(start) * 1000); outcomes[slot] = .failed(error.localizedDescription) }
            running[slot] = nil
            var clean = r, none: [String: String] = [:]; AppData.strip(&clean, &none)
            // O histórico aberto precisa continuar na lista.
            var h = [HistoryEntry(request: clean, status: status, ms: ms)] + data.history
            if h.count > 50 { h = h.enumerated().filter { $0.offset < 50 || selection == .history($0.element.id) }.map(\.element) }
            data.history = h
            if r.auth == .protheus { await refreshExpiry() }
        }
    }
    func cancel() { if let slot { running[slot]?.cancel() } }

    // MARK: cURL

    func pasteCurl() async {
        guard let t = NSPasteboard.general.string(forType: .string), t.contains("curl") else {
            return await Dialogs.info("Não há um cURL copiado", "Copie um comando que comece com “curl” e use Colar cURL de novo.")
        }
        await importCurl(t, replacing: false)
    }
    func importCurl(_ text: String, replacing: Bool) async {
        do {
            var (r, warn) = try Curl.parse(text)
            // Troca o endereço do ambiente atual por {{baseUrl}}.
            if let b = env?.baseUrl, !b.isEmpty, !b.contains("{{") {
                let base = b.hasSuffix("/") ? String(b.dropLast()) : b
                if r.url == base || r.url.hasPrefix(base + "/") { r.url = "{{baseUrl}}" + r.url.dropFirst(base.count) }
            }
            if replacing, let c = current { r.id = c.id; r.name = c.name; current = r } else { add(r) }
            if !warn.isEmpty { await Dialogs.info("cURL importado, com observações", warn.joined(separator: "\n")) }
        } catch { await Dialogs.info("Não foi possível ler o cURL", error.localizedDescription) }
    }
    func copyCurl(hideSecrets: Bool) async {
        guard let r = current else { return }
        do {
            let t = env == nil ? nil : await tokens.cached(env!)
            let s = try Curl.write(r, env: env, token: t, hideSecrets: hideSecrets)
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
        } catch { await Dialogs.info("Não foi possível copiar", error.localizedDescription) }
    }
}

extension Task where Failure == Error {
    /// Espera o resultado repassando o cancelamento de quem espera.
    func cancellable() async throws -> Success { try await withTaskCancellationHandler { try await value } onCancel: { cancel() } }
}
