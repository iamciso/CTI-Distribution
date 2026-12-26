#!/bin/sh
# Prueba las plataformas con Podman sin root como en la ISO: sesión systemd de un usuario normal, "docker
# compose" sobre podman.socket, y el cortafuegos y los perfiles de cti-netprofile reales.
#
# La red es simulada (un espacio de red hace de Internet), así que no sale nada del equipo de pruebas.
# Requiere root y docker, que solo se usa para arrancar un Debian trixie desechable:
#   sudo tests/check-podman.sh           CTI_TEST_BASE=imagen   imagen base (por defecto debian:trixie)
#   sudo tests/check-podman.sh --plataforma NOMBRE   en su lugar, arranca de verdad esa plataforma con cti-stack
#                                                    (usa Internet; varios GB de imágenes)
# "--dentro" ejecuta las comprobaciones en el sistema actual; solo para un sistema desechable.
# shellcheck disable=SC2086,SC2317,SC2329  # funciones invocadas a través de "espera" y trap
set -eu

if [ "${1:-}" != --dentro ]; then
    [ "${1:-}" != --plataforma ] || STACK=${2:?falta el nombre de la plataforma}
    cd "$(dirname "$0")/.."
    [ "$(id -u)" -eq 0 ] || { echo "necesita root: sudo $0" >&2; exit 2; }
    INC=live-build/config/includes.chroot
    CT=cti-podman-prueba-$$
    work=$(mktemp -d)
    trap 'docker rm -fv $CT >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
    trap 'exit 130' INT TERM
    for f in etc/containers etc/systemd/system/user@.service.d etc/nftables.conf usr/local/bin/cti-netprofile \
        usr/local/bin/cti-stack usr/local/bin/cti-case usr/local/bin/cti-evidence usr/local/bin/cti-report \
        usr/local/bin/cti-offline etc/systemd/user opt/cti/templates; do
        mkdir -p "$work/files/$(dirname "$f")"
        cp -R "$INC/$f" "$work/files/$f"
    done
    cp "$0" "$work/files/prueba.sh"
    cp tests/opencti-import.py "$work/files/"
    # El sistema avisa por /listo cuando la sesión del usuario está en marcha. Entrar antes con "docker exec"
    # dejaría un proceso en la raíz de cgroups e impediría a systemd repartir los controladores.
    mkdir "$work/listo"
    cat > "$work/files/etc/systemd/system/listo.service" <<'UNIT'
[Unit]
Requires=user@1000.service
After=user@1000.service
[Service]
Type=oneshot
ExecStart=/bin/sh -c 'cat /sys/fs/cgroup/user.slice/user-1000.slice/user@1000.service/cgroup.controllers > /listo/ok'
[Install]
WantedBy=multi-user.target
UNIT
    pkgs=$(sed -n '/^# Contenedores/,/^$/p' live-build/config/package-lists/00-base.list.chroot | grep -v '^#' | tr '\n' ' ')
    [ -n "$pkgs" ] || { echo "no encuentro la sección de contenedores en la lista de paquetes" >&2; exit 2; }
    cat > "$work/Dockerfile" <<DOCKER
FROM ${CTI_TEST_BASE:-debian:trixie}
RUN apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
    $pkgs systemd systemd-sysv libpam-systemd nftables iproute2 conntrack busybox-static python3 git curl openssl \
    ca-certificates >/dev/null
