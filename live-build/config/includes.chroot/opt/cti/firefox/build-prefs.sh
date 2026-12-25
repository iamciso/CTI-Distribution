#!/bin/sh
# Une arkenfox y los ajustes propios en /etc/firefox-esr/ctidistro.js (valores por defecto del sistema).
# Lo ejecuta el hook 0350; repetir con sudo si se edita uno de los dos ficheros de este directorio.
set -eu
dir=$(dirname "$0")
out=${1:-/etc/firefox-esr/ctidistro.js}
{
    echo "// Generado por /opt/cti/firefox/build-prefs.sh. No editar: se cambia en ctidistro-overrides.js."
    grep '^user_pref(' "$dir/arkenfox-user.js" | grep -v '_user.js.parrot' | sed 's/^user_pref(/pref(/'
    grep '^pref(' "$dir/ctidistro-overrides.js"
} > "$out"
chmod 0644 "$out"
[ "$(grep -c '^pref(' "$out")" -gt 100 ] || { echo "ERROR: $out incompleto" >&2; exit 1; }
