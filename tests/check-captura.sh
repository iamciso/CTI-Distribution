#!/bin/sh
# shellcheck disable=SC2015  # ok() nunca falla: "cond && ok || ko" equivale a if/else
# Prueba cti-evidence url con Chromium y wget de verdad contra un servidor local. Usuario normal, no root:
# comprueba que Chromium trabaja aislado y qué ve de nosotros el sitio visitado.
set -eu
cd "$(dirname "$0")/.."
[ "$(id -u)" -ne 0 ] || { echo "ejecútalo con un usuario normal: Chromium no se aísla como root" >&2; exit 1; }
work=$(mktemp -d); srv=""
trap '[ -z "$srv" ] || kill "$srv" 2>/dev/null || true; rm -rf "$work"' EXIT
export HOME="$work/home" TMPDIR="$work/tmp" CTI_NO_OTS=1 PATH="$PWD/live-build/config/includes.chroot/usr/local/bin:$PATH"
unset CTI_CASES_DIR CTI_EVIDENCE_DIR
mkdir -p "$HOME" "$TMPDIR"
cat > "$work/srv.py" <<'PY'
"""Anota las cabeceras de cada visita y, mientras la página carga, cómo están confinados los renderers de Chromium."""
import glob, http.server, json, sys, time
out = open(sys.argv[1], "a", buffering=1)


def renderers():
    found = []
    for path in glob.glob("/proc/[0-9]*/cmdline"):
        try:
            cmd = open(path).read().replace("\0", " ")
            status = dict(l.rstrip("\n").split(":\t", 1) for l in open(path.replace("cmdline", "status")) if ":\t" in l)
        except OSError:
            continue
        if "--type=renderer" in cmd:
            found.append({"seccomp": status["Seccomp"], "pids": len(status["NSpid"].split()), "nosandbox": "--no-sandbox" in cmd})
    return found


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/colgada":
            time.sleep(8)
        out.write(json.dumps({"path": self.path, "headers": {k.lower(): v for k, v in self.headers.items()},
                              "renderers": renderers() if self.path.startswith("/js") else []}) + "\n")
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Set-Cookie", "visto=1; Max-Age=99999")
        self.end_headers()
        self.wfile.write(b"" if self.path.startswith("/js") else
                         b"<h1>Prueba</h1><script>document.write('<script src=\"/js?'+encodeURIComponent(navigator.userAgent)+'\"></'+'script>')</script>")

    def log_message(self, *args):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
open(sys.argv[2], "w").write(str(server.server_port))
server.serve_forever()
PY
python3 "$work/srv.py" "$work/visitas" "$work/puerto" 2>/dev/null & srv=$!
while [ ! -s "$work/puerto" ]; do sleep 0.2; done
U="http://127.0.0.1:$(cat "$work/puerto")"

fails=0
ok() { printf 'OK    %s\n' "$1"; }
ko() { printf 'FALLO %s\n' "$1"; fails=$((fails + 1)); }
capture() { cti-evidence url "$@" >"$work/out" 2>&1 || true; D=$(find "$HOME/Evidence" -mindepth 1 -maxdepth 1 -type d | sort | tail -n 1); }

capture "$U/a"
file "$D/page.png" | grep -q 'PNG image data, 1440 x 2400' && ok "PNG" || { ko "PNG"; cat "$work/out"; }
file "$D/page.pdf" | grep -q 'PDF document' && ok "PDF" || ko "PDF"
grep -q '<h1>Prueba' "$D/page.html" && zcat "$D/page.warc.gz" | grep -q '^WARC-Target-URI:.*/a' && ok "HTML y WARC" || ko "HTML y WARC"
! zcat "$D/page.warc.gz" | grep -q "$HOME" && ok "WARC sin rutas del equipo" || ko "WARC sin rutas del equipo"
[ "$(grep -c "$(basename "$D")" "$HOME/Evidence/manifest.csv")" = 5 ] && ok "cinco ficheros en el manifiesto" || ko "cinco ficheros en el manifiesto"
sleep 1; capture "$U/b"
[ ! -e "$HOME/.config" ] && [ -z "$(ls -A "$TMPDIR")" ] \
    && ok "no queda ningún perfil ni temporal del navegador" || { ko "no queda ningún perfil ni temporal del navegador"; ls -A "$TMPDIR"; }

python3 - "$work/visitas" <<'PY' && ok "aislamiento y huella" || ko "aislamiento y huella"
import json, sys, urllib.parse
v = [json.loads(l) for l in open(sys.argv[1])]
confined = [r for x in v for r in x["renderers"]]
assert confined, "no se ha visto ningún renderer"
assert all(r["seccomp"] == "2" and r["pids"] > 1 and not r["nosandbox"] for r in confined), confined
for page in "/a", "/b":
    visits = [x["headers"] for x in v if x["path"] == page]
    assert len(visits) == 3, f"{len(visits)} visitas a {page}: se esperaban PNG, PDF y wget"
    assert "cookie" not in visits[0], "la segunda captura arrastra cookies de la primera"
agents = {x["headers"]["user-agent"] for x in v} | {urllib.parse.unquote(x["path"][4:]) for x in v if x["path"].startswith("/js")}
assert len(agents) == 1 and " Chrome/" in min(agents), agents
langs = {x["headers"]["accept-language"] for x in v}
assert len(langs) == 1, langs
assert "headless" not in json.dumps(v).lower() and "wget" not in json.dumps(v).lower()
print("     ", min(agents), "|", min(langs), "|", confined[0])
PY

# Sin user namespaces no hay aislamiento: debe negarse a abrir la página, no abrirla sin protección.
: > "$work/visitas"; sleep 1
# shellcheck disable=SC2016
unshare -U --map-current-user --keep-caps sh -ec 'echo 0 > /proc/sys/user/max_user_namespaces
    exec setpriv --inh-caps=-all --ambient-caps=-all cti-evidence url "$1"' sh "$U/c" >"$work/out" 2>&1 || true
grep -q 'no puede aislarse' "$work/out" && [ "$(grep -c '"/c"' "$work/visitas")" = 1 ] && ! grep -q '"/js' "$work/visitas" \
    && ok "sin aislamiento, solo descarga con wget y avisa" || { ko "sin aislamiento, solo descarga con wget y avisa"; cat "$work/out" "$work/visitas"; }
sleep 1; CTI_CAPTURE_TIMEOUT=3 capture "$U/colgada"
[ "$(grep -c 'no terminó de cargar en 3 segundos' "$work/out")" = 2 ] && ok "una página que no termina no bloquea" || { ko "una página que no termina no bloquea"; cat "$work/out"; }
for bad in file:///etc/passwd --version ejemplo.es javascript:1; do
    if cti-evidence url "$bad" >/dev/null 2>&1; then ko "rechaza $bad"; else ok "rechaza $bad"; fi
done
echo; [ $fails -eq 0 ] && echo "captura web: todo correcto" || { echo "captura web: $fails fallos"; exit 1; }
