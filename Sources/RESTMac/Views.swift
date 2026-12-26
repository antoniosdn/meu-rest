import SwiftUI
import RESTCore

/// No SDK 27 o @State é uma macro que só acompanha o Xcode; o apelido usa o property wrapper e compila só com as ferramentas de linha de comando.
typealias LocalState<T> = SwiftUI.State<T>

func methodColor(_ m: String) -> Color {
    switch m { case "GET": .green; case "POST": .orange; case "PUT": .blue; case "PATCH": .purple; case "DELETE": .red; default: .secondary }
}
func statusColor(_ s: Int?) -> Color {
    guard let s else { return .red }
    return s < 300 ? .green : s < 400 ? .blue : s < 500 ? .orange : .red
}

struct MainView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        NavigationSplitView {
            Sidebar(model: model).navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 380)
        } detail: {
            if let r = model.current, let slot = model.slot {
                Split {
                    RequestView(model: model, request: Binding(get: { model.current ?? r }, set: { model.current = $0 }))
                } bottom: { ResponsePane(model: model, slot: slot) }.id(slot)
            } else {
                ContentUnavailableView {
                    Label("Nenhuma requisição aberta", systemImage: "curlybraces")
                } description: { Text("Crie uma requisição ou copie um comando cURL e cole aqui.") } actions: {
                    Button("Nova requisição") { model.newRequest() }
                    Button("Colar cURL") { Task { await model.pasteCurl() } }
                }
            }
        }
        .navigationTitle(model.current?.title ?? "Meu REST")
        .navigationSubtitle(model.isDraft ? "Histórico" : model.groupName ?? "")
        .toolbar {
            ToolbarItemGroup {
                Button("Nova requisição", systemImage: "plus") { model.newRequest() }.help("Nova requisição (⌘N)")
                Button("Colar cURL", systemImage: "doc.on.clipboard") { Task { await model.pasteCurl() } }.help("Criar requisição a partir do cURL copiado (⇧⌘V)")
            }
            ToolbarItem {
                Menu(model.env?.name ?? "Sem ambiente") {
                    Picker("Ambiente", selection: $model.data.activeEnv) {
                        Text("Sem ambiente").tag(UUID?.none)
                        ForEach(model.data.envs) { Text($0.name).tag(Optional($0.id)) }
                    }.pickerStyle(.inline).labelsHidden()
                }.help("Ambiente em uso")
            }
            ToolbarItem { Button("Ambientes", systemImage: "slider.horizontal.3") { model.showEnvs = true }.help("Editar ambientes (⌥⌘E)") }
        }
        .sheet(isPresented: $model.showEnvs) { EnvsView(model: model) }
        .task { await model.start() }
    }
}

