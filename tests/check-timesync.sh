#!/bin/sh
# Prueba cti-timesync con un curl simulado: usa la mediana, exige tres respuestas y no toca el reloj.
set -eu
cd "$(dirname "$0")/.."
T=$PWD/live-build/config/includes.chroot/usr/local/bin/cti-timesync
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/curl" <<'STUB'
#!/bin/sh
for url; do :; done
case "$url" in
    *caido*) exit 7 ;;
    *) printf 'HTTP/2 200\r\ndate: %s\r\n' "$(LC_ALL=C date -u -d "@$(($(date +%s) + ${url##*/}))" '+%a, %d %b %Y %H:%M:%S GMT')" ;;
esac
STUB
chmod +x "$work/curl"
PATH="$work:$PATH"; export PATH
failed=0
prueba() {   # prueba DESCRIPCIÓN SITIOS PATRÓN
    out=$(CTI_TIMESYNC_SITES=$2 sh "$T" 2>&1) || true
    if printf '%s\n' "$out" | grep -qE "$3"; then echo "OK    $1"; else echo "FALLO $1: $out"; failed=1; fi
}
prueba "reloj en hora" "https://a/0 https://b/0 https://c/0" '^Desfase del reloj: (0|-1) s'
prueba "un sitio con mala hora no influye" "https://a/300 https://b/300 https://c/-90000 https://d/300 https://e/301" '^Desfase del reloj: (299|300) s'
prueba "avisa de cómo corregirlo" "https://a/300 https://b/300 https://c/300" 'sudo cti-timesync --set'
prueba "con menos de tres respuestas no opina" "https://a/0 https://caido/0 https://b/0" 'hacen falta 3'
exit $failed
