#!/bin/sh
# shellcheck disable=SC2015  # ok() nunca falla: "cond && ok || ko" equivale a if/else
# Prueba de cti-evidence url con Chromium y wget reales contra un sitio local: capturas válidas, sandbox activa,
# sin cookies entre capturas y User-Agent común. Como usuario normal: Chromium no usa su sandbox si es root.
set -eu
cd "$(dirname "$0")/.."
EVIDENCE=$PWD/live-build/config/includes.chroot/usr/local/bin/cti-evidence
SITE=$PWD/tests/check-evidence.py
[ "$(id -u)" != 0 ] || { echo "Ejecuta esta prueba como usuario normal, no como root" >&2; exit 1; }
work=$(mktemp -d)
trap 'kill "$site" 2>/dev/null || true; rm -rf "$work"' EXIT
export HOME="$work/home" TMPDIR="$work/tmp" CTI_NO_OTS=1
unset CTI_CASES_DIR CTI_EVIDENCE_DIR http_proxy
mkdir "$HOME" "$TMPDIR"; : > "$work/log"

fails=0
ok() { printf 'OK    %s\n' "$1"; }
ko() { printf 'FALLO %s\n' "$1"; fails=$((fails + 1)); }
# log EXPRESIÓN: evalúa una condición sobre las peticiones (gets) y los informes de JavaScript (js) recibidos
log() { python3 -c '
import json, sys
r = [json.loads(line) for line in open(sys.argv[1])]
gets, js = ([x for x in r if x["tipo"] == t] for t in ("get", "js"))
sys.exit(not eval(sys.argv[2]))' "$work/log" "$1"; }
expect() { if log "$2"; then ok "$1"; else ko "$1"; sed 's/^/      /' "$work/log"; fi; }

chromium --version
python3 "$SITE" "$work/log" "$work/port" & site=$!
i=0; until [ -s "$work/port" ]; do i=$((i + 1)); [ $i -lt 50 ] || { echo "El sitio de prueba no arranca" >&2; exit 1; }; sleep 0.1; done
url="http://127.0.0.1:$(cat "$work/port")/pagina"

for n in 1 2; do
    if timeout 120 sh "$EVIDENCE" url "$url" "captura $n" > "$work/out" 2>&1 && ! grep -q AVISO "$work/out"; then ok "captura $n"
    else ko "captura $n"; sed 's/^/      /' "$work/out"; fi
    sleep 1   # la carpeta de la captura lleva la hora, con segundos
done
magic() { find "$HOME/Evidence" -name "$1" -exec head -c "${#2}" {} \; -exec echo \; | grep -c -a "$2" || true; }
[ "$(magic page.png "$(printf '\211PNG')")" = 2 ] && ok "PNG válidos" || ko "PNG válidos"
[ "$(magic page.pdf %PDF-)" = 2 ] && ok "PDF válidos" || ko "PDF válidos"
[ "$(find "$HOME/Evidence" -name page.warc.gz -size +0 | wc -l)" = 2 ] && ok "WARC" || ko "WARC"

expect "seis visitas: PNG, PDF y WARC de cada captura" 'len(gets) == 6 and len(js) == 4'
expect "la página se abre dentro de la sandbox" 'js and all(x["procesos"] and all(p["aislado"] and not p["no_sandbox"] for p in x["procesos"]) for x in js)'
expect "ninguna visita arrastra cookies ni datos de otra" 'gets and not any(x["cookie"] for x in gets) and not any(x["visto"] for x in js)'
expect "un solo User-Agent, el de un navegador común" 'len({x["ua"] for x in gets + js}) == 1 and "Mozilla/5.0" in gets[0]["ua"] and "Headless" not in gets[0]["ua"]'
expect "la versión coincide con la que declara Chromium" 'all("v=\"%s\"" % x["ua"].split("Chrome/")[1].split(".")[0] in x["marcas"] for x in gets if x["marcas"]) and any(x["marcas"] for x in gets)'
[ -z "$(ls -A "$TMPDIR")" ] && ok "sin restos del perfil temporal" || ko "sin restos del perfil temporal"
[ ! -e "$HOME/.config/chromium/Default" ] && [ ! -e "$HOME/.wget-hsts" ] && ok "sin rastro en el perfil del analista" || ko "sin rastro en el perfil del analista"

echo; [ $fails -eq 0 ] && echo "cti-evidence url: todo correcto" || { echo "cti-evidence url: $fails fallos"; exit 1; }
