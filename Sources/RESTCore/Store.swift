import Foundation
import Security

public struct AppData: Codable, Sendable {
    public var groups: [RequestGroup] = []
    public var envs: [Env] = []
    public var activeEnv: UUID?
    public var history: [HistoryEntry] = []
    public init() {}

    static let sensitive: Set<String> = ["authorization", "proxy-authorization", "cookie", "x-api-key", "api-key", "apikey", "x-auth-token", "password"]

    /// Separa os segredos: devolve os dados sem eles e o dicionário que vai para o Keychain.
    public func split() -> (AppData, [String: String]) {
        var d = self, s: [String: String] = [:]
        for g in d.groups.indices { for r in d.groups[g].requests.indices { Self.strip(&d.groups[g].requests[r], &s) } }
        for h in d.history.indices { var lixo: [String: String] = [:]; Self.strip(&d.history[h].request, &lixo) }
        for e in d.envs.indices {
            Self.move(&d.envs[e].password, d.envs[e].id, &s)
            for v in d.envs[e].vars.indices where d.envs[e].vars[v].secret { Self.move(&d.envs[e].vars[v].value, d.envs[e].vars[v].id, &s) }
        }
        return (d, s)
    }
    public mutating func fill(_ s: [String: String]) {
        for g in groups.indices { for r in groups[g].requests.indices { Self.fill(&groups[g].requests[r], s) } }
        for e in envs.indices {
            envs[e].password = s[envs[e].id.uuidString] ?? ""
            for v in envs[e].vars.indices where envs[e].vars[v].secret { envs[e].vars[v].value = s[envs[e].vars[v].id.uuidString] ?? "" }
        }
    }
    public static func strip(_ r: inout RequestItem, _ s: inout [String: String]) {
        move(&r.secret, r.id, &s)
        for h in r.headers.indices where sensitive.contains(r.headers[h].key.lowercased()) { move(&r.headers[h].value, r.headers[h].id, &s) }
    }
    public static func fill(_ r: inout RequestItem, _ s: [String: String]) {
        if let v = s[r.id.uuidString] { r.secret = v }
        for h in r.headers.indices { if let v = s[r.headers[h].id.uuidString] { r.headers[h].value = v } }
    }
    private static func move(_ v: inout String, _ id: UUID, _ s: inout [String: String]) {
        if !v.isEmpty { s[id.uuidString] = v; v = "" }
    }
}

/// Todos os segredos ficam num único item do Keychain, para o macOS pedir autorização uma vez só.
public final class Vault {
    private let service: String
    /// Falso quando o Keychain negou a leitura: gravar nesse estado apagaria o que está salvo.
    public private(set) var readable = false
    private var last: [String: String] = [:]
    public init(service: String) { self.service = service }
    private var query: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "segredos"] }

    public func load() throws -> [String: String] {
        var q = query; q[kSecReturnData] = true
        var out: CFTypeRef?
        let st = SecItemCopyMatching(q as CFDictionary, &out)
        if st == errSecItemNotFound { readable = true; return [:] }
        guard st == errSecSuccess, let d = out as? Data, let s = try? JSONDecoder().decode([String: String].self, from: d) else {
            throw RESTError("O Keychain não liberou as senhas salvas (\(SecCopyErrorMessageString(st, nil) as String? ?? "\(st)")). Elas continuam guardadas: feche o app, abra de novo e autorize o acesso.")
        }
        readable = true; last = s
        return s
    }
    public func save(_ s: [String: String]) throws {
        guard s != last else { return }
        guard readable else { throw RESTError("As senhas não foram salvas porque o acesso ao Keychain não foi autorizado. Feche o app, abra de novo e autorize.") }
        let data = try JSONEncoder().encode(s)
        var st = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if st == errSecItemNotFound {
            var q = query; q[kSecValueData] = data; q[kSecAttrLabel] = "Meu REST"
            st = SecItemAdd(q as CFDictionary, nil)
        }
        guard st == errSecSuccess else { throw RESTError("Não foi possível salvar as senhas no Keychain: \(SecCopyErrorMessageString(st, nil) as String? ?? "\(st)")") }
        last = s
    }
}

public final class Store {
    let file: URL, vault: Vault
    /// Falso quando o arquivo existente não pôde ser lido nem preservado.
    private var writable = true
    public init(directory: URL, service: String) {
        file = directory.appendingPathComponent("dados.json"); vault = Vault(service: service)
    }
    /// Devolve os dados e, se algo falhou, um aviso para mostrar.
    public func load() -> (AppData, String?) {
        var data = AppData(), warnings: [String] = []
        if FileManager.default.fileExists(atPath: file.path) {
            do { data = try JSONDecoder().decode(AppData.self, from: Data(contentsOf: file)) }
            catch {
                let copy = file.deletingLastPathComponent().appendingPathComponent("dados-ilegivel-\(Int(Date().timeIntervalSince1970)).json")
                do { try FileManager.default.copyItem(at: file, to: copy); warnings.append("O arquivo de requisições não pôde ser lido. Uma cópia ficou em \(copy.path).") }
                catch { writable = false; warnings.append("O arquivo de requisições não pôde ser lido, e nada será salvo para não apagá-lo: \(file.path)") }
            }
        }
        do { data.fill(try vault.load()) } catch { warnings.append(error.localizedDescription) }
        return (data, warnings.isEmpty ? nil : warnings.joined(separator: "\n\n"))
    }
    public func save(_ d: AppData) throws {
        guard writable else { return }
        let (clean, secrets) = d.split()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(clean).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        // Sem acesso ao Keychain e sem senha digitada não há o que gravar.
        if vault.readable || !secrets.isEmpty { try vault.save(secrets) }
    }
}
