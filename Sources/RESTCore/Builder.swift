import Foundation

public struct Prepared: Sendable {
    public var method: String
    public var url: URL
    public var headers: [(String, String)]
    public var body: Data?
}

public enum Builder {
    private static let pattern = try! NSRegularExpression(pattern: #"\{\{\s*([\p{L}\w.\-]+)\s*\}\}"#)

    /// Troca {{nome}} pelos valores do ambiente. Os nomes que faltam vão para `missing`.
    public static func resolve(_ text: String, _ vars: [String: String], missing: inout Set<String>, isURL: Bool = false, depth: Int = 0) -> String {
        guard text.contains("{{") else { return text }
        let ns = text as NSString
        var out = "", pos = 0
        for m in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: pos, length: m.range.location - pos))
            pos = m.range.location + m.range.length
            let name = ns.substring(with: m.range(at: 1))
            guard var v = vars[name], !(v.isEmpty && ["baseUrl", "usuario", "senha"].contains(name)) else { missing.insert(name); continue }
            if depth < 5 { v = resolve(v, vars, missing: &missing, isURL: isURL, depth: depth + 1) }
            // {{baseUrl}}/caminho não deve virar // quando a base já termina em barra.
            if isURL, v.hasSuffix("/"), pos < ns.length, ns.character(at: pos) == 47 { v.removeLast() }
            out += v
        }
        return out + ns.substring(from: pos)
    }

    private static let queryOK: CharacterSet = {
        var c = CharacterSet(charactersIn: "a"..."z"); c.insert(charactersIn: "A"..."Z"); c.insert(charactersIn: "0"..."9")
        c.insert(charactersIn: "-._~$,:/'()*!@"); return c
    }()
    private static let formOK: CharacterSet = {
        var c = CharacterSet(charactersIn: "a"..."z"); c.insert(charactersIn: "A"..."Z"); c.insert(charactersIn: "0"..."9")
        c.insert(charactersIn: "-._~"); return c
    }()
    static func encode(_ s: String, form: Bool = false) -> String { s.addingPercentEncoding(withAllowedCharacters: form ? formOK : queryOK) ?? s }

    public static func url(_ raw: String) throws -> URL {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { throw RESTError("Informe a URL.") }
        if !s.contains("://") { s = "http://" + s }
        guard let u = URL(string: s), let scheme = u.scheme?.lowercased(), ["http", "https"].contains(scheme), u.host?.isEmpty == false
        else { throw RESTError("URL inválida: \(s)") }
        return u
    }

    /// `token` é o valor do Bearer quando a autenticação é o token do Protheus.
    public static func prepare(_ r: RequestItem, env: Env?, token: String? = nil) throws -> Prepared {
        let vars = env?.values ?? [:]
        var missing = Set<String>()
        func f(_ s: String) -> String { resolve(s, vars, missing: &missing) }

        var address = resolve(r.url, vars, missing: &missing, isURL: true)
        let query = r.params.filter { $0.on && !$0.key.isEmpty }.map { encode(f($0.key)) + "=" + encode(f($0.value)) }.joined(separator: "&")
        if !query.isEmpty {
            var fragment = ""
            if let i = address.firstIndex(of: "#") { fragment = String(address[i...]); address = String(address[..<i]) }
            address += (address.contains("?") ? (address.hasSuffix("?") || address.hasSuffix("&") ? "" : "&") : "?") + query + fragment
        }
        var headers = r.headers.filter { $0.on && !$0.key.isEmpty }.map { (f($0.key).trimmingCharacters(in: .whitespaces), f($0.value)) }
        func has(_ n: String) -> Bool { headers.contains { $0.0.lowercased() == n } }

        switch r.auth {
        case .none: break
        case .basic: headers.append(("Authorization", "Basic " + Data("\(f(r.user)):\(f(r.secret))".utf8).base64EncodedString()))
        case .bearer: headers.append(("Authorization", "Bearer " + f(r.secret)))
        case .protheus: if let token { headers.append(("Authorization", "Bearer " + token)) }
        }
        if headers.filter({ $0.0.lowercased() == "authorization" }).count > 1 {
            throw RESTError("Há um header Authorization digitado e também uma autenticação escolhida. Deixe só um dos dois.")
        }

        var body: Data?
        switch r.bodyKind {
        case .none: break
        case .json:
            body = Data(f(r.body).utf8)
            if !has("content-type") { headers.append(("Content-Type", "application/json; charset=utf-8")) }
        case .text:
            body = Data(f(r.body).utf8)
            if !has("content-type") { headers.append(("Content-Type", "text/plain; charset=utf-8")) }
        case .form:
            body = Data(r.form.filter { $0.on && !$0.key.isEmpty }.map { encode(f($0.key), form: true) + "=" + encode(f($0.value), form: true) }.joined(separator: "&").utf8)
            if !has("content-type") { headers.append(("Content-Type", "application/x-www-form-urlencoded")) }
        }
        if body?.isEmpty == true { body = nil }
        guard missing.isEmpty else {
            let names = missing.sorted().map { "{{\($0)}}" }.joined(separator: ", ")
            throw RESTError(env == nil ? "Escolha um ambiente: a requisição usa \(names)." : "Sem valor no ambiente “\(env!.name)”: \(names).")
        }
        return Prepared(method: r.method, url: try url(address), headers: headers, body: body)
    }
}
