import Foundation

public enum Curl {
    // MARK: Ler

    static func tokens(_ s: String) throws -> [String] {
        let c = Array(s.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars)
        var out: [String] = [], cur = String.UnicodeScalarView(), open = false, i = 0
        func isSpace(_ u: Unicode.Scalar) -> Bool { u == " " || u == "\n" || u == "\t" }
        while i < c.count {
            let u = c[i]
            if isSpace(u) { if open { out.append(String(cur)); cur = .init(); open = false }; i += 1 }
            else if u == "\\" {
                i += 1
                guard i < c.count else { break }
                if c[i] == "\n" { i += 1; continue }
                // Colado num campo de uma linha, "\ + quebra" chega como "\ + espaço".
                if !open, isSpace(c[i]) { i += 1; continue }
                cur.append(c[i]); open = true; i += 1
            } else if u == "'" {
                open = true; i += 1
                while i < c.count, c[i] != "'" { cur.append(c[i]); i += 1 }
                guard i < c.count else { throw RESTError("O cURL tem aspas sem fechar.") }
                i += 1
            } else if u == "\"" {
                open = true; i += 1
                while i < c.count, c[i] != "\"" {
                    if c[i] == "\\", i + 1 < c.count {
                        let n = c[i + 1]
                        if n == "\n" { i += 2; continue }
                        if "\"\\$`".unicodeScalars.contains(n) { cur.append(n); i += 2; continue }
                    }
                    cur.append(c[i]); i += 1
                }
                guard i < c.count else { throw RESTError("O cURL tem aspas sem fechar.") }
                i += 1
            } else if u == "$", i + 1 < c.count, c[i + 1] == "'" {
                // Formato $'...' do "Copiar como cURL" do navegador.
                open = true; i += 2
                var units: [UInt16] = []
                func flush() { if !units.isEmpty { cur.append(contentsOf: String(decoding: units, as: UTF16.self).unicodeScalars); units = [] } }
                while i < c.count, c[i] != "'" {
                    guard c[i] == "\\", i + 1 < c.count else { flush(); cur.append(c[i]); i += 1; continue }
                    let n = c[i + 1]; i += 2
                    if n == "u" || n == "x" {
                        var h = ""
                        while h.count < (n == "u" ? 4 : 2), i < c.count, c[i].properties.isASCIIHexDigit { h.unicodeScalars.append(c[i]); i += 1 }
                        units.append(UInt16(h, radix: 16) ?? 0xFFFD); continue
                    }
                    flush()
                    switch n { case "n": cur.append("\n"); case "t": cur.append("\t"); case "r": cur.append("\r"); default: cur.append(n) }
                }
                flush()
                guard i < c.count else { throw RESTError("O cURL tem aspas sem fechar.") }
                i += 1
            } else { cur.append(u); open = true; i += 1 }
        }
        if open { out.append(String(cur)) }
        return out
    }

