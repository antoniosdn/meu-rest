"""Servidor local usado por scripts/testar.sh. Uso: servidor_teste.py <pasta com cert.pem e chave.pem>
Escreve no stdout as três portas: http, http (outro host) e https."""
import json, ssl, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit, parse_qs

S = {"valido": None, "refresh": None, "n": 0, "log": [], "expira": 3600}

class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def out(self, code, body, ctype="application/json", extra=()):
        b = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype); self.send_header("Content-Length", str(len(b)))
        for k, v in extra: self.send_header(k, v)
        self.end_headers()
        if self.command != "HEAD": self.wfile.write(b)
    def any(self):
        u = urlsplit(self.path); q = parse_qs(u.query, keep_blank_values=True)
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        h = {k.lower(): v for k, v in self.headers.items()}
        p = u.path
        if p == "/rest/api/oauth2/v1/token":
            g = q.get("grant_type", [""])[0]; S["log"].append(g)
            ok = (g == "password" and h.get("username") == "teste" and h.get("password") == "s3nh@") or \
                 (g == "refresh_token" and S["refresh"] and q.get("refresh_token", [""])[0] == S["refresh"])
            if not ok: return self.out(401, {"code": 401, "message": "Usuario invalido"})
            S["n"] += 1; S["valido"] = f"tok{S['n']}"; S["refresh"] = f"r+/={S['n']}"
            return self.out(201, {"access_token": S["valido"], "refresh_token": S["refresh"], "expires_in": S["expira"]})
        if p == "/rest/protegido":
            if h.get("authorization") != f"Bearer {S['valido']}": return self.out(401, {"message": "nao autorizado"}, extra=[("WWW-Authenticate", "Basic")])
            return self.out(200, {"ok": True, "token": S["valido"]})
        if p == "/ctl":
            if "derruba" in q: S["valido"] = "outro"
            if "expira" in q: S["expira"] = int(q["expira"][0])
            if "semrefresh" in q: S["refresh"] = None
            log, S["log"] = S["log"], []
            return self.out(200, log)
        if p == "/cp1252": return self.out(200, '{"descricao":"Ação não concluída"}'.encode("cp1252"))
        if p == "/cp1252mentindo": return self.out(200, '{"d":"Ação"}'.encode("cp1252"), "application/json; charset=utf-8")
        if p == "/misto": return self.out(200, '{"a":"Ação ú",'.encode() + '"b":"Ação ú"}'.encode("cp1252"), "application/json; charset=utf-8")
        if p == "/utf8": return self.out(200, '{"d":"Ação"}'.encode())
        if p == "/vai": return self.out(302, b"", extra=[("Location", q["para"][0])])
        if p == "/lento": time.sleep(5); return self.out(200, {})
        if p == "/500": return self.out(500, {"errorCode": 500, "errorMessage": "falhou"})
        self.out(200, {"method": self.command, "path": self.path, "headers": h, "body": body.decode("utf-8", "replace")})
    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = do_HEAD = do_OPTIONS = any

def sobe(tls=None):
    s = ThreadingHTTPServer(("127.0.0.1", 0), H); s.daemon_threads = True
    if tls:
        c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain(tls + "/cert.pem", tls + "/chave.pem")
        s.socket = c.wrap_socket(s.socket, server_side=True)
    threading.Thread(target=s.serve_forever, daemon=True).start()
    return s.server_port

print(sobe(), sobe(), sobe(sys.argv[1]), flush=True)
while True: time.sleep(60)
