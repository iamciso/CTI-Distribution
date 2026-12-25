#!/bin/sh
# Prueba con Docker real que el cortafuegos y los perfiles de cti-netprofile tratan bien a los
# contenedores: tienen salida cuando deben, nunca se saltan el kill switch y no quedan expuestos.
#
# No toca la red ni el Docker del equipo: monta un "equipo" y una "Internet" en espacios de red
# propios (ip netns) y arranca un dockerd aparte. Requiere root, docker, nftables, conntrack y
# busybox-static:  sudo tests/check-docker-firewall.sh
# shellcheck disable=SC2086,SC2317,SC2329  # funciones invocadas a través de "espera" y trap
set -eu
cd "$(dirname "$0")/.."
[ "$(id -u)" -eq 0 ] || { echo "necesita root: sudo $0" >&2; exit 2; }
for c in dockerd docker nft ip conntrack busybox nsenter; do
    command -v "$c" >/dev/null 2>&1 || { echo "falta $c" >&2; exit 2; }
done

INC=live-build/config/includes.chroot
NP=$INC/usr/local/bin/cti-netprofile
HOST=ctifw-host
WAN=ctifw-wan
WEB=198.51.100.80          # servidor en la "Internet" simulada
HOST_IP=203.0.113.2        # el equipo en su red local
GW_IP=203.0.113.1          # puerta de enlace, que también hace de extremo del túnel
TOR_UID=4242
work=$(mktemp -d)
dockerd_pid=""
web_pid=""
failed=0

in_host() { nsenter --net=/run/netns/$HOST "$@"; }
in_wan() { nsenter --net=/run/netns/$WAN "$@"; }
dk() { docker -H "unix://$work/docker.sock" "$@"; }

cleanup() {
    [ -S "$work/docker.sock" ] && dk ps -aq 2>/dev/null | while read -r id; do dk rm -f "$id" >/dev/null 2>&1; done
    if [ -n "$dockerd_pid" ]; then
        kill "$dockerd_pid" 2>/dev/null || true
        wait "$dockerd_pid" 2>/dev/null || true
    fi
    [ -n "$web_pid" ] && kill "$web_pid" 2>/dev/null
    ip netns del $HOST 2>/dev/null
    ip netns del $WAN 2>/dev/null
    if [ "$failed" -eq 0 ]; then rm -rf "$work"; else echo "Registro de dockerd: $work/dockerd.log"; fi
}
trap 'cleanup || true' EXIT
trap 'exit 130' INT TERM

# espera RESULTADO DESCRIPCIÓN ORDEN...   (RESULTADO: si | no)
espera() {
    want=$1; desc=$2; shift 2
    if "$@" >/dev/null 2>&1; then got=si; else got=no; fi
    if [ "$got" = "$want" ]; then
        printf '  OK    %s\n' "$desc"
    else
        printf '  FALLO %s (esperado: %s, obtenido: %s)\n' "$desc" "$want" "$got"
        failed=1
    fi
}
perfil() { in_host sh "$NP" render "$@" | in_host nft -f -; in_host conntrack -F >/dev/null 2>&1 || true; }

fetch="busybox wget -q -T 2 -O -"
desde_contenedor() { dk exec "$1" $fetch "$2"; }
desde_equipo() { in_host $fetch "$1"; }
desde_lan() { in_wan $fetch "$1"; }

# --- Red simulada -----------------------------------------------------------------------------
ip netns add $HOST
ip netns add $WAN
ip link add eth0 netns $HOST type veth peer name lan0 netns $WAN
ip link add tun0 netns $HOST type veth peer name tun0 netns $WAN
ip -n $HOST link set lo up
ip -n $WAN link set lo up
ip -n $WAN addr add $WEB/32 dev lo
ip -n $HOST addr add $HOST_IP/24 dev eth0
ip -n $WAN addr add $GW_IP/24 dev lan0
ip -n $HOST addr add 10.99.0.2/24 dev tun0
ip -n $WAN addr add 10.99.0.1/24 dev tun0
ip -n $HOST link set eth0 up
ip -n $WAN link set lan0 up
ip -n $WAN link set tun0 up
ip -n $HOST route add default via $GW_IP metric 100
mkdir "$work/www"
echo hola > "$work/www/index.html"
# nsenter directo (no la función) para que $! sea el proceso real y se pueda parar al acabar
nsenter --net=/run/netns/$WAN busybox httpd -f -p $WEB:80 -h "$work/www" >/dev/null 2>&1 &
web_pid=$!

