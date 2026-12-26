import Foundation
import RESTCore

var failures = 0
func check(_ name: String, _ ok: Bool, _ info: @autoclosure () -> String = "") {
    print(ok ? "ok    \(name)" : "FALHA \(name) \(info())"); if !ok { failures += 1 }
}
func fails(_ name: String, containing s: String, _ f: () async throws -> Void) async {
    do { try await f(); check(name, false, "não deu erro") } catch { check(name, error.localizedDescription.contains(s), error.localizedDescription) }
}
func json(_ r: Response) -> [String: Any] { (try? JSONSerialization.jsonObject(with: r.data)) as? [String: Any] ?? [:] }

let ports = ProcessInfo.processInfo.environment["CHECK_PORTS"]!.split(separator: " ").map { Int($0.trimmingCharacters(in: .whitespacesAndNewlines))! }
let base = "http://127.0.0.1:\(ports[0])", other = "http://localhost:\(ports[1])", tls = "https://127.0.0.1:\(ports[2])"
let tokens = ProtheusTokens()
func run(_ r: RequestItem, _ e: Env? = nil) async throws -> Response { try await Runner.run(r, env: e, tokens: tokens) }
func req(_ m: String, _ u: String) -> RequestItem { var r = RequestItem(); r.method = m; r.url = u; return r }

