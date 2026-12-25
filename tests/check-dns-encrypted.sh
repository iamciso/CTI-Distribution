#!/bin/sh
# Prueba "cti-netprofile direct --dns-encrypted" en un Debian trixie arrancado con systemd (contenedor
# privilegiado) con NetworkManager, Tor y dnscrypt-proxy reales. Un contador nftables delata cualquier
# consulta DNS en claro que salga del sistema.
#
# Requiere root, docker e Internet:  sudo tests/check-dns-encrypted.sh
#   CTI_TEST_BASE=imagen   imagen base ya cargada en Docker (por defecto debian:trixie)
#   CTI_TEST_OFFLINE=1     sin salida a los resolvedores: solo cambios de perfil y fallo cerrado
# shellcheck disable=SC2317,SC2329  # funciones invocadas a través de "espera" y trap
set -eu
cd "$(dirname "$0")/.."
[ "$(id -u)" -eq 0 ] || { echo "necesita root: sudo $0" >&2; exit 2; }
BASE=${CTI_TEST_BASE:-debian:trixie}
OFFLINE=${CTI_TEST_OFFLINE:-0}
INC=live-build/config/includes.chroot
CT=cti-dns-prueba-$$
work=$(mktemp -d)
failed=0
trap 'docker rm -f $CT >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
trap 'exit 130' INT TERM

en() { docker exec "$CT" "$@"; }
sh_en() { docker exec "$CT" sh -c "$1"; }
espera() {   # espera si|no DESCRIPCIÓN ORDEN...
    want=$1; desc=$2; shift 2
    if "$@" > "$work/salida" 2>&1; then got=si; else got=no; fi
    if [ "$got" = "$want" ]; then
        printf '  OK    %s\n' "$desc"
    else
        printf '  FALLO %s (esperado: %s, obtenido: %s)\n' "$desc" "$want" "$got"
        sed 's/^/        /' "$work/salida" | tail -n 15
        failed=1
    fi
}
dns_es() { sh_en "grep -qx 'nameserver $1' /etc/resolv.conf"; }
activo() { sh_en "systemctl is-active -q $1"; }
testigo_a_cero() { en nft reset counters >/dev/null; }
sin_dns_en_claro() { sh_en "nft list counter inet testigo claro | grep -q 'packets 0 '"; }

# --- Imagen con lo mismo que instala la ISO ------------------------------------------------------
mkdir -p "$work/ctx/files"
for f in etc/dnscrypt-proxy etc/systemd/system/cti-dnscrypt.service etc/nftables.conf \
    usr/local/bin/cti-netprofile usr/local/bin/cti-netcheck opt/cti/netprofile/torrc; do
    mkdir -p "$work/ctx/files/$(dirname "$f")"
    cp -R "$INC/$f" "$work/ctx/files/$f"