COPY files/ /
RUN chmod 0755 /usr/local/bin/* && useradd -m -s /bin/bash analista && systemctl --global enable podman.socket \
    && systemctl enable listo.service \
    && install -d -o analista -g analista /home/analista/.local \
    && mkdir -p /var/lib/systemd/linger && touch /var/lib/systemd/linger/analista
VOLUME /home/analista/.local
CMD ["/sbin/init"]
DOCKER
    docker build -q -t cti-podman-prueba "$work" >/dev/null
    if [ -n "${STACK:-}" ]; then net=bridge; else net=none; fi
    docker run -d --name "$CT" --privileged --cgroupns=private --network "$net" --tmpfs /run --tmpfs /tmp \
        -v "$work/listo:/listo" cti-podman-prueba >/dev/null
    i=0
    until [ -s "$work/listo/ok" ]; do
        i=$((i + 1)); [ $i -lt 60 ] || { echo "el sistema de pruebas no arranca" >&2; exit 1; }
        sleep 1
    done
    echo "Controladores de cgroup del usuario: $(cat "$work/listo/ok")"
    [ -n "${STACK:-}" ] || { docker exec "$CT" sh /prueba.sh --dentro; exit; }
    user() { docker exec "$CT" systemd-run -q --user -M analista@ --pipe --wait --collect -p KillMode=process \
        -E CTI_STACK_WAIT=420 "$@"; }
    i=0
    until user true 2>/dev/null; do i=$((i + 1)); [ $i -lt 60 ] || exit 1; sleep 1; done
    if ! user cti-stack up "$STACK"; then
        user podman ps -a || true
        for c in $(user podman ps -aq); do
            echo "--- $(user podman inspect -f '{{.Name}}' "$c")"
            user podman logs --tail 25 "$c" 2>&1 || true
        done
        docker exec "$CT" sh -c "ls -la /home/analista/cti-stacks/$STACK" || true
        exit 1
    fi
    user podman ps --format '{{.Names}}: {{.Status}}'
    docker exec "$CT" sh -c 'grep -E "MemTotal|MemAvail" /proc/meminfo; du -sh /home/analista/.local' || true
    if [ "$STACK" = opencti ]; then
        docker exec "$CT" sh -c 'apt-get install -y -qq python3-venv libmagic1 >/dev/null 2>&1'
        user sh -ec 'python3 -m venv ~/v && ~/v/bin/pip -q install pycti
            cti-case new prueba --titulo "Caso de prueba" --tlp amber+strict --autor "Equipo CTI" && cd ~/Casos/prueba
            echo muestra > ~/muestra.txt && CTI_NO_OTS=1 cti-evidence ~/muestra.txt "Fichero recogido"
            sed -i "s/^| dominio | |.*/| dominio | malo[.]ejemplo[.]es | phishing | T1566.002 |/" informe/informe-inteligencia.md
            cti-case export && ~/v/bin/python /opencti-import.py informe/prueba.stix.json'
    fi
    if [ "$STACK" = timesketch ]; then
        ! user podman logs postgres 2>&1 | grep 'duplicate key' || { echo "FALLO: varios procesos crean las tablas a la vez"; exit 1; }
    fi
    user cti-stack down "$STACK"
    user cti-stack list | grep -E "^$STACK +parada"
    # Los datos sobreviven a una parada
    user cti-stack up "$STACK"
    user cti-stack update "$STACK"
    exit
fi

U=${CTI_TEST_USER:-analista}
WAN=cti-wan
WEB=198.51.100.80          # servidor en la "Internet" simulada
HOST_IP=203.0.113.2        # el equipo en su red local
GW_IP=203.0.113.1          # puerta de enlace, que también hace de extremo del túnel
TOR_UID=4242
work=$(mktemp -d)
chmod 755 "$work"
pids=""
failed=0

