#!/usr/bin/env python3
"""Lee la configuración efectiva de un Firefox real (Marionette). Lo usa check-firefox.sh.
Uso: check-firefox.py PUERTO MÁXIMO_DE_SEGUNDOS_PARA_LAS_EXTENSIONES ID_DE_EXTENSIÓN..."""
import json
import socket
import sys
import time

SCRIPT = """
const done = arguments[arguments.length - 1];
const P = Services.prefs, o = {policies: Services.policies.status === Services.policies.ACTIVE, prefs: {}};
for (const n of arguments[0]) {
  const t = P.getPrefType(n);
  o.prefs[n] = t == P.PREF_STRING ? P.getStringPref(n) : t == P.PREF_INT ? P.getIntPref(n)
    : t == P.PREF_BOOL ? P.getBoolPref(n) : null;
}
const {AddonManager} = ChromeUtils.importESModule("resource://gre/modules/AddonManager.sys.mjs");
AddonManager.getAddonsByTypes(["extension"]).then(a => {
  o.addons = a.filter(x => x.isActive).map(x => x.id); done(o);
});
"""

EXPECTED = {
    # políticas
    "browser.contentblocking.category": "strict",
    "network.trr.mode": 2,
    "network.trr.uri": "https://dns10.quad9.net/dns-query",
    "toolkit.telemetry.enabled": False,
    # arkenfox
    "dom.security.https_only_mode": True,
    "network.captive-portal-service.enabled": False,
    "network.prefetch-next": False,
    "browser.safebrowsing.downloads.remote.enabled": False,
    # ajustes propios
    "media.peerconnection.enabled": False,
    "security.ssl.require_safe_negotiation": False,
}


class Marionette:
    def __init__(self, port):
        for _ in range(60):
            try:
                self.sock = socket.create_connection(("127.0.0.1", port), 60)
                break
            except OSError:
                time.sleep(0.5)
        else:
            sys.exit("Firefox no arranca")
        self.id = 0
        self._read()

    def _read(self):
        size = b""
        while (c := self.sock.recv(1)) != b":":
            if not c:
                sys.exit("Firefox ha cerrado la conexión")
            size += c
        data = b""
        while len(data) < int(size):
            data += self.sock.recv(int(size) - len(data))
        return json.loads(data)

    def call(self, name, **params):
        self.id += 1
        msg = json.dumps([0, self.id, name, params])
        self.sock.sendall(f"{len(msg.encode())}:{msg}".encode())
        _, _, error, result = self._read()
        if error:
            sys.exit(f"{name}: {error['message']}")
        return result


def main():
    port, wait, wanted = int(sys.argv[1]), int(sys.argv[2]), set(sys.argv[3:])
    m = Marionette(port)
    m.call("WebDriver:NewSession")
    m.call("Marionette:SetContext", value="chrome")
    end = time.time() + wait
    while True:
        state = m.call("WebDriver:ExecuteAsyncScript", script=SCRIPT, sandbox="system",
                       args=[[*EXPECTED, "privacy.sanitize.sanitizeOnShutdown"]])["value"]
        if wanted <= set(state["addons"]) or time.time() > end:
            break
        time.sleep(2)
    bad = 0

    def check(ok, text):
        nonlocal bad
        bad += not ok
        print(("  OK    " if ok else "  FALLO ") + text)

    check(state["policies"], "Firefox aplica policies.json")
    for name, value in EXPECTED.items():
        check(state["prefs"][name] == value, f"{name} = {state['prefs'][name]!r}")
    for addon in sorted(wanted):
        check(addon in state["addons"], f"extensión instalada: {addon}")
    print("sanitizeOnShutdown", state["prefs"]["privacy.sanitize.sanitizeOnShutdown"])
    m.call("Marionette:Quit", flags=["eForceQuit"])
    sys.exit(bool(bad))


if __name__ == "__main__":
    main()