/// Divisão vertical arrastável. O VSplitView não respeita a altura inicial nem lembra a posição.
struct Split<Top: View, Bottom: View>: View {
    @AppStorage("alturaRequisicao") private var height = 300.0
    @LocalState private var start: Double?
    @ViewBuilder let top: Top
    @ViewBuilder let bottom: Bottom
    var body: some View {
        GeometryReader { g in
            let limit = max(200, g.size.height - 180), h = min(max(height, 200), limit)
            VStack(spacing: 0) {
                top.frame(maxWidth: .infinity).frame(height: h, alignment: .top)
                Divider().frame(maxWidth: .infinity).padding(.vertical, 4).contentShape(Rectangle())
                    .onHover { $0 ? NSCursor.resizeUpDown.push() : NSCursor.pop() }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { d in if start == nil { start = h }; height = min(max((start ?? h) + d.translation.height, 200), limit) }
                        .onEnded { _ in start = nil })
                bottom.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct Sidebar: View {
    @ObservedObject var model: AppModel
    @LocalState private var collapsed: Set<UUID> = []
    var body: some View {
        List(selection: $model.selection) {
            ForEach(model.data.groups) { g in
                Section(isExpanded: Binding(get: { !collapsed.contains(g.id) }, set: { if $0 { collapsed.remove(g.id) } else { collapsed.insert(g.id) } })) {
                    // Seção que nasce vazia não mostrava as linhas incluídas depois; esta linha evita isso.
                    if g.requests.isEmpty { Text("Nenhuma requisição").font(.caption).foregroundStyle(.secondary).selectionDisabled() }
                    ForEach(g.requests) { r in
                        HStack(spacing: 6) {
                            Text(r.method).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(methodColor(r.method)).frame(width: 46, alignment: .leading)
                            Text(r.title).lineLimit(1)
                        }
                        .tag(Selection.request(r.id))
                        .contextMenu {
                            Button("Duplicar") { model.duplicate(r) }
                            if model.data.groups.count > 1 {
                                Menu("Mover para") { ForEach(model.data.groups.filter { $0.id != g.id }) { t in Button(t.name) { model.move(r, to: t.id) } } }
                            }
                            Divider()
                            Button("Excluir…", role: .destructive) { Task { await model.remove(r) } }
                        }
                    }
                } header: {
                    HStack {
                        Text(g.name)
                        Spacer()
                        Menu {
                            Button("Nova requisição") { model.newRequest(in: g.id) }
                            Button("Renomear…") { Task { await model.rename(g) } }
                            Divider()
                            Button("Excluir…", role: .destructive) { Task { await model.remove(g) } }
                        } label: { Image(systemName: "ellipsis") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Opções da coleção \(g.name)")
                    }
                }
            }
            if !model.data.history.isEmpty {
                Section("Histórico") {
                    ForEach(model.data.history) { h in
                        HStack(spacing: 6) {
                            Text(h.status.map(String.init) ?? "Erro").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(statusColor(h.status)).frame(width: 46, alignment: .leading)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(h.request.title).lineLimit(1)
                                Text("\(h.request.method) · \(h.date.formatted(date: Calendar.current.isDateInToday(h.date) ? .omitted : .numeric, time: .shortened)) · \(h.ms) ms").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }.tag(Selection.history(h.id)).contextMenu { Button("Limpar histórico") { model.clearHistory() } }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        // Requisição aberta sempre visível na lista.
        .onChange(of: model.selection) { _, s in
            if case .request(let id) = s, let g = model.data.groups.first(where: { $0.requests.contains { $0.id == id } }) { collapsed.remove(g.id) }
        }
        .safeAreaInset(edge: .bottom) {
            HStack { Button("Nova coleção", systemImage: "folder.badge.plus") { Task { await model.newGroup() } }.buttonStyle(.borderless); Spacer() }.padding(8)
        }
    }
}

struct RequestView: View {
    enum Tab { case params, headers, auth, body }
    @ObservedObject var model: AppModel
    @Binding var request: RequestItem
    @LocalState private var tab = Tab.params
    @FocusState private var urlFocused: Bool
    private var running: Bool { model.slot.map { model.running[$0] != nil } ?? false }
    private func count(_ p: [Pair]) -> String { let n = p.filter { $0.on && !$0.key.isEmpty }.count; return n == 0 ? "" : " (\(n))" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Nome da requisição", text: $request.name).textFieldStyle(.plain).font(.headline)
                if model.isDraft {
                    Menu("Salvar em coleção") { ForEach(model.data.groups) { g in Button(g.name) { model.saveDraft(to: g.id) } } }.fixedSize()
                }
            }
            HStack {
                Picker("Método", selection: $request.method) { ForEach(RequestItem.methods, id: \.self) { Text($0) } }.labelsHidden().frame(width: 100)
                TextField("https://servidor:porta/rest/recurso ou cole um cURL", text: $request.url)
                    .textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced)).focused($urlFocused).accessibilityLabel("URL")
                    .onSubmit { model.send() }
                    .onChange(of: request.url) { _, v in
                        if v.trimmingCharacters(in: .whitespaces).hasPrefix("curl "), v.contains("://") || v.count > 25 { Task { await model.importCurl(v, replacing: true) } }
                    }
                if running { Button("Cancelar") { model.cancel() }.frame(width: 90) }
                else { Button("Enviar") { model.send() }.buttonStyle(.borderedProminent).frame(width: 90).help("Enviar (⌘↩)") }
                Menu {
                    Button("Copiar como cURL") { Task { await model.copyCurl(hideSecrets: false) } }
                    Button("Copiar cURL sem credenciais") { Task { await model.copyCurl(hideSecrets: true) } }
                } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Mais ações")
            }
            Picker("Seção", selection: $tab) {
                Text("Parâmetros" + count(request.params)).tag(Tab.params)
                Text("Headers" + count(request.headers)).tag(Tab.headers)
                Text("Autenticação" + (request.auth == .none ? "" : " •")).tag(Tab.auth)
                Text("Body" + (request.bodyKind == .none ? "" : " •")).tag(Tab.body)
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            switch tab {
            case .params: PairsView(pairs: $request.params, add: "Adicionar parâmetro")
            case .headers: PairsView(pairs: $request.headers, add: "Adicionar header")
            case .auth: AuthView(model: model, request: $request)
            case .body: BodyView(request: $request)
            }
        }
        .padding(12)
        .onAppear {
            if request.bodyKind != .none { tab = .body }
            if request.url.isEmpty || request.url == "{{baseUrl}}/" { urlFocused = true }
        }
    }
}

struct PairsView: View {
    @Binding var pairs: [Pair]
    let add: String
    var secrets = false
    /// Acesso por id: a linha pode sumir enquanto o campo ainda está em edição.
    private func bind<T>(_ p: Pair, _ k: WritableKeyPath<Pair, T>) -> Binding<T> {
        Binding(get: { (pairs.first { $0.id == p.id } ?? p)[keyPath: k] },
                set: { v in if let i = pairs.firstIndex(where: { $0.id == p.id }) { pairs[i][keyPath: k] = v } })
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(pairs) { p in
                    HStack {
                        Toggle("Ativo", isOn: bind(p, \.on)).labelsHidden().help("Usar este item")
                        TextField("Nome", text: bind(p, \.key)).frame(maxWidth: 240)
                        if p.secret { SecretField(title: "Valor", text: bind(p, \.value)) } else { TextField("Valor", text: bind(p, \.value)) }
                        if secrets { Toggle("Secreta", isOn: bind(p, \.secret)).help("Guardar o valor no Keychain") }
                        Button("Remover", systemImage: "minus.circle") { pairs.removeAll { $0.id == p.id } }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    }.textFieldStyle(.roundedBorder).opacity(p.on ? 1 : 0.5)
                }
                Button(add, systemImage: "plus") { pairs.append(Pair()) }.buttonStyle(.borderless)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 2)
        }
    }
}

struct SecretField: View {
    let title: String
    @Binding var text: String
    @LocalState private var visible = false
    var body: some View {
        HStack(spacing: 4) {
            if visible { TextField(title, text: $text) } else { SecureField(title, text: $text) }
            Button(visible ? "Ocultar" : "Mostrar", systemImage: visible ? "eye.slash" : "eye") { visible.toggle() }.labelStyle(.iconOnly).buttonStyle(.borderless)
        }
    }
}

struct AuthView: View {
    @ObservedObject var model: AppModel
    @Binding var request: RequestItem
    @LocalState private var busy = false
    @LocalState private var error: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Tipo", selection: $request.auth) {
                    Text("Nenhuma").tag(AuthKind.none); Text("Basic").tag(AuthKind.basic); Text("Bearer").tag(AuthKind.bearer); Text("Token do Protheus").tag(AuthKind.protheus)
                }.pickerStyle(.segmented).fixedSize()
                switch request.auth {
                case .none: Text("A requisição vai sem autenticação.").foregroundStyle(.secondary)
                case .basic:
                    TextField("Usuário", text: $request.user).frame(maxWidth: 360)
                    SecretField(title: "Senha", text: $request.secret).frame(maxWidth: 360)
                    Text("Para usar o login do ambiente, preencha {{usuario}} e {{senha}}.").font(.caption).foregroundStyle(.secondary)
                case .bearer: SecretField(title: "Token", text: $request.secret).frame(maxWidth: 560)
                case .protheus:
                    if let env = model.env {
                        Text("O app pede o token com o usuário “\(env.user.isEmpty ? "não informado" : env.user)” do ambiente “\(env.name)” e renova sozinho.")
                        HStack {
                            if let e = model.tokenExpiry, e > Date() { Label("Token válido até \(e.formatted(date: .omitted, time: .shortened))", systemImage: "checkmark.seal").foregroundStyle(.green) }
                            else { Label("O token será pedido no próximo envio", systemImage: "clock").foregroundStyle(.secondary) }
                            Button("Obter novo token") { busy = true; error = nil; Task { error = await model.renewToken(); busy = false } }.disabled(busy)
                            if busy { ProgressView().controlSize(.small) }
                        }
                        if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                    } else { Text("Escolha um ambiente com URL base, usuário e senha.").foregroundStyle(.secondary) }
                    Button("Editar ambientes…") { model.showEnvs = true }
                }
            }.textFieldStyle(.roundedBorder).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 2)
        }
        .task(id: model.env) { error = nil; await model.refreshExpiry() }
    }
}

