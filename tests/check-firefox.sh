#!/bin/sh
# Arranca el Firefox ESR de Debian con la configuración de la ISO y comprueba lo que aplica de verdad:
# políticas, arkenfox, ajustes propios y extensiones descargadas de addons.mozilla.org.
# Escribe en /etc/firefox y /etc/firefox-esr: ejecutar como root en un contenedor desechable con
# firefox-esr, python3 y jq.   CTI_TEST_OFFLINE=1 omite las extensiones.
set -eu
cd "$(dirname "$0")/.."
INC=live-build/config/includes.chroot
[ "$(id -u)" -eq 0 ] || { echo "necesita root en un contenedor desechable" >&2; exit 2; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p /etc/firefox/policies
cp "$INC/etc/firefox/policies/policies.json" /etc/firefox/policies/
sh "$INC/opt/cti/firefox/build-prefs.sh" /etc/firefox-esr/ctidistro.js

lee() {   # lee PERFIL ESPERA_EXTENSIONES IDS...
    p=$1; shift
    HOME="$work" timeout 150 firefox-esr --headless --marionette --remote-allow-system-access --no-remote \
        --profile "$p" > "$work/firefox.log" 2>&1 &
    rc=0
    python3 tests/check-firefox.py 2828 "$@" > "$work/salida" || rc=1
    wait || true
    grep -v '^sanitizeOnShutdown' "$work/salida" || true
    return $rc
}
failed=0
echo ">>> perfil nuevo"
mkdir "$work/normal"
if [ "${CTI_TEST_OFFLINE:-0}" = 1 ]; then ids=""; else ids=$(jq -r '.policies.ExtensionSettings | keys[]' "$INC/etc/firefox/policies/policies.json"); fi
# shellcheck disable=SC2086  # lista de identificadores
lee "$work/normal" 60 $ids || failed=1
if grep -q '^sanitizeOnShutdown True' "$work/salida"; then echo "  OK    borra las cookies al cerrar"; else echo "  FALLO no borra las cookies al cerrar"; failed=1; fi

echo ">>> identidad de cti-persona"
export XDG_DATA_HOME="$work/datos"
HOME="$work" sh "$INC/usr/local/bin/cti-persona" new prueba --net vpn --no-vault </dev/null >"$work/new" 2>&1 || { cat "$work/new"; exit 1; }
lee "$XDG_DATA_HOME/cti/personas/prueba/firefox" 0 || failed=1
if grep -q '^sanitizeOnShutdown False' "$work/salida"; then echo "  OK    conserva las sesiones de la identidad"; else echo "  FALLO la identidad perdería sus sesiones"; failed=1; fi
exit $failed
