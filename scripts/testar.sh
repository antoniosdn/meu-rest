#!/bin/bash
# Compila e testa o núcleo contra um servidor temporário em 127.0.0.1.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --product restcheck
BIN="$(swift build --show-bin-path)/restcheck"
D="$(mktemp -d /tmp/restcheck.XXXXXX)"; PID=
trap '[ -n "$PID" ] && kill "$PID" 2>/dev/null; rm -rf "$D"' EXIT
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$D/chave.pem" -out "$D/cert.pem" -days 2 -subj /CN=127.0.0.1 -addext "subjectAltName=IP:127.0.0.1" 2>/dev/null
python3 scripts/servidor_teste.py "$D" > "$D/portas" & PID=$!
for _ in $(seq 50); do [ -s "$D/portas" ] && break; sleep 0.1; done
CHECK_DIR="$D" CHECK_PORTS="$(cat "$D/portas")" "$BIN"
