#!/bin/sh
# Valida con "nft -c" (comprobación sin aplicar) las reglas que genera cti-netprofile para cada
# perfil. Requiere nftables y privilegios para hablar con netlink: sudo tests/check-netprofile.sh
set -eu
cd "$(dirname "$0")/.."
NP=live-build/config/includes.chroot/usr/local/bin/cti-netprofile
command -v nft >/dev/null 2>&1 || { echo "nft no está instalado (apt install nftables)" >&2; exit 1; }

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
status=0
for args in \
    "direct" \
    "vpn --iface wg0 --endpoint 203.0.113.10:51820" \
    "vpn --iface tun0 --endpoint 203.0.113.10 --endpoint 198.51.100.7:1194 --endpoint [2001:db8::10]:51820" \
    "tor --tor-uid 4242"; do
    # shellcheck disable=SC2086
    set -- $args
    printf '>>> cti-netprofile render %s\n' "$*"
    if sh "$NP" render "$@" > "$tmp" && nft -c -f "$tmp"; then
        echo "    OK"
    else
        echo "    FALLO"; cat "$tmp"; status=1
    fi
done
exit $status