# --- Cortafuegos de la imagen y Docker, en el orden del arranque real ---------------------------
in_host nft -f $INC/etc/nftables.conf
nsenter --net=/run/netns/$HOST dockerd -H "unix://$work/docker.sock" --data-root "$work/data" --exec-root "$work/exec" \
    --pidfile "$work/docker.pid" > "$work/dockerd.log" 2>&1 &
dockerd_pid=$!
i=0
until dk info >/dev/null 2>&1; do
    i=$((i + 1))
    if [ $i -gt 60 ] || ! kill -0 "$dockerd_pid" 2>/dev/null; then
        tail -n 30 "$work/dockerd.log" >&2; failed=1; exit 1
    fi
    sleep 1
done
mkdir -p "$work/root/bin"
cp "$(command -v busybox)" "$work/root/bin/busybox"
ln -s busybox "$work/root/bin/sh"
echo contenedor > "$work/root/index.html"
tar -C "$work/root" -c . | dk import - cti-prueba >/dev/null
dk network create plataforma >/dev/null                       # como hace docker compose (br-XXXX)
dk run -d --name simple cti-prueba /bin/busybox sleep 3600 >/dev/null
dk run -d --name web --network plataforma -p 8080:80 cti-prueba /bin/busybox httpd -f -p 80 -h / >/dev/null
dk run -d --name app --network plataforma cti-prueba /bin/busybox sleep 3600 >/dev/null
WEB_CT=$(dk inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' web)

# --- Comprobaciones ---------------------------------------------------------------------------
comunes() {
    espera si "contenedor -> contenedor de la misma red" desde_contenedor app "http://$WEB_CT/"
    espera si "el analista abre la plataforma en 127.0.0.1:8080" desde_equipo http://127.0.0.1:8080/
    espera no "la red local NO llega al puerto publicado" desde_lan "http://$HOST_IP:8080/"
}

echo ">>> perfil direct"
perfil direct
espera si "el equipo sale a Internet" desde_equipo "http://$WEB/"
espera si "contenedor en docker0 sale a Internet" desde_contenedor simple "http://$WEB/"
espera si "contenedor de compose sale a Internet" desde_contenedor app "http://$WEB/"
comunes

echo ">>> perfil vpn, túnel activo"
ip -n $HOST link set tun0 up
ip -n $HOST route add default via 10.99.0.1 metric 10
perfil vpn --iface tun0 --endpoint $GW_IP
espera si "el equipo sale por el túnel" desde_equipo "http://$WEB/"
espera si "contenedor sale por el túnel" desde_contenedor app "http://$WEB/"
comunes

echo ">>> perfil vpn, túnel caído (kill switch)"
ip -n $HOST link set tun0 down
espera no "el equipo NO sale por la red física" desde_equipo "http://$WEB/"
espera no "contenedor en docker0 NO sale por la red física" desde_contenedor simple "http://$WEB/"
espera no "contenedor de compose NO sale por la red física" desde_contenedor app "http://$WEB/"
comunes

echo ">>> perfil tor"
perfil tor --tor-uid $TOR_UID
espera no "contenedor en docker0 NO sale sin Tor" desde_contenedor simple "http://$WEB/"
espera no "contenedor de compose NO sale sin Tor" desde_contenedor app "http://$WEB/"
comunes

echo ">>> recarga del cortafuegos base con el kill switch puesto"
in_host nft -f $INC/etc/nftables.conf
espera si "el kill switch sobrevive a la recarga" in_host nft list table inet ctidistro_killswitch
espera no "contenedor sigue sin salir" desde_contenedor app "http://$WEB/"

echo ">>> vuelta a direct"
perfil direct
espera si "contenedor vuelve a salir a Internet" desde_contenedor app "http://$WEB/"

exit $failed