// Variáveis, parâmetros e body
var env = Env(name: "Local"); env.baseUrl = base + "/"; env.user = "teste"; env.password = "s3nh@"
env.vars = [Pair("filial", "01 02"), Pair("caminho", "{{baseUrl}}/eco")]
var r = req("POST", "{{baseUrl}}/eco?a=1")
r.params = [Pair("filial", "{{filial}}"), Pair("filtro", "A1_COD eq 'ção+&='")]
r.headers = [Pair("X-Teste", "{{filial}}"), Pair("tenantId", "01,0101")]
r.bodyKind = .json; r.body = #"{"nome":"Ação {{filial}}"}"#; r.auth = .basic; r.user = "{{usuario}}"; r.secret = "{{senha}}"
var j = json(try await run(r, env))
let h = j["headers"] as? [String: String] ?? [:]
check("URL sem barra dupla e parâmetros codificados", j["path"] as? String == "/eco?a=1&filial=01%2002&filtro=A1_COD%20eq%20'%C3%A7%C3%A3o%2B%26%3D'", "\(j["path"] ?? "")")
check("headers com variável", h["x-teste"] == "01 02" && h["tenantid"] == "01,0101")
check("Basic com {{usuario}} e {{senha}}", h["authorization"] == "Basic " + Data("teste:s3nh@".utf8).base64EncodedString())
check("body JSON com acento e variável", j["body"] as? String == #"{"nome":"Ação 01 02"}"#)
check("Content-Type automático", h["content-type"] == "application/json; charset=utf-8")
check("variável dentro de variável", (json(try await run(req("GET", "{{caminho}}"), env))["path"] as? String) == "/eco")
await fails("variável inexistente é apontada", containing: "{{naoexiste}}") { _ = try await run(req("GET", "{{baseUrl}}/{{naoexiste}}"), env) }
for m in RequestItem.methods { let x = try await run(req(m, base + "/eco")); check("método \(m)", x.status == 200 && (m == "HEAD" || json(x)["method"] as? String == m)) }
r = req("POST", base + "/eco"); r.bodyKind = .form; r.form = [Pair("a b", "1+1=2&ç")]
check("formulário", json(try await run(r))["body"] as? String == "a%20b=1%2B1%3D2%26%C3%A7")
await fails("GET com body é avisado", containing: "GET") { var g = req("GET", base + "/eco"); g.bodyKind = .json; g.body = "{}"; _ = try await run(g) }

// Respostas
check("Windows-1252 sem charset", try await run(req("GET", base + "/cp1252")).text.0.contains("Ação não concluída"))
check("Windows-1252 declarado como UTF-8", try await run(req("GET", base + "/cp1252mentindo")).text.0.contains("Ação"))
check("UTF-8 e Windows-1252 na mesma resposta", try await run(req("GET", base + "/misto")).text.0 == #"{"a":"Ação ú","b":"Ação ú"}"#)
let u8 = try await run(req("GET", base + "/utf8")).text; check("UTF-8", u8.0.contains("Ação") && u8.1 == "UTF-8")
check("HTTP 500 volta como resposta", try await run(req("GET", base + "/500")).status == 500)
await fails("porta fechada", containing: "Não foi possível conectar") { _ = try await run(req("GET", "http://127.0.0.1:1")) }
let slow = Task { try await run(req("GET", base + "/lento")) }
try await Task.sleep(for: .milliseconds(300)); slow.cancel()
do { _ = try await slow.value; check("cancelar", false) } catch { check("cancelar", error is CancellationError, "\(error)") }

// Certificado e redirecionamento
await fails("certificado autoassinado é recusado", containing: "certificado") { _ = try await run(req("GET", tls + "/eco")) }
var inseguro = Env(name: "TLS"); inseguro.allowInvalidCert = true
check("certificado autoassinado liberado no ambiente", try await run(req("GET", tls + "/eco"), inseguro).status == 200)
r = req("GET", base + "/vai"); r.auth = .bearer; r.secret = "segredo"
r.params = [Pair("para", "/eco")]
check("redirecionamento no mesmo servidor mantém a credencial", (json(try await run(r))["headers"] as? [String: String])?["authorization"] == "Bearer segredo")
r.params = [Pair("para", other + "/eco")]; r.headers = [Pair("Cookie", "s=1")]
let rh = json(try await run(r))["headers"] as? [String: String]
check("redirecionamento para outro servidor perde a credencial", rh != nil && rh?["authorization"] == nil && rh?["cookie"] == nil, "\(rh ?? [:])")

// Token do Protheus
func log(_ q: String = "") async throws -> [String] { (try JSONSerialization.jsonObject(with: try await run(req("GET", base + "/ctl?" + q)).data)) as? [String] ?? [] }
env.baseUrl = base + "/rest/"
var p = req("GET", "{{baseUrl}}/protegido"); p.auth = .protheus
_ = try await log()
let first = try await run(p, env).status, second = try await run(p, env).status; var l = try await log()
check("token é pedido uma vez e reaproveitado", first == 200 && second == 200 && l == ["password"], "\(l)")
_ = try await log("derruba=1")
let again = try await run(p, env).status; l = try await log()
check("token recusado (401) é trocado e a chamada refeita", again == 200 && l == ["password"], "\(again) \(l)")
_ = try await log("expira=30&derruba=1")
_ = try await run(p, env); _ = try await log()
let ref = try await run(p, env).status; l = try await log("semrefresh=1")
check("token vencendo é renovado com refresh_token", ref == 200 && l == ["refresh_token"], "\(l)")
let back = try await run(p, env).status; l = try await log("expira=3600")
check("refresh recusado volta para usuário e senha", back == 200 && l == ["refresh_token", "password"], "\(l)")
var wrong = env; wrong.password = "errada"
await fails("senha errada", containing: "Confira o usuário e a senha") { _ = try await run(p, wrong) }
await fails("token não vai para outro servidor", containing: "Troque o ambiente") { var x = p; x.url = other + "/protegido"; _ = try await run(x, env) }
await fails("sem ambiente", containing: "Escolha um ambiente") { _ = try await run(p) }

// cURL
let (c, _) = try Curl.parse("""
curl --location --request POST 'https://srv:8443/rest/api/v1/pedidos?filial=01&q=a%20b' \\
  -H 'Authorization: Bearer abc.def' \\
  -H "Content-Type: application/json" --compressed -sS \\
  --data-raw '{"b":1,"a":"it'\\''s","n":1.10}'
""")
check("cURL do Postman", c.method == "POST" && c.url == "https://srv:8443/rest/api/v1/pedidos" && c.params.map(\.value) == ["01", "a b"] && c.auth == .bearer && c.secret == "abc.def" && c.headers.count == 1)
check("JSON formatado mantém ordem e números", c.body == "{\n  \"b\": 1,\n  \"a\": \"it's\",\n  \"n\": 1.10\n}", c.body)
let (d, _) = try Curl.parse(#"curl 'http://x/y' -H 'cookie: a=1' --data-raw $'{"t":"\u00e7\n"}' "#)
check("cURL do navegador com $'…'", d.method == "POST" && d.bodyKind == .json && d.body.contains("ç"), d.body)
let (o, _) = try Curl.parse("curl -XPUT http://x/y \\  -u joao:a:b \\  -d a=1 -d b=2")
check("cURL colado em uma linha", o.method == "PUT" && o.url == "http://x/y" && o.user == "joao" && o.secret == "a:b" && o.form.count == 2, "\(o)")
await fails("texto que não é cURL", containing: "curl") { _ = try Curl.parse("wget x") }
var w = req("POST", "{{baseUrl}}/eco"); w.bodyKind = .json; w.body = #"{"a":"d'água"}"#; w.auth = .basic; w.user = "{{usuario}}"; w.secret = "{{senha}}"
let cmd = try Curl.write(w, env: env, token: nil, hideSecrets: false)
let sh = Process(), pipe = Pipe(); sh.executableURL = URL(fileURLWithPath: "/bin/sh"); sh.arguments = ["-c", cmd.replacingOccurrences(of: "curl ", with: "curl -s ")]; sh.standardOutput = pipe
try sh.run(); let sent = (try? JSONSerialization.jsonObject(with: pipe.fileHandleForReading.readDataToEndOfFile())) as? [String: Any]
check("cURL copiado roda no Terminal", sent?["body"] as? String == w.body && (sent?["headers"] as? [String: String])?["authorization"] == h["authorization"], cmd)
let hidden = try Curl.write(w, env: env, token: nil, hideSecrets: true)
check("cURL sem credenciais", !hidden.contains("s3nh@") && hidden.contains("<senha>"), hidden)

// Gravação
let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CHECK_DIR"]!).appendingPathComponent("dados")
var a = AppData(); var g = RequestGroup(name: "G"); var s1 = p; s1.auth = .bearer; s1.secret = "SEGREDO1"; s1.headers = [Pair("Cookie", "SEGREDO2"), Pair("X", "visivel")]
g.requests = [s1]; a.groups = [g]; env.password = "SEGREDO3"; env.vars = [Pair("k", "SEGREDO4", secret: true)]; a.envs = [env]; a.history = [HistoryEntry(request: s1, status: 200, ms: 1)]
let (clean, secrets) = a.split(); let text = String(decoding: try JSONEncoder().encode(clean), as: UTF8.self)
check("arquivo de dados sai sem segredos", !text.contains("SEGREDO") && text.contains("visivel") && Set(secrets.values) == ["SEGREDO1", "SEGREDO2", "SEGREDO3", "SEGREDO4"], text)
var full = clean; full.fill(secrets); check("segredos voltam ao abrir", full.groups == a.groups && full.envs == a.envs)
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
try Data("{quebrado".utf8).write(to: dir.appendingPathComponent("dados.json"))
let (_, warning) = Store(directory: dir, service: "local.meurest.teste-inexistente").load()
let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
check("arquivo ilegível é preservado em cópia", warning?.contains("cópia") == true && files.count == 2)

print(failures == 0 ? "\nTudo certo." : "\n\(failures) falha(s)."); exit(failures == 0 ? 0 : 1)
