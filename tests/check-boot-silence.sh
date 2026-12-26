#!/bin/sh
# Arranca la ISO en QEMU, sin tocar nada, y falla si el sistema habla con alguien o anuncia el equipo
# antes de que el analista elija perfil de red. Solo se admite lo imprescindible para tener IP: DHCP
# (sin nombre de equipo), ARP, IGMP y descubrimiento de vecinos IPv6.
#
# Uso: tests/check-boot-silence.sh IMAGEN.iso       captura en boot-silence/arranque.pcap
#      tests/check-boot-silence.sh --analyze FICHERO.pcap
#   CTI_BOOT_SECONDS=N   segundos de observación (por defecto 300 con KVM y 1200 sin él)
# Requiere qemu-system-x86_64 y tshark; acceso a /dev/kvm para que sea rápido.
set -eu

analyze() {
    pcap=$1; failed=0
    # QEMU hace de router con direcciones MAC 52:55:... y 52:56:...; el resto es el sistema probado.
    guest='!(eth.src[0:2] == 52:55) && !(eth.src[0:2] == 52:56)'
    # Un filtro que esta versión de tshark no entienda debe abortar, no pasar por "no hay paquetes".
    campos() { tshark -r "$pcap" "$@" 2>"$pcap.err" || { cat "$pcap.err" >&2; exit 2; }; }
    # Control: sin DHCP no hubo red y el silencio no demostraría nada.
    leases=$(campos -Y "dhcp && $guest")
    if [ -z "$leases" ]; then
        echo "  FALLO el sistema no llegó a pedir IP: la prueba no demuestra nada"; return 1
    fi
    echo "  OK    el sistema tuvo red (DHCP)"
    other=$(campos -Y "$guest && !arp && !igmp && !dhcp && !dhcpv6 && !(icmpv6.type in {131, 132, 133, 135, 136, 143})")
    if [ -z "$other" ]; then
        echo "  OK    ningún otro paquete sale del sistema"
    else
        echo "  FALLO el sistema envía $(printf '%s\n' "$other" | wc -l) paquetes que nadie ha pedido:"
        printf '%s\n' "$other" | cut -c1-170 | head -n 25 | sed 's/^/        /'
        failed=1
    fi
    names=$(campos -Y "$guest && (dhcp.option.hostname || dhcp.fqdn.name || dhcpv6.client_domain)" \
        -T fields -e dhcp.option.hostname -e dhcp.fqdn.name -e dhcpv6.client_domain)
    names=$(printf '%s' "$names" | sort -u | tr -d '\t')
    if [ -z "$names" ]; then
        echo "  OK    DHCP no lleva el nombre del equipo"
    else
        echo "  FALLO DHCP lleva el nombre del equipo: $names"; failed=1
    fi
    return $failed
}

case "${1:-}" in
    --analyze) analyze "$2"; exit ;;
    ""|-*) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
iso=$1
[ -f "$iso" ] || { echo "no existe $iso" >&2; exit 2; }
if [ -w /dev/kvm ]; then accel="-accel kvm -cpu host"; secs=${CTI_BOOT_SECONDS:-300}
else accel="-accel tcg,thread=multi -cpu Nehalem"; secs=${CTI_BOOT_SECONDS:-1200}; echo "AVISO: sin KVM; será lento"; fi
mkdir -p boot-silence
pcap=boot-silence/arranque.pcap
echo ">>> $iso: $secs s de observación"
# El menú de arranque espera una tecla; al final se guarda una captura de pantalla para ver hasta dónde llegó.
# shellcheck disable=SC2086
{
    for _ in 1 2 3 4 5 6; do sleep 5; echo "sendkey ret"; done
    sleep $((secs - 30))
    echo "screendump boot-silence/pantalla.ppm"; sleep 2
    echo quit
} | qemu-system-x86_64 -machine q35 $accel -smp 2 -m 4096 -cdrom "$iso" -boot d -display none -vga std \
    -netdev user,id=n0,ipv4=on,ipv6=on -device virtio-net-pci,netdev=n0 \
    -object "filter-dump,id=f0,netdev=n0,file=$pcap" -monitor stdio >/dev/null
analyze "$pcap"