# KillMode=process: al acabar la orden, systemd no debe matar la red (pasta) de los contenedores que deja.
como() { systemd-run -q --user -M "$U@" --pipe --wait --collect -p KillMode=process sh -c "cd $work/plataforma; $1"; }
in_wan() { nsenter --net=/run/netns/$WAN "$@"; }
limpia() {
    como 'docker compose down -t 1; podman rm -af -t 1' >/dev/null 2>&1 || true
    for p in $pids; do kill "$p" 2>/dev/null || true; done
    nft delete table inet ctidistro_killswitch 2>/dev/null
    nft delete table ip ctidistro_tor 2>/dev/null
    ip link del lan-eq 2>/dev/null
    ip link del tun0 2>/dev/null
    ip netns del $WAN 2>/dev/null
    rm -rf "$work"
}
trap 'limpia || true' EXIT
trap 'exit 130' INT TERM
espera() {   # espera si|no DESCRIPCIÓN ORDEN...
    want=$1; desc=$2; shift 2
    if "$@" > "$work/salida" 2>&1; then got=si; else got=no; fi
    if [ "$got" = "$want" ]; then
        printf '  OK    %s\n' "$desc"
    else
        printf '  FALLO %s (esperado: %s, obtenido: %s)\n' "$desc" "$want" "$got"
        sed 's/^/        /' "$work/salida" | tail -n 12
        failed=1
    fi
}
perfil() { cti-netprofile render "$@" | nft -f -; conntrack -F >/dev/null 2>&1 || true; }
fetch="busybox wget -q -T 3 -O -"
da() { [ "$($2 "$1" "$3" 2>/dev/null)" = "$4" ]; }          # da QUIÉN FUNCIÓN URL TEXTO
suelto() { como "podman exec suelto /bin/$fetch $2"; }
compose() { como "docker compose exec -T app /bin/$fetch $2"; }
equipo() { $fetch "$2"; }
lan() { in_wan $fetch "$2"; }
resuelve() { como "podman exec $1 /bin/busybox nslookup prueba.test" | grep -q 192.0.2.7; }

i=0
until como 'podman info' >/dev/null 2>&1; do
    i=$((i + 1)); [ $i -lt 60 ] || { echo "la sesión del usuario no arranca" >&2; como 'podman info' >&2; exit 1; }
    sleep 1
done

# --- Red simulada -----------------------------------------------------------------------------
ip netns add $WAN
ip link add lan-eq type veth peer name lan0 netns $WAN
ip link add tun0 type veth peer name tun0 netns $WAN
ip link set lo up
ip -n $WAN link set lo up
ip -n $WAN addr add $WEB/32 dev lo
ip addr add $HOST_IP/24 dev lan-eq
ip -n $WAN addr add $GW_IP/24 dev lan0
ip addr add 10.99.0.2/24 dev tun0
ip -n $WAN addr add 10.99.0.1/24 dev tun0
ip link set lan-eq up
ip -n $WAN link set lan0 up
ip -n $WAN link set tun0 up
ip route add default via $GW_IP metric 100
mkdir "$work/internet" "$work/tor" "$work/plataforma" "$work/raiz" "$work/raiz/bin"
mkdir -p /opt/cti/offline/docs && echo documentos > /opt/cti/offline/docs/index.html
espera si "cti-offline arranca como servicio del usuario" como 'cti-offline docs && systemctl --user is-active cti-offline'
espera si "y se para" como 'cti-offline stop && ! systemctl --user is-active cti-offline'

echo internet > "$work/internet/index.html"
echo por-tor > "$work/tor/index.html"
nsenter --net=/run/netns/$WAN busybox httpd -f -p $WEB:80 -h "$work/internet" & pids="$pids $!"
# Tor simulado: lo que llegue al TransPort responde "por-tor" y el DNSPort resuelve prueba.test.
busybox httpd -f -p 127.0.0.1:9040 -h "$work/tor" & pids="$pids $!"
cat > "$work/dns.py" <<'PY'
import socket
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind(("127.0.0.1", 5353))
while True:
    q, who = s.recvfrom(512)
    end = q.index(0, 12) + 5
    a = q[end - 4:end - 2] == b"\0\1"
    s.sendto(q[:2] + b"\x81\x80\0\1" + (b"\0\1" if a else b"\0\0") + b"\0\0\0\0" + q[12:end]
             + (b"\xc0\x0c\0\1\0\1\0\0\0\x05\0\4\xc0\0\2\7" if a else b""), who)
PY
python3 "$work/dns.py" & pids="$pids $!"
in_wan nft -f - <<'NFT'
table inet testigo {
    counter dns {}
    chain entra { type filter hook input priority 0; meta l4proto { tcp, udp } th dport 53 counter name "dns"; }
}
NFT
cp /etc/resolv.conf "$work/resolv.conf"
echo "nameserver $GW_IP" > /etc/resolv.conf
nft -f /etc/nftables.conf

