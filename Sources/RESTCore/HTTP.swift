import Foundation

public struct Response: Sendable {
    public var status: Int
    public var headers: [(String, String)]
    public var data: Data
    public var ms: Int
    public var url: URL
    public func header(_ n: String) -> String? { headers.first { $0.0.lowercased() == n.lowercased() }?.1 }

    public var isBinary: Bool {
        let t = (header("Content-Type") ?? "").lowercased()
        if t.hasPrefix("image/") && !t.contains("svg") || t.contains("pdf") || t.contains("zip") || t.contains("octet-stream") { return true }
        return data.prefix(4096).contains(0)
    }
    /// Texto e a codificação usada. O Protheus às vezes responde em Windows-1252 dizendo ser UTF-8,
    /// ou mistura as duas na mesma resposta; por isso os bytes valem mais que o cabeçalho.
    public var text: (String, String) {
        if let s = String(data: data, encoding: .utf8) { return (s, "UTF-8") }
        let b = [UInt8](data); var out: [UInt8] = [], i = 0, multi = false
        out.reserveCapacity(b.count + b.count / 8)
        while i < b.count {
            if b[i] < 0x80 { out.append(b[i]); i += 1; continue }
            let n = b[i] >= 0xF0 ? 4 : b[i] >= 0xE0 ? 3 : b[i] >= 0xC2 ? 2 : 0
            if n > 0, i + n <= b.count, String(data: Data(b[i..<i + n]), encoding: .utf8) != nil { out += b[i..<i + n]; i += n; multi = true }
            else { out += Array(Self.cp1252(Data([b[i]])).utf8); i += 1 }
        }
        return (String(decoding: out, as: UTF8.self), multi ? "UTF-8 + Windows-1252" : "Windows-1252")
    }
    static func cp1252(_ d: Data) -> String { String(data: d, encoding: .windowsCP1252) ?? String(data: d, encoding: .isoLatin1) ?? "" }
}

public enum HTTP {
    static let credentialHeaders = ["Authorization", "Cookie", "username", "password", "X-Api-Key", "Api-Key", "X-Auth-Token"]

    public static func send(_ p: Prepared, allowInvalidCert: Bool = false, followRedirects: Bool = true, timeout: TimeInterval = 300) async throws -> Response {
        if p.body != nil, p.method == "GET" { throw RESTError("O macOS não envia body em GET. Troque o método ou deixe o Body em “Nenhum”.") }
        var q = URLRequest(url: p.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        q.httpMethod = p.method; q.httpBody = p.body
        q.setValue("MeuREST/1.0", forHTTPHeaderField: "User-Agent")
        q.setValue("*/*", forHTTPHeaderField: "Accept")
        var seen = Set<String>()
        for (k, v) in p.headers {
            if seen.insert(k.lowercased()).inserted { q.setValue(v, forHTTPHeaderField: k) } else { q.addValue(v, forHTTPHeaderField: k) }
        }
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false; c.httpCookieAcceptPolicy = .never; c.urlCache = nil
        c.timeoutIntervalForRequest = timeout
        let session = URLSession(configuration: c, delegate: Delegate(origin: p.url, authorization: q.value(forHTTPHeaderField: "Authorization"), insecure: allowInvalidCert, follow: followRedirects), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let start = ContinuousClock.now
        do {
            let (data, resp) = try await session.data(for: q)
            let d = ContinuousClock.now - start
            guard let h = resp as? HTTPURLResponse else { throw RESTError("O servidor não respondeu em HTTP.") }
            let headers = h.allHeaderFields.map { ("\($0.key)", "\($0.value)") }.sorted { $0.0.lowercased() < $1.0.lowercased() }
            return Response(status: h.statusCode, headers: headers, data: data,
                            ms: Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000), url: h.url ?? p.url)
        } catch let e as URLError { throw translate(e, p.url) }
    }

    static func translate(_ e: URLError, _ url: URL) -> Error {
        let host = "\(url.host ?? "")\(url.port.map { ":\($0)" } ?? "")"
        switch e.code {
        case .cancelled: return CancellationError()
        case .cannotConnectToHost: return RESTError("Não foi possível conectar em \(host). O serviço está no ar? A porta está certa?")
        case .cannotFindHost, .dnsLookupFailed: return RESTError("Servidor não encontrado: \(host).")
        case .timedOut: return RESTError("Tempo esgotado esperando \(host).")
        case .notConnectedToInternet: return RESTError("Sem conexão de rede, ou o macOS não autorizou o app a acessar a rede local (Ajustes › Privacidade e Segurança › Rede Local).")
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
            return RESTError("O certificado de \(host) não é confiável. Se for um servidor interno conhecido, libere em Ambientes › Aceitar certificado inválido.")
        case .secureConnectionFailed: return RESTError("Falha no HTTPS com \(host). Confira se a porta usa mesmo HTTPS.")
        case .networkConnectionLost: return RESTError("\(host) fechou a conexão sem responder. Se a porta for HTTPS, use https:// na URL.")
        default: return RESTError(e.localizedDescription)
        }
    }

    private final class Delegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let origin: URL, authorization: String?, insecure: Bool, follow: Bool
        init(origin: URL, authorization: String?, insecure: Bool, follow: Bool) { self.origin = origin; self.authorization = authorization; self.insecure = insecure; self.follow = follow }
        private func same(_ a: URL?, _ b: URL?) -> Bool { a?.host == b?.host && a?.port == b?.port && a?.scheme == b?.scheme }

        func urlSession(_ s: URLSession, task: URLSessionTask, didReceive c: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            guard c.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
                // 401 volta como resposta normal, em vez de o macOS tentar outra credencial.
                return (c.protectionSpace.authenticationMethod == NSURLAuthenticationMethodClientCertificate ? .performDefaultHandling : .rejectProtectionSpace, nil)
            }
            if insecure, c.protectionSpace.host == origin.host, let t = c.protectionSpace.serverTrust { return (.useCredential, URLCredential(trust: t)) }
            return (.performDefaultHandling, nil)
        }
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? {
            guard follow else { return nil }
            var n = newRequest
            // Credencial não acompanha redirecionamento para outro servidor nem de HTTPS para HTTP.
            // No mesmo servidor o macOS também descarta o Authorization, então ele é recolocado.
            if same(r.url, n.url), same(n.url, origin) { if let authorization { n.setValue(authorization, forHTTPHeaderField: "Authorization") } }
            else { for h in HTTP.credentialHeaders { n.setValue(nil, forHTTPHeaderField: h) } }
            return n
        }
    }
}
