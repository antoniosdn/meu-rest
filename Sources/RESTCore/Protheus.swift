import Foundation

/// Token OAuth2 do REST do Protheus: pede, guarda em memória e renova sozinho.
public actor ProtheusTokens {
    struct Key: Hashable { let base, user, password: String }
    struct Token { let access: String; let refresh: String?; let expires: Date }
    private var tokens: [Key: Token] = [:]
    public init() {}

    private func key(_ e: Env) throws -> Key {
        var missing = Set<String>(); let v = e.values
        var base = Builder.resolve(e.baseUrl, v, missing: &missing).trimmingCharacters(in: .whitespaces)
        while base.hasSuffix("/") { base.removeLast() }
        let k = Key(base: base, user: e.user, password: e.password)
        guard missing.isEmpty, !k.base.isEmpty, !k.user.isEmpty, !k.password.isEmpty else {
            throw RESTError("Para o token do Protheus, preencha URL base, usuário e senha no ambiente “\(e.name)”.")
        }
        return k
    }
    public func expiry(_ e: Env) -> Date? { (try? key(e)).flatMap { tokens[$0]?.expires } }
    /// Token em memória, sem pedir outro ao servidor.
    public func cached(_ e: Env) -> String? { (try? key(e)).flatMap { tokens[$0] }.flatMap { $0.expires > Date() ? $0.access : nil } }

    /// Devolve o token e se ele acabou de ser emitido.
    public func token(_ e: Env, forceNew: Bool = false) async throws -> (String, fresh: Bool) {
        let k = try key(e)
        if !forceNew, let t = tokens[k] {
            if t.expires.timeIntervalSinceNow > 60 { return (t.access, false) }
            if let r = t.refresh, let n = try? await ask(k, e, refresh: r) { tokens[k] = n; return (n.access, true) }
            try Task.checkCancellation()
        }
        tokens[k] = nil
        let n = try await ask(k, e, refresh: nil)
        tokens[k] = n
        return (n.access, true)
    }

    private func ask(_ k: Key, _ e: Env, refresh: String?) async throws -> Token {
        // Usuário e senha vão nos headers (como no fonte padrão RHNP05b), não na URL, para não aparecerem em log.
        var path = k.base + "/api/oauth2/v1/token?grant_type=" + (refresh == nil ? "password" : "refresh_token")
        var headers = [("Accept", "application/json"), ("Content-Type", "application/json; charset=UTF-8")]
        if let refresh { path += "&refresh_token=" + Builder.encode(refresh, form: true) }
        else { headers += [("grant_type", "password"), ("username", k.user), ("password", k.password)] }
        let r: Response
        do {
            r = try await HTTP.send(Prepared(method: "POST", url: try Builder.url(path), headers: headers, body: nil),
                                    allowInvalidCert: e.allowInvalidCert, followRedirects: false, timeout: 60)
        } catch let x as RESTError { throw RESTError("Não foi possível obter o token. \(x.message)") }
        let j = (try? JSONSerialization.jsonObject(with: Data(r.text.0.utf8))) as? [String: Any]
        guard (200..<300).contains(r.status), let a = j?["access_token"] as? String, !a.isEmpty else {
            let m = (j?["message"] ?? j?["detailedMessage"] ?? j?["errorMessage"]) as? String
            let hint = r.status == 401 || r.status == 403 ? "Confira o usuário e a senha do ambiente." : r.status == 404 ? "Confira a URL base: ela normalmente termina em /rest." : ""
            throw RESTError("O Protheus não emitiu o token (HTTP \(r.status)). " + [m, hint].compactMap { $0 }.joined(separator: " "))
        }
        let s = (j?["expires_in"] as? NSNumber)?.doubleValue ?? (j?["expires_in"] as? String).flatMap(Double.init) ?? 3600
        return Token(access: a, refresh: j?["refresh_token"] as? String, expires: Date().addingTimeInterval(s))
    }
}

public enum Runner {
    /// Envia a requisição. Se o token guardado for recusado (401), pede outro e tenta mais uma vez.
    public static func run(_ r: RequestItem, env: Env?, tokens: ProtheusTokens) async throws -> Response {
        let insecure = env?.allowInvalidCert ?? false
        guard r.auth == .protheus else { return try await HTTP.send(Builder.prepare(r, env: env), allowInvalidCert: insecure) }
        guard let env else { throw RESTError("Escolha um ambiente para usar o token do Protheus.") }
        // Valida e confere o destino antes de pedir o token.
        let target = try Builder.prepare(r, env: env, token: "x").url
        var none = Set<String>()
        let base = try Builder.url(Builder.resolve(env.baseUrl, env.values, missing: &none).isEmpty ? "" : Builder.resolve(env.baseUrl, env.values, missing: &none))
        guard target.host?.lowercased() == base.host?.lowercased() else {
            throw RESTError("O token do ambiente “\(env.name)” é de \(base.host ?? ""), mas a requisição vai para \(target.host ?? ""). Troque o ambiente ou a autenticação.")
        }
        let (t, fresh) = try await tokens.token(env)
        let resp = try await HTTP.send(Builder.prepare(r, env: env, token: t), allowInvalidCert: insecure)
        guard resp.status == 401, !fresh else { return resp }
        let (n, _) = try await tokens.token(env, forceNew: true)
        return try await HTTP.send(Builder.prepare(r, env: env, token: n), allowInvalidCert: insecure)
    }
}
