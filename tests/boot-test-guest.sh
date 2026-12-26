#!/bin/bash
# Comprobaciones dentro de la ISO recién arrancada. Las lanza boot-test.sh como root; el resultado sale por un puerto
# serie virtual, sin usar la red.
P=/dev/virtio-ports
until [ -e $P/cti.diario ]; do sleep 0.2; done
exec > $P/cti.resultado 2>&1
fails=0
check() {   # check TEXTO ORDEN...   la salida solo se enseña si falla
    local text=$1 log; shift
    if log=$("$@" 2>&1); then echo "  OK    $text"; else
        echo "  FALLO $text"; printf '%s\n' "$log" | tail -n 25 | sed 's/^/          /'; fails=$((fails + 1)); fi
}
U=analyst
as_user() {     # dentro de la sesión gráfica
    local id; id=$(id -u $U)
    (cd /home/$U && exec runuser -u $U -- env -i HOME=/home/$U USER=$U LOGNAME=$U LANG=es_ES.UTF-8 \
        PATH=/usr/local/bin:/usr/bin:/bin:/usr/local/games:/usr/games XDG_RUNTIME_DIR="/run/user/$id" \
        DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$id/bus" XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=GNOME \
        WAYLAND_DISPLAY=wayland-0 "$@")
}
finish() { { journalctl -b --no-pager -k -g 'segfault|general protection|oom-kill|traps:'; journalctl -b --no-pager -p warning; } > $P/cti.diario; echo "FIN $fails"; }

# No basta con que exista el proceso: la sesión tiene que estar completa y GNOME Shell, dibujado y contestando.
desktop() {
    shell=$(pgrep -u $U -x gnome-shell) && [ "$(as_user gdbus call --session --dest org.gnome.SessionManager \
        --object-path /org/gnome/SessionManager --method org.gnome.SessionManager.IsSessionRunning)" = "(true,)" ] \
        && as_user gdbus call --session --dest org.gnome.Shell --object-path /org/gnome/Shell \
            --method org.freedesktop.DBus.Properties.Get org.gnome.Shell OverviewActive
}
until desktop >/dev/null 2>&1; do
    if [ $SECONDS -gt $((CTI_BOOT_TIMEOUT * 2 / 3)) ]; then
        echo "  FALLO no aparece el escritorio"; systemctl list-jobs --no-pager; loginctl --no-pager; fails=1; finish; exit
    fi
    sleep 2
done
echo "  OK    escritorio con sesión automática ($(cut -d. -f1 /proc/uptime) s desde el arranque)"

services() {
    timeout $((CTI_BOOT_TIMEOUT / 6)) systemctl is-system-running --wait
    local failed; failed=$(systemctl list-units --failed --plain --no-legend --no-pager; as_user systemctl --user list-units --failed --plain --no-legend --no-pager)
    [ -z "$failed" ] || { echo "$failed"; return 1; }
}
check "ningún servicio falla" services
smoke() {
    local missing; missing=$(as_user cti-smoke-test | tee /run/smoke.txt | sed -n 's/^FALTA //p')
    for t in ${CTI_BOOT_IGNORE//,/ }; do missing=$(printf '%s\n' "$missing" | grep -vx "$t"); done
    grep -q '^Herramientas ausentes' /run/smoke.txt && [ -z "$missing" ] && return
    echo "faltan: ${missing//$'\n'/ }"; sed -n '/^Herramientas ausentes/,$p' /run/smoke.txt; return 1
}
check "cti-smoke-test" smoke
inventory() {
    as_user cti-inventory > /run/inventario.json && jq -e '(.debian | length) > 1000 and (.pipx | length) > 0 and (.go | length) > 0' \
        /run/inventario.json && cat /run/inventario.json > $P/cti.inventario
}
check "inventario de herramientas" inventory
check "zona sucia aislada (cti-dirty selftest)" as_user cti-dirty selftest
check "contenedores sin root" as_user podman unshare true
shortcut() { as_user gsettings get org.gnome.settings-daemon.plugins.media-keys.custom-keybinding:/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/cti-panic/ binding | grep BackSpace; }
check "atajo del apagado de emergencia configurado" shortcut
panic() { local plan; plan=$(as_user cti-panic --dry-run) || return 1; echo "$plan"; ! grep -q AVISO <<< "$plan"; }
check "cti-panic no necesita contraseña" panic
offline() {
    as_user cti-offline cyberchef || return 1
    for _ in {1..120}; do pgrep -u $U -f firefox >/dev/null && break; sleep 1; done
    pgrep -u $U -f firefox && curl -fsS http://127.0.0.1:8449/cyberchef/ | grep -q CyberChef
}
check "cti-offline abre CyberChef en Firefox" offline
sleep $((CTI_BOOT_TIMEOUT / 40))    # que le dé tiempo a dibujarse para la captura
stable() { [ "$(pgrep -u $U -x gnome-shell)" = "$shell" ] || { journalctl -b --no-pager -o cat -g 'segfault|status=11/SEGV|dumped core'; return 1; }; }
check "el escritorio sigue en pie, sin haberse reiniciado" stable
echo ">>> cti-netcheck (informativo: depende de la red de quien ejecuta la prueba)"
as_user cti-netcheck | sed 's/^/      /'
finish
# Tras FIN, boot-test.sh pulsa el atajo; esto deja constancia de que ha sido cti-panic quien apaga.
dmesg --follow-new | grep --line-buffered cti-panic