    /// Devolve a requisição e avisos sobre o que não foi aproveitado.
    public static func parse(_ text: String) throws -> (RequestItem, [String]) {
        var t = try tokens(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if t.first == "$" { t.removeFirst() }
        guard let f = t.first, f == "curl" || f.hasSuffix("/curl") || f == "curl.exe" else { throw RESTError("O texto não começa com “curl”.") }
        t.removeFirst()
        var r = RequestItem(), method: String?, data: [String] = [], asQuery = false, json = false, warn: [String] = []
        let shortArg = Set("XHduAebFomwxTKcrEUtyYzCDQP"), longArg: Set<String> = [
            "request", "header", "data", "data-raw", "data-binary", "data-ascii", "data-urlencode", "json", "user", "user-agent", "referer", "cookie", "url",
            "form", "form-string", "output", "max-time", "connect-timeout", "write-out", "proxy", "cert", "key", "cacert", "capath", "resolve", "retry", "retry-delay",
            "upload-file", "config", "cookie-jar", "range", "proxy-user", "oauth2-bearer", "ciphers", "max-redirs", "interface", "noproxy", "dump-header", "cert-type", "key-type", "limit-rate"]
        let alias: [String: String] = ["X": "request", "H": "header", "d": "data", "u": "user", "A": "user-agent", "e": "referer", "b": "cookie", "F": "form", "G": "get", "I": "head", "k": "insecure", "T": "upload-file"]

        func apply(_ name: String, _ v: String) {
            switch name {
            case "request": method = v.uppercased()
            case "url": r.url = v
            case "header":
                guard let i = v.firstIndex(of: ":") else { return }
                r.headers.append(Pair(String(v[..<i]).trimmingCharacters(in: .whitespaces), String(v[v.index(after: i)...]).trimmingCharacters(in: .whitespaces)))
            case "data", "data-ascii", "data-binary", "json":
                if v.hasPrefix("@") { warn.append("O body vem do arquivo \(v.dropFirst()); cole o conteúdo na aba Body.") } else { data.append(v) }
                if name == "json" { json = true }
            case "data-raw": data.append(v)
            case "data-urlencode":
                let p = v.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                data.append(p.count == 2 ? (p[0].isEmpty ? "" : p[0] + "=") + Builder.encode(p[1], form: true) : Builder.encode(v, form: true))
            case "user":
                let p = v.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                r.auth = .basic; r.user = p.first ?? ""; r.secret = p.count > 1 ? p[1] : ""
            case "oauth2-bearer": r.auth = .bearer; r.secret = v
            case "user-agent": r.headers.append(Pair("User-Agent", v))
            case "referer": r.headers.append(Pair("Referer", v))
            case "cookie":
                if v.contains("=") { r.headers.append(Pair("Cookie", v)) } else { warn.append("Os cookies vêm do arquivo \(v) e não foram importados.") }
            case "get": asQuery = true
            case "head": method = method ?? "HEAD"
            case "insecure": warn.append("O comando usa -k. Para aceitar certificado inválido, marque a opção no ambiente.")
            case "form", "form-string", "upload-file": warn.append("Envio de arquivo/multipart ainda não é suportado: \(v)")
            default: break
            }
        }
        var i = 0
        while i < t.count {
            let a = t[i]; i += 1
            if a.hasPrefix("--"), a.count > 2 {
                let n = String(a.dropFirst(2))
                if longArg.contains(n) { if i < t.count { apply(n, t[i]); i += 1 } } else { apply(n, "") }
            } else if a.hasPrefix("-"), a.count > 1 {
                var rest = Substring(a.dropFirst())
                while let ch = rest.popFirst() {
                    let n = alias[String(ch)] ?? ""
                    guard shortArg.contains(ch) else { apply(n, ""); continue }
                    if !rest.isEmpty { apply(n, String(rest)) } else if i < t.count { apply(n, t[i]); i += 1 }
                    break
                }
            } else if r.url.isEmpty { r.url = a }
        }
        guard !r.url.isEmpty else { throw RESTError("O cURL não tem URL.") }

        if let q = r.url.firstIndex(of: "?") {
            r.params = pairs(String(r.url[r.url.index(after: q)...])); r.url = String(r.url[..<q])
        }
        if asQuery { r.params += data.flatMap(pairs); data = [] }
        r.method = method ?? (data.isEmpty ? "GET" : "POST")
        if !RequestItem.methods.contains(r.method) { warn.append("Método \(r.method) não suportado; ficou POST."); r.method = "POST" }

        // Authorization vira a autenticação do app: assim o segredo vai para o Keychain.
        if r.auth == .none, let i = r.headers.firstIndex(where: { $0.key.lowercased() == "authorization" }) {
            let v = r.headers[i].value, low = v.lowercased()
            if low.hasPrefix("bearer ") { r.auth = .bearer; r.secret = v.dropFirst(7).trimmingCharacters(in: .whitespaces); r.headers.remove(at: i) }
            else if low.hasPrefix("basic "), let d = Data(base64Encoded: v.dropFirst(6).trimmingCharacters(in: .whitespaces)), let s = String(data: d, encoding: .utf8), let c = s.firstIndex(of: ":") {
                r.auth = .basic; r.user = String(s[..<c]); r.secret = String(s[s.index(after: c)...]); r.headers.remove(at: i)
            }
        }
        if !data.isEmpty {
            let ct = r.headers.first { $0.key.lowercased() == "content-type" }?.value.lowercased()
            let first = data[0].trimmingCharacters(in: .whitespacesAndNewlines).first
            if json || ct?.contains("json") == true || (ct == nil && (first == "{" || first == "[")) {
                r.bodyKind = .json; r.body = JSONText.pretty(data.joined(separator: json ? "" : "&")) ?? data.joined(separator: json ? "" : "&")
            } else if ct == nil || ct!.contains("x-www-form-urlencoded") {
                r.bodyKind = .form; r.form = pairs(data.joined(separator: "&"))
            } else { r.bodyKind = .text; r.body = data.joined(separator: "&") }
        }
        return (r, warn)
    }

    static func pairs(_ q: String) -> [Pair] {
        q.split(separator: "&").map {
            let p = $0.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String($0) }
            return Pair(p[0], p.count > 1 ? p[1] : "")
        }
    }

    // MARK: Escrever

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }

    /// Com `hideSecrets`, senhas e tokens saem como <senha> e <token>.
    public static func write(_ r: RequestItem, env: Env?, token: String?, hideSecrets: Bool) throws -> String {
        var r = r
        if hideSecrets {
            if !r.secret.isEmpty { r.secret = r.auth == .basic ? "<senha>" : "<token>" }
            for i in r.headers.indices where AppData.sensitive.contains(r.headers[i].key.lowercased()) { r.headers[i].value = "<oculto>" }
        }
        let e = hideSecrets ? env?.withoutSecrets : env
        var p = try Builder.prepare(r, env: e, token: hideSecrets ? "<token>" : token ?? "<token>")
        var lines = ["curl -X \(p.method) \(quote(p.url.absoluteString))"]
        if p.method == "HEAD" { lines[0] = "curl -I \(quote(p.url.absoluteString))" }
        if env?.allowInvalidCert == true { lines.append("-k") }
        if r.auth == .basic {
            var m = Set<String>(); let v = e?.values ?? [:]
            p.headers.removeAll { $0.0 == "Authorization" }
            lines.append("-u " + quote(Builder.resolve(r.user, v, missing: &m) + ":" + Builder.resolve(r.secret, v, missing: &m)))
        }
        lines += p.headers.map { "-H " + quote("\($0.0): \($0.1)") }
        if let b = p.body { lines.append("--data-raw " + quote(String(decoding: b, as: UTF8.self))) }
        return lines.joined(separator: " \\\n  ")
    }
}
