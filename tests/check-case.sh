#!/bin/sh
# shellcheck disable=SC2015  # ok() nunca falla: "cond && ok || ko" equivale a if/else
# Prueba funcional de cti-case con cti-evidence y cti-report reales; navegador, wget y ots simulados, sin red.
# El paquete STIX se valida con stix2 y misp-stix si el Python de CTI_TEST_PYTHON los tiene (en CI, siempre).
set -eu
cd "$(dirname "$0")/.."
ROOT=$PWD/live-build/config/includes.chroot
PY=${CTI_TEST_PYTHON:-python3}
CHECK=$PWD/tests/check-case.py
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export HOME="$work/home" CTI_TEMPLATES="$ROOT/opt/cti/templates"
unset CTI_CASES_DIR CTI_EVIDENCE_DIR CTI_NO_OTS
mkdir -p "$HOME" "$work/bin" "$work/fuera"
cat > "$work/bin/chromium" <<'STUB'
#!/bin/sh
[ "$1" != --version ] || { echo "Chromium 99.0.1.2 built on Debian"; exit 0; }
for a in "$@"; do printf '%s\n' "$a"; done >> "$HOME/args-chromium"
[ ! -e "$HOME/sin-sandbox" ] || { echo "[1:1:ERROR:zygote_host_impl_linux.cc] No usable sandbox! ..." >&2; exit 1; }
for a in "$@"; do case "$a" in --screenshot=*|--print-to-pdf=*) echo "imagen $a" > "${a#*=}" ;; esac; done
STUB
cat > "$work/bin/wget" <<'STUB'
#!/bin/sh
for a in "$@"; do printf '%s\n' "$a"; done >> "$HOME/args-wget"
while [ $# -gt 1 ]; do
    case "$1" in --warc-file=*) echo warc > "${1#*=}.warc.gz" ;; -O) shift; echo '<html>' > "$1" ;; esac
    shift
done
STUB
cat > "$work/bin/ots" <<'STUB'
#!/bin/sh
[ ! -e "$HOME/sin-red" ] || exit 1
[ "$1" != stamp ] || echo sello > "$2.ots"
STUB
chmod +x "$work/bin/"*
PATH="$work/bin:$ROOT/usr/local/bin:$PATH"; export PATH

fails=0
ok() { printf 'OK    %s\n' "$1"; }
ko() { printf 'FALLO %s\n' "$1"; fails=$((fails + 1)); }
expect_ok() { d=$1; shift; if "$@" >"$work/out" 2>&1; then ok "$d"; else ko "$d"; sed 's/^/      /' "$work/out"; fi; }
expect_fail() { d=$1; shift; if "$@" >"$work/out" 2>&1; then ko "$d (debía fallar)"; sed 's/^/      /' "$work/out"; else ok "$d"; fi; }
says() { if grep -q -- "$2" "$work/out"; then ok "$1"; else ko "$1"; sed 's/^/      /' "$work/out"; fi; }

C=$HOME/Casos/caso-1
echo uno > "$work/fuera/nota, \"rara\".txt"

# Sin caso, todo sigue como siempre
expect_ok "sin caso: ~/Evidence" cti-evidence "$work/fuera/nota, \"rara\".txt" 'dice "hola", y ya'
[ "$(wc -l < "$HOME/Evidence/manifest.csv")" = 2 ] && [ ! -e "$HOME/Casos" ] && ok "manifiesto general, sin crear casos" || ko "manifiesto general"
expect_ok "sin caso: verify" cti-evidence verify "$work/fuera/nota, \"rara\".txt"

# Alta
for bad in "../x" "a b" ".x" "entregas" "a/b"; do expect_fail "new rechaza \"$bad\"" cti-case new "$bad"; done
expect_fail "new rechaza un TLP inventado" cti-case new caso-1 --tlp azul
expect_ok "new" cti-case new caso-1 --titulo 'Campaña "Ñandú" contra ejemplo.es' --tlp amber+strict --autor "Equipo CTI"
[ -d "$C/evidencias" ] && [ -d "$C/capturas" ] && [ -f "$C/notas/notas.md" ] && [ -f "$C/informe/matriz-ach.md" ] && ok "estructura del caso" || ko "estructura del caso"
[ "$(stat -c %a "$C")" = 700 ] && ok "permisos 700" || ko "permisos 700"
grep -q '^title: "Campaña \\"Ñandú\\" contra ejemplo.es"$' "$C/informe/informe-inteligencia.md" && grep -q '^tlp: "TLP:AMBER+STRICT"$' "$C/informe/informe-inteligencia.md" && ok "informe con título y TLP" || ko "informe con título y TLP"
expect_fail "new no pisa un caso" cti-case new caso-1
expect_fail "export sin contenido" cti-case export