done
chmod 0755 "$work"/ctx/files/usr/local/bin/*
cat > "$work/ctx/arranque.sh" <<'INIT'
#!/bin/sh
# Docker monta su propio resolv.conf: se quita para que lo gestione NetworkManager como en la ISO.
umount /etc/resolv.conf 2>/dev/null
exec /sbin/init
INIT
cat > "$work/ctx/Dockerfile" <<DOCKER
FROM $BASE
RUN command -v nmcli >/dev/null && command -v dnscrypt-proxy >/dev/null && command -v tor >/dev/null || \
    { apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
    systemd systemd-sysv udev dbus network-manager nftables dnscrypt-proxy bind9-dnsutils iproute2 conntrack \
    tor ethtool curl jq ca-certificates >/dev/null; }
COPY files/ /
COPY arranque.sh /arranque.sh
# NetworkManager ignora por regla de udev las interfaces veth de los contenedores; aquí hace falta que no
RUN mkdir -p /etc/udev/rules.d && : > /etc/udev/rules.d/85-nm-unmanaged.rules
RUN chmod 0755 /arranque.sh && { tor-instance-create ctidistro || true; } \
    && install -m 0644 /opt/cti/netprofile/torrc /etc/tor/instances/ctidistro/torrc \
    && systemctl disable tor tor@ctidistro dnscrypt-proxy.service dnscrypt-proxy.socket dnscrypt-proxy-resolvconf.service
CMD ["/arranque.sh"]
DOCKER
docker build -q -t cti-dns-prueba "$work/ctx" >/dev/null

arranca_red() {
    i=0
    until sh_en 'nmcli -t general status' >/dev/null 2>&1; do
        i=$((i + 1)); [ $i -lt 40 ] || { echo "el contenedor no arranca" >&2; docker logs "$CT" 2>&1 | tail -20 >&2; exit 1; }
        sleep 0.5
    done
    docker exec -i "$CT" nft -f - <<'NFT'
table inet testigo {
    counter claro {}
    chain salida {
        type filter hook output priority -300; policy accept;
        oifname != "lo" meta l4proto { tcp, udp } th dport 53 counter name "claro"
    }
}
NFT
}
if [ "$(stat -fc %T /sys/fs/cgroup)" = cgroup2fs ]; then cg="--cgroupns=private"; else cg="--cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw -e SYSTEMD_CGROUP_ENABLE_LEGACY_FORCE=1"; fi
# shellcheck disable=SC2086
docker run -d --name "$CT" --privileged $cg --tmpfs /run --tmpfs /tmp cti-dns-prueba >/dev/null
arranca_red
ip4=$(sh_en "ip -4 -o addr show eth0 | awk '{print \$4}'")
gw=$(sh_en "ip -4 route show default | awk '{print \$3; exit}'")
sh_en "nmcli device set eth0 managed yes; nmcli connection add type ethernet con-name red ifname eth0 \
    ipv4.method manual ipv4.addresses $ip4 ipv4.gateway $gw ipv4.dns 1.1.1.1 ipv6.method disabled && \
    nmcli connection up red" > "$work/salida" 2>&1 || { cat "$work/salida"; exit 1; }

echo ">>> estado inicial"
espera si "el DNS es el de la red" dns_es 1.1.1.1
espera no "dnscrypt-proxy del paquete no escucha" sh_en 'ss -Hlun | grep -q 127.0.2.1:53'
sh_en 'dig +time=1 +tries=1 @1.1.1.1 example.com' >/dev/null 2>&1 || true
espera no "el contador detecta una consulta en claro (control)" sin_dns_en_claro

echo ">>> direct --dns-encrypted"
testigo_a_cero
if [ "$OFFLINE" = 1 ]; then
    espera no "sin resolvedores accesibles, avisa con error" en cti-netprofile direct --dns-encrypted
else
    espera si "el perfil se activa" en cti-netprofile direct --dns-encrypted
    espera si "el sistema resuelve nombres" en getent ahostsv4 www.debian.org
    espera si "cti-netcheck dice que el DNS va cifrado" sh_en "cti-netcheck | grep 'DNS cifrado: SI'"
    espera no "los nombres locales no se envían fuera" sh_en 'dig +short +time=3 @127.0.2.1 router.lan | grep -q .'
    for srv in quad9-sin-filtro mullvad-sin-filtro; do
        sh_en "sed -e \"s/^server_names.*/server_names = ['$srv']/\" -e 's/127.0.2.1:53/127.0.3.1:5300/' /etc/dnscrypt-proxy/ctidistro.toml > /tmp/$srv.toml"
        docker exec -d "$CT" dnscrypt-proxy -config "/tmp/$srv.toml"
        espera si "responde $srv" sh_en 'for i in 1 2 3 4 5 6 7 8; do dig +short +time=2 +tries=1 -p 5300 @127.0.3.1 www.debian.org | grep -q . && exit 0; sleep 1; done; exit 1'
        sh_en "pkill -f /tmp/$srv.toml || kill \$(pidof dnscrypt-proxy | tr ' ' '\n' | grep -vx \$(systemctl show -P MainPID cti-dnscrypt))" >/dev/null 2>&1 || true
        sleep 1
    done
fi
espera si "resolv.conf apunta al DNS cifrado" dns_es 127.0.2.1
espera si "ni una consulta DNS en claro" sin_dns_en_claro
en systemctl restart NetworkManager; sleep 2
espera si "NetworkManager no lo pisa al reiniciarse" dns_es 127.0.2.1

echo ">>> cambio a tor"
en cti-netprofile tor >/dev/null 2>&1 || true
espera no "el DNS cifrado se detiene" activo cti-dnscrypt
espera si "el DNS pasa a Tor" dns_es 127.0.0.1
espera no "tor no admite --dns-encrypted" en cti-netprofile tor --dns-encrypted

echo ">>> resolvedores bloqueados (portal cautivo, censura)"
en nft add table inet corte
en nft 'add chain inet corte o { type filter hook output priority 0; }'
en nft 'add rule inet corte o ip daddr { 9.9.9.10, 194.242.2.2 } drop'
testigo_a_cero
espera no "avisa con error" en cti-netprofile direct --dns-encrypted
espera no "no resuelve" sh_en 'timeout 5 getent ahostsv4 www.debian.org'
espera si "ni una consulta DNS en claro" sin_dns_en_claro
en nft delete table inet corte

echo ">>> vuelta a direct"
espera si "direct" en cti-netprofile direct
espera si "recupera el DNS de la red" dns_es 1.1.1.1
espera no "el DNS cifrado se detiene" activo cti-dnscrypt

echo ">>> reinicio con el perfil tor puesto"
en cti-netprofile tor >/dev/null 2>&1 || true
espera si "el DNS era el de Tor" dns_es 127.0.0.1
docker restart -t 5 "$CT" >/dev/null
arranca_red; sleep 2
espera si "arranca en direct" sh_en 'test ! -e /run/cti-netprofile/profile'
espera si "arranca con el DNS de la red" dns_es 1.1.1.1

exit $failed
