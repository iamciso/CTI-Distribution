#!/usr/bin/env python3
"""Usa las herramientas de cti-offline con un Firefox real y sin red. Lo lanza check-offline.sh.
Uso: check-offline.py PUERTO_MARIONETTE CARPETA_DE_CAPTURAS"""
import base64
import gzip
import importlib
import sys
import time
import urllib.error
import urllib.request

Marionette = importlib.import_module("check-firefox").Marionette
BASE = "http://127.0.0.1:8449"
bad = 0


def check(ok, text):
    global bad
    bad += not ok
    print(("OK    " if ok else "FALLO ") + text, flush=True)


def status(path, **headers):
    req = urllib.request.Request(BASE + path, headers={k.replace("_", "-"): v for k, v in headers.items()})
    try:
        return urllib.request.urlopen(req, timeout=5).status
    except urllib.error.HTTPError as e:
        return e.code


for path in ("/", "/cyberchef/../../manifests/offline-tools.txt", "/cyberchef/%2e%2e/%2e%2e/data/capec.json", "/data/capec.json",
             "/data/", "/cyberchef/assets/", "/manifests/offline-tools.txt", "//etc/passwd"):
    check(status(path) == 404, f"no sirve {path}")
check(status("/docs/index.html") == 200, "sirve la documentación")
check(status("/navigator/assets/config.json", Host="ataque.example:8449") == 403, "rechaza otro Host (DNS rebinding)")
check(status("/cyberchef/images/cyberchef-128x128.png", Sec_Fetch_Site="cross-site") == 403, "rechaza peticiones desde otra web")

m = Marionette(int(sys.argv[1]))
m.call("WebDriver:NewSession")
m.call("WebDriver:SetWindowRect", width=1400, height=900)


def js(script):
    return m.call("WebDriver:ExecuteScript", script=script, args=[])["value"]


def wait(script, seconds=40):
    end = time.time() + seconds
    while time.time() < end:
        value = js(script)
        if value:
            return value
        time.sleep(0.5)
    return None


def shot(name):
    data = m.call("WebDriver:TakeScreenshot", full=False)["value"]
    open(f"{sys.argv[2]}/{name}.png", "wb").write(base64.b64decode(data))


def local_only(site):
    names = js("return performance.getEntriesByType('resource').map(e => e.name)")
    outside = [n for n in names if not n.startswith((BASE, "data:", "blob:"))]
    check(names and not outside, f"{site} solo carga ficheros locales ({len(names)}) {outside or ''}")


def click(text):
    return js("""const e = [...document.querySelectorAll('button, mat-expansion-panel-header, .mat-expansion-panel-header, a, td, li, span')]
        .filter(x => x.offsetParent && x.textContent.trim().toLowerCase().startsWith(%r)).pop();
        if (e) e.click(); return !!e;""" % text.lower())


# CyberChef: la entrada y la receta van en la dirección. Gunzip carga un módulo aparte.
entry = base64.b64encode(base64.b64encode("Ñandú sin conexión".encode())).decode().rstrip("=")
m.call("WebDriver:Navigate", url=f"{BASE}/cyberchef/#recipe=From_Base64('A-Za-z0-9%2B/%3D',true,false)&input={entry}")
check(wait("return document.querySelector('#output-text')?.innerText.includes('Ñandú sin conexión')"), "CyberChef descodifica Base64")
gz = base64.b64encode(gzip.compress(b"modulo cargado", mtime=0))
entry = base64.b64encode(gz).decode().rstrip("=")
m.call("WebDriver:Navigate", url=f"{BASE}/docs/")
m.call("WebDriver:Navigate", url=f"{BASE}/cyberchef/#recipe=From_Base64('A-Za-z0-9%2B/%3D',true,false)Gunzip()&input={entry}")
check(wait("return document.querySelector('#output-text')?.innerText.includes('modulo cargado')"), "CyberChef carga módulos (Gunzip)")
check(wait("return !document.querySelector('#loader-wrapper') && !!document.elementFromPoint(700, 400).closest('#workspace-wrapper')"),
      "CyberChef termina de cargar")
shot("cyberchef")
local_only("CyberChef")
check(js("return fetch('https://example.com').then(() => false, () => true)"), "CyberChef no puede consultar Internet")

# ATT&CK Navigator: capa nueva de Enterprise con los datos locales.
m.call("WebDriver:Navigate", url=f"{BASE}/navigator/")
check(wait("return document.body.innerText.toLowerCase().includes('create new layer')"), "Navigator arranca")
click("create new layer")
time.sleep(1)
shot("navigator-inicio")
click("enterprise")
n = wait("const n = document.querySelectorAll('.technique-cell, technique-cell').length; return n > 150 ? n : 0", 60)
check(n, f"Navigator dibuja la matriz Enterprise ({n} técnicas)")
shot("navigator")
local_only("Navigator")

m.call("WebDriver:Navigate", url=f"{BASE}/docs/")
links = js("return [...document.querySelectorAll('a')].map(a => a.href)")
check(len(links) >= 6 and links[0].endswith("/docs/manual.html"), f"índice de la documentación ({len(links)} documentos)")
for link in links:
    check(status(link[len(BASE):]) == 200, f"documento {link.rsplit('/', 1)[1]}")
m.call("WebDriver:Navigate", url=links[0])
inner = js("return [...document.querySelectorAll('a')].map(a => a.getAttribute('href')).filter(h => /\\.(md|html)/.test(h) && !/^https?:/.test(h))")
check(inner and all(status("/docs/" + h.split("#")[0]) == 200 for h in inner), f"enlaces entre documentos {inner}")
shot("manual")
m.call("Marionette:Quit", flags=["eForceQuit"])
sys.exit(bool(bad))
