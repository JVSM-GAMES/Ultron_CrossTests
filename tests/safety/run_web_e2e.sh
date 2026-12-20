#!/usr/bin/env bash
set -euo pipefail

ULTRON_BIN="${ULTRON_BIN:-/usr/local/bin/ultron}"
TMP_DIR="$(mktemp -d /tmp/ultron_web_e2e.XXXXXX)"
SRV_PID=""
cleanup() {
    if [ -n "$SRV_PID" ]; then kill "$SRV_PID" 2>/dev/null || true; fi
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

mkdir -p "$TMP_DIR/assets"
printf 'body{color:#fff}' > "$TMP_DIR/assets/app.css"

cat << EOF > "$TMP_DIR/server.ult"
funcao mw_guard(req):
    se req.caminho == "/restrito":
        retornar {
            "status": 403,
            "tipo": "application/json; charset=utf-8",
            "headers": { "X-Guard": "mw" },
            "corpo": json.dumps({ "bloqueado": verdadeiro })
        }
    retornar nulo

funcao rota_home(req):
    retornar "<h1>Ultron Web v1</h1>"

funcao rota_docs(req):
    deixe slug = req.params.slug
    deixe lang = req.query.lang
    retornar f"doc={slug}|lang={lang}|metodo={req.metodo}"

funcao rota_cookie(req):
    deixe tema = req.cookies.tema
    retornar f"tema={tema}"

funcao rota_echo(req):
    retornar {
        "status": 201,
        "tipo": "application/json; charset=utf-8",
        "headers": { "X-Engine": "Ultron-Web-v1" },
        "corpo": json.dumps({ "eco": req.corpo })
    }

servidor_middleware(mw_guard)
servidor_get("/", rota_home)
servidor_get("/docs/:slug", rota_docs)
servidor_get("/api/cookie", rota_cookie)
servidor_post("/api/echo", rota_echo)
servidor_estaticos("/assets", "$TMP_DIR/assets")
servidor_ouvir("127.0.0.1", 18973)
EOF

"$ULTRON_BIN" compilar "$TMP_DIR/server.ult" -o "$TMP_DIR/srv_bin" >/dev/null
"$TMP_DIR/srv_bin" > "$TMP_DIR/srv.log" 2>&1 &
SRV_PID=$!
sleep 0.3

python3 - << 'PYEOF'
import http.client

def req(method, path, body=None, headers=None):
    c = http.client.HTTPConnection("127.0.0.1", 18973, timeout=3)
    c.request(method, path, body=body, headers=headers or {})
    r = c.getresponse()
    data = r.read().decode("utf-8", "replace")
    hdrs = {k.lower(): v for k, v in r.getheaders()}
    c.close()
    return r.status, hdrs, data

s, h, d = req("GET", "/")
assert s == 200 and d == "<h1>Ultron Web v1</h1>" and "text/html" in h.get("content-type", ""), (s, h, d)

s, h, d = req("GET", "/docs/intro?lang=pt")
assert s == 200 and d == "doc=intro|lang=pt|metodo=GET", (s, h, d)

s, h, d = req("POST", "/api/echo", body="ola_ultron", headers={"Content-Type": "text/plain"})
assert s == 201 and h.get("x-engine") == "Ultron-Web-v1" and d == '{"eco":"ola_ultron"}', (s, h, d)

s, h, d = req("GET", "/assets/app.css")
assert s == 200 and "text/css" in h.get("content-type", "") and d == "body{color:#fff}", (s, h, d)

s, _, _ = req("GET", "/assets/../server.ult")
assert s == 403, s

s, h, _ = req("OPTIONS", "/api/echo")
assert s == 204 and "POST" in h.get("access-control-allow-methods", ""), (s, h)

s, _, _ = req("DELETE", "/docs/intro")
assert s == 405, s

s, _, _ = req("GET", "/rota-inexistente")
assert s == 404, s

s, h, d = req("GET", "/restrito")
assert s == 403 and h.get("x-guard") == "mw" and '"bloqueado":true' in d, (s, h, d)

s, h, d = req("GET", "/api/cookie", headers={"Cookie": "sessao=abc; tema=emerald"})
assert s == 200 and d == "tema=emerald", (s, h, d)

print("✅ Web Framework E2E: 10/10 PASS")
PYEOF