# Evidencias
expect_ok "evidencia de fuera del caso" cti-evidence "$work/fuera/nota, \"rara\".txt" 'dice "hola", y ya'
cmp -s "$work/fuera/nota, \"rara\".txt" "$C/evidencias/nota, \"rara\".txt" && ok "copiada al caso, original intacto" || ko "copiada al caso"
mkdir "$work/fuera/b"; echo dos > "$work/fuera/b/nota, \"rara\".txt"
expect_ok "otra con el mismo nombre" cti-evidence "$work/fuera/b/nota, \"rara\".txt"
[ "$(cat "$C/evidencias/nota, \"rara\".txt")" = uno ] && [ "$(find "$C/evidencias" -name '*.txt' | wc -l)" = 2 ] && ok "no pisa la anterior" || ko "no pisa la anterior"
expect_ok "captura web" cti-evidence url 'https://ejemplo.es/p?a=1' "Perfil público"
[ "$(find "$C/capturas" -name 'page.*' ! -name '*.ots' | wc -l)" = 4 ] && ok "captura dentro del caso" || ko "captura dentro del caso"
! grep -q -- '--no-sandbox' "$HOME/args-chromium" && ok "Chromium conserva su sandbox" || ko "Chromium conserva su sandbox"
[ "$(grep -c '^--user-data-dir=/' "$HOME/args-chromium")" = 2 ] && ok "perfil propio en cada lanzamiento" || ko "perfil propio en cada lanzamiento"
grep '^--user-data-dir=' "$HOME/args-chromium" | cut -d= -f2- | while read -r p; do [ ! -e "$(dirname "$p")" ] || exit 1; done && ok "perfil borrado al terminar" || ko "perfil borrado al terminar"
[ "$(sed -n 's/^--user-agent=//p' "$HOME/args-chromium" | sort -u)" = "$(grep '^Mozilla/' "$HOME/args-wget")" ] && grep -q 'Chrome/99\.0\.0\.0 ' "$HOME/args-wget" && ok "mismo User-Agent en Chromium y wget" || ko "mismo User-Agent en Chromium y wget"
[ "$(wc -l < "$HOME/Evidence/manifest.csv")" = 2 ] && ok "el manifiesto general no cambia" || ko "el manifiesto general no cambia"
! grep -q "$work" "$C/manifiesto.csv" && ok "manifiesto sin rutas del equipo" || ko "manifiesto sin rutas del equipo"
expect_ok "cti-evidence verify en el caso" cti-evidence verify "$C/evidencias/nota, \"rara\".txt"
expect_ok "cti-case verify" cti-case verify
says "cuenta las evidencias" '^7 de 7 evidencias correctas'
echo suelta > "$C/evidencias/suelta.txt"
expect_ok "verify con un fichero suelto" cti-case verify
says "avisa de lo no registrado" 'sin registrar: evidencias/suelta.txt'
rm "$C/evidencias/suelta.txt"
expect_ok "cti-report new en el caso" cti-report new playbook-incidente
[ -n "$(find "$C/informe" -name '*playbook-incidente.md')" ] && ok "documento en informe/" || ko "documento en informe/"

if command -v pandoc >/dev/null 2>&1; then
    # Sin LaTeX: basta con ver qué cabecera recibiría el PDF.
    pandoc --defaults "$CTI_TEMPLATES/pandoc/defaults.yaml" -t latex "$C/informe/informe-inteligencia.md" > "$work/out" 2>&1 || true
    says "PDF: TLP en la cabecera" 'fancyhead\[R\].*TLP:AMBER+STRICT'
    says "PDF: título en la cabecera" 'fancyhead\[L\].*Ñandú'
fi

# STIX
python3 - "$C/informe/informe-inteligencia.md" <<'EDIT'
import re, sys
p = sys.argv[1]; s = open(p).read()
s = re.sub(r"Tres frases:.*", "Ola de correos falsos.", s)
s = s.replace("| dominio | | | T1566.002 |", "\n".join([
    "| dominio | malo[.]ejemplo[.]es | phishing | T1566.002 |", "| ip | 203.0.113.7 | C2 | |",
    r"| url | hxxps://malo[.]ejemplo[.]es/a?b=1\|2 | | T1566 |", "| correo | estafa[@]ejemplo.es | | |",
    "| hash | " + "AB" * 32 + " | dropper | T1204.002 |", "| ip | 999.1.1.1 | errata | |"]))
open(p, "w").write(s)
EDIT
expect_ok "export" cti-case export caso-1 --stix
says "avisa del indicador no reconocido" 'no se exporta: ip 999.1.1.1'
B=$C/informe/caso-1.stix.json
! grep -q "$(id -un)\"\|$(hostname)\"" "$B" && ok "STIX sin usuario ni equipo" || ko "STIX sin usuario ni equipo"
cp "$B" "$work/a.json"
expect_ok "export repetido" cti-case export
python3 - "$work/a.json" "$B" <<'CMP' && ok "mismos identificadores al repetir" || ko "mismos identificadores al repetir"
import json, sys
a, b = ([o["id"] for o in json.load(open(f))["objects"]] for f in sys.argv[1:])
sys.exit(a != b)
CMP
if "$PY" -c 'import stix2, misp_stix_converter' 2>/dev/null; then
    expect_ok "stix2 y misp-stix aceptan el paquete" "$PY" "$CHECK" "$B"
    sed 's/^/      /' "$work/out"