struct BodyView: View {
    @Binding var request: RequestItem
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Tipo", selection: $request.bodyKind) {
                    Text("Nenhum").tag(BodyKind.none); Text("JSON").tag(BodyKind.json); Text("Texto").tag(BodyKind.text); Text("Formulário").tag(BodyKind.form)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                if request.bodyKind == .json {
                    Button("Formatar") { if let p = JSONText.pretty(request.body) { request.body = p } }
                    // Com {{variáveis}} o texto só vira JSON no envio.
                    if !request.body.isEmpty, !request.body.contains("{{"), !JSONText.isValid(request.body) { Label("JSON inválido", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                }
            }
            switch request.bodyKind {
            case .none: Text("A requisição vai sem body.").foregroundStyle(.secondary); Spacer(minLength: 0)
            case .json, .text:
                CodeView(text: request.body, json: request.bodyKind == .json) { request.body = $0 }.clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
            case .form: PairsView(pairs: $request.form, add: "Adicionar campo")
            }
        }
    }
}

struct ResponsePane: View {
    enum Tab { case body, raw, headers }
    @ObservedObject var model: AppModel
    let slot: UUID
    @LocalState private var tab = Tab.body
    @LocalState private var handle = CodeHandle()
    var body: some View {
        Group {
            if model.running[slot] != nil { ProgressView("Aguardando resposta…").frame(maxWidth: .infinity, maxHeight: .infinity) }
            else {
                switch model.outcomes[slot] {
                case nil: Text("A resposta aparece aqui.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let m):
                    ContentUnavailableView { Label("A requisição não foi concluída", systemImage: "exclamationmark.triangle") } description: { Text(m).textSelection(.enabled) }.frame(maxWidth: .infinity, maxHeight: .infinity)
                case .ok(let s): content(s)
                }
            }
        }
    }
    private func content(_ s: Shown) -> some View {
        let r = s.response, text = tab == .body ? s.pretty ?? s.raw : s.raw
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("\(String(r.status)) \(statusName(r.status))").bold().foregroundStyle(statusColor(r.status)).fixedSize()
                Text("\(r.ms) ms").foregroundStyle(.secondary)
                Text(Int64(r.data.count).formatted(.byteCount(style: .file))).foregroundStyle(.secondary)
                if !s.encoding.isEmpty, s.encoding != "UTF-8" { Text(s.encoding).foregroundStyle(.secondary).help("A resposta não está toda em UTF-8; o texto foi convertido para exibição.") }
                if s.invalidJSON { Label("JSON inválido", systemImage: "exclamationmark.triangle").labelStyle(.titleAndIcon).foregroundStyle(.orange) }
                Spacer()
                Picker("Exibir", selection: $tab) { Text("Resposta").tag(Tab.body); Text("Original").tag(Tab.raw); Text("Headers (\(r.headers.count))").tag(Tab.headers) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Button("Buscar", systemImage: "magnifyingglass") { handle.find() }.disabled(tab == .headers || r.isBinary).help("Buscar na resposta")
                Button("Copiar", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(tab == .headers ? r.headers.map { "\($0.0): \($0.1)" }.joined(separator: "\n") : text, forType: .string)
                }.disabled(tab != .headers && r.isBinary).help("Copiar")
                Button("Salvar", systemImage: "square.and.arrow.down") { save(r) }.disabled(r.data.isEmpty).help("Salvar resposta em arquivo")
            }.labelStyle(.iconOnly).lineLimit(1)
            if s.truncated, tab != .headers { Text("Resposta grande: só o início é exibido. Use Salvar para ver tudo.").font(.caption).foregroundStyle(.orange) }
            if tab == .headers {
                ScrollView {
                    Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 4) {
                        ForEach(Array(r.headers.enumerated()), id: \.offset) { _, h in GridRow { Text(h.0).bold(); Text(h.1).frame(maxWidth: .infinity, alignment: .leading) } }
                    }.textSelection(.enabled).font(.system(size: 12, design: .monospaced)).padding(8)
                }
            } else if r.isBinary { Text("Conteúdo binário (\(r.header("Content-Type") ?? "tipo não informado")). Use Salvar.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if r.data.isEmpty { Text("Resposta sem conteúdo.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else { CodeView(text: text, json: s.pretty != nil, handle: handle).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator)) }
        }.padding(12)
    }
    private func save(_ r: Response) {
        let p = NSSavePanel(), t = (r.header("Content-Type") ?? "").lowercased()
        p.nameFieldStringValue = "resposta." + (t.contains("json") ? "json" : t.contains("pdf") ? "pdf" : t.contains("xml") ? "xml" : t.contains("html") ? "html" : t.contains("png") ? "png" : t.contains("zip") ? "zip" : r.isBinary ? "bin" : "txt")
        guard p.runModal() == .OK, let u = p.url else { return }
        do { try r.data.write(to: u) } catch { Task { await Dialogs.info("Não foi possível salvar", error.localizedDescription) } }
    }
    private func statusName(_ s: Int) -> String {
        [200: "OK", 201: "Created", 202: "Accepted", 204: "No Content", 301: "Moved Permanently", 302: "Found", 304: "Not Modified", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed", 409: "Conflict", 415: "Unsupported Media Type", 422: "Unprocessable Entity", 429: "Too Many Requests", 500: "Internal Server Error", 502: "Bad Gateway", 503: "Service Unavailable", 504: "Gateway Timeout"][s] ?? ""
    }
}

