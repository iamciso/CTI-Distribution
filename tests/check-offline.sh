#!/bin/sh
# Instala de verdad lo que lista offline-tools.txt (descarga unos 150 MB) y lo usa sin red con el Firefox de la ISO.
# Escribe en /etc/firefox: ejecutar como root en un contenedor desechable con firefox-esr, python3, curl, git,
# unzip, pandoc e iproute2.   CTI_TEST_ROOT=CARPETA reutiliza una instalación; CTI_TEST_SHOTS=CARPETA guarda capturas.
set -eu
cd "$(dirname "$0")/.."
INC=$PWD/live-build/config/includes.chroot
[ "$(id -u)" -eq 0 ] || { echo "necesita root en un contenedor desechable" >&2; exit 2; }
fails=0
ok() { printf 'OK    %s\n' "$1"; }
ko() { printf 'FALLO %s\n' "$1"; fails=$((fails + 1)); }

if [ "${1:-}" != --sin-red ]; then
    work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
    export CTI_ROOT="${CTI_TEST_ROOT:-$work/cti}" PYTHONDONTWRITEBYTECODE=1
    if [ -z "${CTI_TEST_ROOT:-}" ]; then
        mkdir -p "$CTI_ROOT"
        cp -R "$INC/opt/cti/manifests" "$INC/opt/cti/templates" docs "$CTI_ROOT/"
        sh "$INC/opt/cti/lib/install-offline.sh"
        [ ! -e "$CTI_ROOT/manifests/offline-failed.txt" ] || { cat "$CTI_ROOT/manifests/offline-failed.txt"; exit 1; }
    fi
    # Un fichero que no es el esperado no sustituye al que había, y queda anotado.
    mkdir -p "$work/malo/manifests" "$work/malo/data"; echo bueno > "$work/malo/data/capec.json"
    grep '^data/capec' "$INC/opt/cti/manifests/offline-tools.txt" | sed 's/[0-9a-f]\{8\}$/00000000/' > "$work/malo/manifests/offline-tools.txt"
    CTI_ROOT=$work/malo sh "$INC/opt/cti/lib/install-offline.sh" >/dev/null 2>&1
    if [ "$(cat "$work/malo/data/capec.json")" = bueno ] && grep -q '^capec.json' "$work/malo/manifests/offline-failed.txt"
    then ok "rechaza un fichero con otro hash"; else ko "rechaza un fichero con otro hash"; fi

    mkdir -p /etc/firefox/policies "$work/perfil" "$work/home"
    cp "$INC/etc/firefox/policies/policies.json" /etc/firefox/policies/
    sh "$INC/opt/cti/firefox/build-prefs.sh" /etc/firefox-esr/ctidistro.js
    export WORK="$work" HOME="$work/home" CTI_DATA_DIR="$work/home/cti-data"
    # shellcheck disable=SC2016  # $0 lo expande el sh interior
    unshare -n sh -c 'ip link set lo up && exec "$0" --sin-red' "$PWD/tests/check-offline.sh" || fails=1
    if command -v desktop-file-validate >/dev/null; then
        sed "s#Path(\"/opt/cti/menu#Path(\"$INC/opt/cti/menu#; s#Path(\"/\(usr\|etc\)#Path(\"$work/menu/\1#g" \
            "$INC/opt/cti/menu/generate-menu.py" > "$work/menu.py"
        python3 "$work/menu.py" >/dev/null
        if grep -qx 'Exec=cti-offline cyberchef' "$work/menu/usr/share/applications/cti-cyberchef.desktop" \
            && desktop-file-validate --no-hints "$work/menu/usr/share/applications/"*.desktop
        then ok "lanzadores del menú"; else ko "lanzadores del menú"; fi
    fi
    echo
    [ $fails -eq 0 ] || { echo "sin conexión: hay fallos"; exit 1; }
    echo "sin conexión: todo correcto"
    exit
fi

# --- Desde aquí no hay más red que 127.0.0.1 ---
PATH="$INC/usr/local/bin:$PATH"
cti-feeds "$CTI_DATA_DIR" > "$WORK/feeds" 2>/dev/null
if [ "$(grep -c 'copia de la imagen' "$WORK/feeds")" = 4 ] && cmp -s "$CTI_ROOT/data/capec.json" "$CTI_DATA_DIR/capec.json" \
    && [ ! -e "$CTI_DATA_DIR/.updated" ]; then ok "cti-feeds sin red usa los catálogos de la imagen"; else ko "cti-feeds sin red"; cat "$WORK/feeds"; fi
rm "${CTI_DATA_DIR:?}"/*
printf '{"objects":[{"type":"x-mitre-collection","x_mitre_version":"99.1","modified":"2099-01-01T00:00:00Z","x_mitre_contents":[]}]}' \
    > "$CTI_DATA_DIR/attack-ics.json"
printf '{"objects":[{"type":"x-mitre-collection","x_mitre_version":"1.0","modified":"2018-01-01T00:00:00Z","x_mitre_contents":[]}]}' \
    > "$CTI_DATA_DIR/attack-mobile.json"
cti-offline list > "$WORK/lista"
if grep -q "^attack-ics.json *99.1 .*$CTI_DATA_DIR" "$WORK/lista" && grep -q "^attack-mobile.json .*$CTI_ROOT" "$WORK/lista"
then ok "usa el catálogo más reciente"; else ko "usa el catálogo más reciente"; cat "$WORK/lista"; fi
rm "${CTI_DATA_DIR:?}"/*

cti-offline serve & srv=$!
firefox-esr --headless --marionette --remote-allow-system-access --no-remote --profile "$WORK/perfil" >"$WORK/firefox.log" 2>&1 & ff=$!
i=0; until curl -s -o /dev/null http://127.0.0.1:8449/; do i=$((i + 1)); [ $i -lt 50 ] || { ko "el servidor no arranca"; exit 1; }; sleep 0.2; done
mkdir -p "${CTI_TEST_SHOTS:-$WORK/capturas}"
timeout 180 python3 tests/check-offline.py 2828 "${CTI_TEST_SHOTS:-$WORK/capturas}" || fails=1
kill $srv $ff 2>/dev/null || true
[ $fails -eq 0 ]