# --- Una plataforma como las reales -----------------------------------------------------------
cp "$(command -v busybox)" "$work/raiz/bin/busybox"
ln -s busybox "$work/raiz/bin/sh"
echo plataforma > "$work/raiz/index.html"
tar -C "$work/raiz" -cf "$work/imagen.tar" .
# Espera a que "web" esté sana (temporizadores systemd del usuario) y pide memoria bloqueada sin límite.
cat > "$work/plataforma/compose.yml" <<'YML'
services:
  web:
    image: localhost/cti-prueba
    command: /bin/busybox httpd -f -p 80 -h /
    ports: ["8080:80"]
    ulimits: {memlock: {soft: -1, hard: -1}}
    healthcheck: {test: ["CMD", "/bin/busybox", "wget", "-q", "-O", "-", "http://127.0.0.1/"], interval: 1s, retries: 30}
  app:
    image: localhost/cti-prueba
    command: /bin/busybox sleep 3600
    depends_on: {web: {condition: service_healthy}}
YML
chown -R "$U" "$work/plataforma"

echo ">>> Podman sin root"
espera no "el usuario no está en ningún grupo privilegiado" sh -c "id -nG $U | tr ' ' '\n' | grep -E '^(docker|sudo|root)$'"
espera si "importa una imagen" como "podman import $work/imagen.tar localhost/cti-prueba"
espera si "contenedor suelto" como 'podman run -d --name suelto localhost/cti-prueba /bin/busybox sleep 3600'
espera si "docker compose up: healthchecks, dependencias y memlock" como 'timeout 120 docker compose up -d'
espera si "los nombres cortos se buscan en Docker Hub" como 'podman info --format "{{.Registries}}" | grep -q docker.io'

comunes() {
    espera si "contenedor -> contenedor por su nombre" da - compose http://web/ plataforma
    espera si "el analista abre la plataforma en 127.0.0.1:8080" da - equipo http://127.0.0.1:8080/ plataforma
    espera no "la red local NO llega al puerto publicado" lan - "http://$HOST_IP:8080/"
}

echo ">>> perfil direct"
perfil direct
espera si "contenedor suelto sale a Internet" da - suelto "http://$WEB/" internet
espera si "contenedor de compose sale a Internet" da - compose "http://$WEB/" internet
comunes

echo ">>> perfil vpn, túnel activo"
ip link set tun0 up
ip route add default via 10.99.0.1 metric 10
perfil vpn --iface tun0 --endpoint $GW_IP
espera si "contenedor suelto sale por el túnel" da - suelto "http://$WEB/" internet
espera si "contenedor de compose sale por el túnel" da - compose "http://$WEB/" internet
comunes

echo ">>> perfil vpn, túnel caído (kill switch)"
ip link set tun0 down
espera no "contenedor suelto NO sale por la red física" suelto - "http://$WEB/"
espera no "contenedor de compose NO sale por la red física" compose - "http://$WEB/"
comunes

echo ">>> perfil tor"
echo "nameserver 127.0.0.1" > /etc/resolv.conf
perfil tor --tor-uid $TOR_UID
in_wan nft reset counters >/dev/null
espera si "el equipo sale por Tor" da - equipo "http://$WEB/" por-tor
espera si "contenedor suelto sale por Tor" da - suelto "http://$WEB/" por-tor
espera si "contenedor de compose sale por Tor" da - compose "http://$WEB/" por-tor
espera si "el DNS del contenedor va por Tor" resuelve suelto
espera si "ni una consulta DNS llega a la red" sh -c "nsenter --net=/run/netns/$WAN nft list counter inet testigo dns | grep -q 'packets 0 '"
comunes

echo ">>> vuelta a direct"
perfil direct
espera si "contenedor vuelve a salir a Internet" da - compose "http://$WEB/" internet
cat "$work/resolv.conf" > /etc/resolv.conf
exit $failed
