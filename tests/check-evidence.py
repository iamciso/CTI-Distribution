"""Sitio de prueba para check-evidence.sh: python3 check-evidence.py REGISTRO FICHERO_PUERTO.

Anota en REGISTRO, una línea JSON por petición, lo que ve el sitio (cabeceras, JavaScript) y, mientras la página
sigue cargando, cómo está aislado el proceso de Chromium que la abre.
"""
import glob
import http.server
import json
import sys

PAGE = b"""<!doctype html><meta charset="utf-8"><title>Prueba</title><h1>Captura</h1><script>
const visto = document.cookie + (localStorage.visto || "");
document.cookie = "visto=1; max-age=9999"; localStorage.visto = "1";
const x = new XMLHttpRequest(); x.open("POST", "/js", false);
x.send(JSON.stringify({ua: navigator.userAgent, visto: visto}));
</script>"""


def renderers():
    found = []
    for path in glob.glob("/proc/[0-9]*"):
        try:
            with open(path + "/cmdline", "rb") as f:
                cmd = f.read().replace(b"\0", b" ").decode(errors="replace")
            if "--type=renderer" not in cmd:
                continue
            with open(path + "/status") as f:
                st = dict(line.rstrip("\n").split(":\t", 1) for line in f if ":\t" in line)
        except OSError:
            continue
        # seccomp-bpf activo y espacio de nombres de PID propio
        found.append({"aislado": st["Seccomp"] == "2" and len(st["NSpid"].split()) > 1,
                      "no_sandbox": "--no-sandbox" in cmd})
    return found


class Handler(http.server.BaseHTTPRequestHandler):
    def note(self, **data):
        with open(sys.argv[1], "a") as f:
            f.write(json.dumps(data) + "\n")

    def do_GET(self):
        if self.path == "/pagina":
            self.note(tipo="get", ua=self.headers["User-Agent"], cookie=self.headers["Cookie"],
                      marcas=self.headers["Sec-CH-UA"])
        self.send_response(200 if self.path == "/pagina" else 404)
        self.send_header("Content-Type", "text/html")
        self.end_headers()
        if self.path == "/pagina":
            self.wfile.write(PAGE)

    def do_POST(self):
        js = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.note(tipo="js", procesos=renderers(), **js)
        self.send_response(204)
        self.end_headers()

    def log_message(self, *args):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
with open(sys.argv[2], "w") as f:
    f.write(str(server.server_port))
server.serve_forever()