struct EnvsView: View {
    @ObservedObject var model: AppModel
    @LocalState private var selected: UUID?
    @LocalState private var confirmDelete = false
    private func bind<T>(_ id: UUID, _ k: WritableKeyPath<Env, T>, _ empty: T) -> Binding<T> {
        Binding(get: { model.data.envs.first { $0.id == id }?[keyPath: k] ?? empty },
                set: { v in if let i = model.data.envs.firstIndex(where: { $0.id == id }) { model.data.envs[i][keyPath: k] = v } })
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    List(model.data.envs, selection: $selected) { Text($0.name).tag($0.id) }
                    HStack {
                        Button("Novo", systemImage: "plus") { selected = model.addEnv() }
                        Button("Excluir", systemImage: "minus") { confirmDelete = true }.disabled(selected == nil)
                        Spacer()
                    }.buttonStyle(.borderless).padding(8)
                }.frame(width: 190)
                Divider()
                if let id = selected, model.data.envs.contains(where: { $0.id == id }) {
                    VStack(alignment: .leading, spacing: 10) {
                        Grid(alignment: .leadingFirstTextBaseline, verticalSpacing: 8) {
                            GridRow { Text("Nome"); TextField("Nome", text: bind(id, \.name, "")) }
                            GridRow { Text("URL base"); TextField("http://servidor:8081/rest", text: bind(id, \.baseUrl, "")) }
                            GridRow { Text("Usuário"); TextField("Usuário do Protheus", text: bind(id, \.user, "")) }
                            GridRow { Text("Senha"); SecretField(title: "Fica no Keychain", text: bind(id, \.password, "")) }
                        }.textFieldStyle(.roundedBorder)
                        Text("Use na requisição como {{baseUrl}}, {{usuario}} e {{senha}}.").font(.caption).foregroundStyle(.secondary)
                        Toggle("Aceitar certificado inválido (só para servidor interno conhecido)", isOn: bind(id, \.allowInvalidCert, false))
                        Divider()
                        Text("Variáveis").font(.headline)
                        PairsView(pairs: bind(id, \.vars, []), add: "Adicionar variável", secrets: true)
                    }.padding(16).id(id)
                } else { Text("Crie um ambiente para guardar a URL, o login e as variáveis de cada servidor.").foregroundStyle(.secondary).padding().frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
            Divider()
            HStack { Spacer(); Button("Concluir") { model.saveNow(); model.showEnvs = false }.keyboardShortcut(.defaultAction) }.padding(12)
        }
        .frame(width: 780, height: 500)
        .onAppear { selected = model.data.activeEnv ?? model.data.envs.first?.id }
        .confirmationDialog("Excluir este ambiente?", isPresented: $confirmDelete) {
            Button("Excluir", role: .destructive) { if let s = selected { selected = nil; model.removeEnv(s) } }
        } message: { Text("A senha e as variáveis dele também serão excluídas.") }
    }
}
