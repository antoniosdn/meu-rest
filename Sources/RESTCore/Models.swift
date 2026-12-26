import Foundation

public struct RESTError: LocalizedError {
    public let message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

public struct Pair: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var on = true
    public var key = ""
    public var value = ""
    /// Só em variáveis de ambiente: o valor fica no Keychain.
    public var secret = false
    public init(_ key: String = "", _ value: String = "", secret: Bool = false) { self.key = key; self.value = value; self.secret = secret }
}

public enum AuthKind: String, Codable, CaseIterable, Sendable { case none, basic, bearer, protheus }
public enum BodyKind: String, Codable, CaseIterable, Sendable { case none, json, text, form }

public struct RequestItem: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name = ""
    public var method = "GET"
    public var url = ""
    public var params: [Pair] = []
    public var headers: [Pair] = []
    public var auth = AuthKind.none
    public var user = ""
    /// Senha do Basic ou token do Bearer. Nunca vai para o arquivo de dados.
    public var secret = ""
    public var bodyKind = BodyKind.none
    public var body = ""
    public var form: [Pair] = []
    public init() {}
    public static let methods = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]
    public var title: String {
        if !name.isEmpty { return name }
        let u = url.components(separatedBy: "?")[0]
        return u.isEmpty ? "Nova requisição" : u.split(separator: "/").suffix(2).joined(separator: "/")
    }
}

public struct RequestGroup: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var requests: [RequestItem] = []
    public init(name: String) { self.name = name }
}

public struct Env: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var baseUrl = ""
    public var user = ""
    /// Fica no Keychain.
    public var password = ""
    public var allowInvalidCert = false
    public var vars: [Pair] = []
    public init(name: String) { self.name = name }

    /// Valores disponíveis em {{nome}}. Variáveis criadas pelo usuário têm preferência.
    public var values: [String: String] {
        var d = ["baseUrl": baseUrl, "usuario": user, "senha": password]
        for v in vars where v.on && !v.key.isEmpty { d[v.key] = v.value }
        return d
    }
    public var withoutSecrets: Env {
        var e = self
        e.password = "<senha>"
        for i in e.vars.indices where e.vars[i].secret { e.vars[i].value = "<\(e.vars[i].key)>" }
        return e
    }
}

public struct HistoryEntry: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var date = Date()
    public var request: RequestItem
    public var status: Int?
    public var ms: Int
    public init(request: RequestItem, status: Int?, ms: Int) { self.request = request; self.status = status; self.ms = ms }
}