elif [ -n "${CTI_TEST_PYTHON:-}" ]; then ko "faltan stix2 y misp-stix en $PY"
else echo "--    sin stix2 ni misp-stix: no se valida el paquete"; fi
sed -i 's/^tlp: .*/tlp: ""/' "$C/informe/informe-inteligencia.md"
expect_fail "export se niega sin TLP" cti-case export
sed -i 's/^tlp: .*/tlp: "TLP:GREEN"/' "$C/informe/informe-inteligencia.md"

# Cierre
cp "$C/evidencias/nota, \"rara\".txt" "$work/copia"; echo cambio >> "$C/evidencias/nota, \"rara\".txt"
expect_fail "cti-evidence verify detecta el cambio" cti-evidence verify "$C/evidencias/nota, \"rara\".txt"
expect_fail "close se niega con una evidencia alterada" cti-case close
says "dice cuál" '^ALTERADA  evidencias/nota'
cp "$work/copia" "$C/evidencias/nota, \"rara\".txt"
ln -s /etc/passwd "$C/informe/enlace"
expect_ok "close" cti-case close
Z=$(find "$HOME/Casos/entregas" -name 'caso-1-*.zip')
(cd "$HOME/Casos/entregas" && sha256sum -c --quiet ./*.sha256) && ok "hash del ZIP" || ko "hash del ZIP"
mkdir "$work/destino"; python3 -m zipfile -e "$Z" "$work/destino"
(cd "$work/destino/caso-1" && sha256sum -c --quiet SHA256SUMS) && ok "quien lo recibe puede comprobarlo" || ko "quien lo recibe puede comprobarlo"
[ -f "$work/destino/caso-1/SHA256SUMS.ots" ] && [ -f "$work/destino/caso-1/manifiesto.csv" ] && ok "sello y manifiesto en la entrega" || ko "sello y manifiesto en la entrega"
[ ! -e "$work/destino/caso-1/notas" ] && [ ! -e "$work/destino/caso-1/informe/enlace" ] && [ ! -e "$work/destino/caso-1/caso.json" ] && ok "sin notas, enlaces ni datos internos" || ko "sin notas, enlaces ni datos internos"
expect_fail "no se puede usar un caso cerrado" cti-case use caso-1
expect_fail "export no toca un caso cerrado" cti-case export caso-1
expect_ok "export fuera de un caso cerrado" cti-case export caso-1 -o "$work/fuera/x.json"
echo caso-1 > "$HOME/Casos/.activo"
expect_fail "cti-evidence no escribe en un caso cerrado" cti-evidence "$work/copia"
rm "$HOME/Casos/.activo" "$C/informe/enlace"
expect_ok "reopen" cti-case reopen caso-1
touch "$HOME/sin-red"
expect_ok "close sin red y con notas" cti-case close --con-notas
says "avisa de que no hay sello" 'sin sello de tiempo externo'
cti-case reopen caso-1 >/dev/null; CTI_NO_OTS=1 cti-case close >/dev/null
[ "$(find "$HOME/Casos/entregas" -name '*.zip' | wc -l)" = 3 ] && [ ! -e "$C/SHA256SUMS.ots" ] && ok "conserva las entregas anteriores, sin sello viejo" || ko "conserva las entregas anteriores, sin sello viejo"
cti-case new caso-2 >/dev/null; expect_ok "list" cti-case list
says "marca el activo" '^\* caso-2'
expect_ok "use --none" cti-case use --none
expect_ok "vuelve a ~/Evidence" cti-evidence "$work/copia"
[ "$(wc -l < "$HOME/Evidence/manifest.csv")" = 3 ] && ok "manifiesto general otra vez" || ko "manifiesto general otra vez"

# Sin sandbox no se abre la página: se avisa y se guarda lo demás
touch "$HOME/sin-sandbox"
expect_ok "captura sin sandbox disponible" env CTI_EVIDENCE_DIR="$work/fuera/ev" cti-evidence url https://ejemplo.es/
says "avisa de lo que falta" '^AVISO: captura incompleta, ha fallado: PNG PDF$'
says "explica que no hay aislamiento" 'no se ha abierto sin aislamiento'
[ -z "$(find "$work/fuera/ev" -name 'page.p*')" ] && [ -n "$(find "$work/fuera/ev" -name page.warc.gz)" ] && ! grep -q -- '--no-sandbox' "$HOME/args-chromium" && ok "no recurre a --no-sandbox" || ko "no recurre a --no-sandbox"

echo; [ $fails -eq 0 ] && echo "cti-case: todo correcto" || { echo "cti-case: $fails fallos"; exit 1; }
