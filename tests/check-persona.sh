#!/bin/sh
# shellcheck disable=SC2015  # ok() nunca falla: "cond && ok || ko" equivale a if/else
# Prueba funcional de cti-persona sin red ni Firefox: HOME temporal, navegador y curl simulados y
# perfil de red simulado mediante CTI_NETPROFILE_STATE. Requiere jq.
set -eu
cd "$(dirname "$0")/.."
if [ "$(id -u)" -eq 0 ]; then
    echo "Ejecuta este test como usuario normal: cti-persona se niega a abrir identidades como root." >&2
    exit 2
fi
CP=$PWD/live-build/config/includes.chroot/usr/local/bin/cti-persona

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export HOME="$work/home" XDG_DATA_HOME="$work/home/.local/share"
mkdir -p "$HOME" "$work/bin"
export CTI_NETPROFILE_STATE="$work/profile"
export CTI_PERSONA_BROWSER="$work/bin/fake-firefox"
unset DISPLAY WAYLAND_DISPLAY

cat > "$work/bin/fake-firefox" <<'STUB'
#!/bin/sh
echo "$@" > "$HOME/browser-args"
STUB
cat > "$work/bin/curl" <<'STUB'
#!/bin/sh
cat "$HOME/fake-egress.json" 2>/dev/null
STUB
chmod +x "$work/bin/fake-firefox" "$work/bin/curl"
PATH="$work/bin:$PATH"; export PATH

fails=0
ok() { printf 'OK    %s\n' "$1"; }
ko() { printf 'FALLO %s\n' "$1"; fails=$((fails + 1)); }
expect_ok() { d=$1; shift; if "$@" >"$work/out" 2>&1; then ok "$d"; else ko "$d"; sed 's/^/      /' "$work/out"; fi; }
expect_fail() { d=$1; shift; if "$@" >"$work/out" 2>&1; then ko "$d (debía fallar)"; sed 's/^/      /' "$work/out"; else ok "$d"; fi; }

P=$XDG_DATA_HOME/cti/personas/ana-osint

expect_fail "new sin --net exige elegir red" sh "$CP" new ana-osint
expect_fail "new rechaza nombres no válidos" sh "$CP" new "Ana Osint" --net vpn
expect_fail "new rechaza redes desconocidas" sh "$CP" new ana-osint --net wifi
expect_ok   "new crea la identidad" sh "$CP" new ana-osint --net vpn --no-vault </dev/null
[ -f "$P/firefox/user.js" ] && ok "perfil de Firefox con user.js" || ko "perfil de Firefox con user.js"
grep -q 'media.peerconnection.enabled", false' "$P/firefox/user.js" && ok "WebRTC desactivado" || ko "WebRTC desactivado"
grep -q "browser.download.dir\", \"$P/downloads\"" "$P/firefox/user.js" && ok "descargas propias" || ko "descargas propias"
[ -f "$XDG_DATA_HOME/applications/cti-persona-ana-osint.desktop" ] && ok "lanzador en el menú" || ko "lanzador en el menú"
[ "$(stat -c %a "$P")" = 700 ] && ok "permisos 700 en los datos" || ko "permisos 700 en los datos"
expect_fail "new no sobrescribe una identidad existente" sh "$CP" new ana-osint --net tor --no-vault

echo direct > "$CTI_NETPROFILE_STATE"
expect_fail "open se niega si el perfil de red no coincide" sh "$CP" open ana-osint
[ ! -e "$HOME/browser-args" ] && ok "el navegador no se lanzó" || ko "el navegador no se lanzó"

echo vpn > "$CTI_NETPROFILE_STATE"
echo '{"IsTor":false,"IP":"203.0.113.10"}' > "$HOME/fake-egress.json"
expect_ok "open con el perfil correcto" sh "$CP" open ana-osint
grep -q -- "--no-remote --profile $P/firefox" "$HOME/browser-args" && ok "Firefox con el perfil de la identidad" || ko "Firefox con el perfil de la identidad"
grep -q ',abierta,vpn,203.0.113.10,no,' "$P/journal.csv" && ok "diario con red e IP de salida" || ko "diario con red e IP de salida"
grep -q ',cerrada,' "$P/journal.csv" && ok "diario registra el cierre" || ko "diario registra el cierre"

expect_ok "set cambia la red" sh "$CP" set ana-osint --net tor
grep -q ',red-cambiada,.*de vpn a tor' "$P/journal.csv" && ok "cambio de red en el diario" || ko "cambio de red en el diario"
echo tor > "$CTI_NETPROFILE_STATE"
expect_fail "open tor se niega si la salida no es Tor" sh "$CP" open ana-osint
echo '{"IsTor":true,"IP":"185.220.101.1"}' > "$HOME/fake-egress.json"
expect_ok "open tor con salida por Tor" sh "$CP" open ana-osint

expect_ok "note añade al diario" sh "$CP" note ana-osint 'Alta en foro "ejemplo", verificación por SMS'
grep -q '"Alta en foro ""ejemplo"", verificación por SMS"' "$P/journal.csv" && ok "nota escapada en CSV" || ko "nota escapada en CSV"
expect_ok "list" sh "$CP" list
grep -Eq '^ana-osint +tor +.* 2$' "$work/out" && ok "list cuenta dos sesiones" || { ko "list cuenta dos sesiones"; cat "$work/out"; }
expect_ok "show" sh "$CP" show ana-osint
expect_fail "show de una identidad inexistente" sh "$CP" show nadie
expect_fail "delete exige terminal" sh "$CP" delete ana-osint </dev/null

echo
echo "Fallos: $fails"
[ "$fails" -eq 0 ]
