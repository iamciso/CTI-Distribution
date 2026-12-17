#!/bin/sh
# Prueba de cti-dirty sin Firejail (--dry-run): aplicación elegida por tipo, rechazo de ejecutables y
# archivos comprimidos, opciones de Wayland, limpieza del entorno desechable y registro de uso.
# El aislamiento real lo comprueba "cti-dirty selftest" (job de CI con Firejail instalado).
# shellcheck disable=SC2015  # ok() nunca falla: "cond && ok || ko" equivale a if/else
set -eu
cd "$(dirname "$0")/.."
if [ "$(id -u)" -eq 0 ]; then
    echo "Ejecuta este test como usuario normal: cti-dirty se niega a funcionar como root." >&2
    exit 2
fi
CD=$PWD/live-build/config/includes.chroot/usr/local/bin/cti-dirty
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export HOME="$work/home" XDG_DATA_HOME="$work/home/.local/share" XDG_CACHE_HOME="$work/home/.cache"
mkdir -p "$HOME" "$work/in"
unset DISPLAY WAYLAND_DISPLAY

fails=0
ok() { printf 'OK    %s\n' "$1"; }
ko() { printf 'FALLO %s\n' "$1"; fails=$((fails + 1)); }
opens_with() { # descripción, patrón esperado, fichero, [opciones...]
    d=$1; pat=$2; shift 2
    if out=$(sh "$CD" open --dry-run "$@" 2>&1) && printf '%s' "$out" | grep -Eq -- "$pat"; then ok "$d"; else ko "$d"; printf '      %s\n' "$out"; fi
}
refuses() {
    d=$1; shift
    if out=$(sh "$CD" open --dry-run "$@" 2>&1); then ko "$d (debía rechazarse)"; printf '      %s\n' "$out"; else ok "$d"; fi
}

printf '%%PDF-1.4\n1 0 obj << /Type /Catalog >> endobj\ntrailer << /Root 1 0 R >>\n%%%%EOF\n' > "$work/in/informe sospechoso.pdf"
printf '\211PNG\r\n\032\n\000\000\000\rIHDR\000\000\000\001\000\000\000\001\010\006\000\000\000\037\025\304\211\000\000\000\rIDATx\234c\000\001\000\000\005\000\001\r\n-\264\000\000\000\000IEND\256B`\202' > "$work/in/foto.png"
printf '<!DOCTYPE html>\n<html><head><title>x</title></head><body><script>alert(1)</script></body></html>\n' > "$work/in/pagina.html"
printf 'texto plano\n' > "$work/in/notas.txt"
python3 - "$work/in" <<'PY'
import sys, zipfile
d = sys.argv[1]
with zipfile.ZipFile(f"{d}/carta.docx", "w") as z:
    z.writestr("[Content_Types].xml", '<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>')
    z.writestr("word/document.xml", '<?xml version="1.0"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body/></w:document>')
with zipfile.ZipFile(f"{d}/paquete.zip", "w") as z:
    z.writestr("leeme.txt", "hola")
PY
cp /bin/true "$work/in/muestra.bin"

opens_with "PDF con Papers (o Evince)" ' (papers|evince) ' "$work/in/informe sospechoso.pdf"
opens_with "nombre con espacios saneado" 'informe_sospechoso\.pdf$' "$work/in/informe sospechoso.pdf"
opens_with "imagen con Loupe" ' loupe ' "$work/in/foto.png"
opens_with "HTML con Firefox y perfil desechable" 'firefox-esr --no-remote --new-instance --profile' "$work/in/pagina.html"
opens_with "DOCX con LibreOffice en modo lectura" 'libreoffice --norestore --nologo --view' "$work/in/carta.docx"
opens_with "texto con el editor" 'gnome-text-editor --standalone' "$work/in/notas.txt"
opens_with "sin red y con el perfil de la zona sucia" '^firejail --quiet --profile=/etc/firejail/cti-dirty.profile --private=' "$work/in/notas.txt"
opens_with "LibreOffice sin bus de sesión" '--dbus-user=none' "$work/in/carta.docx"
opens_with "Papers con bus filtrado" '--dbus-user=filter --dbus-user.own=org.gnome.Papers' "$work/in/informe sospechoso.pdf"
opens_with "--app fuerza la aplicación" ' loupe ' --app loupe "$work/in/notas.txt"
refuses "rechaza ejecutables" "$work/in/muestra.bin"
refuses "rechaza archivos comprimidos" "$work/in/paquete.zip"
refuses "rechaza aplicaciones desconocidas" --app vlc "$work/in/notas.txt"
refuses "rechaza ficheros inexistentes" "$work/in/no-existe.pdf"

if out=$(WAYLAND_DISPLAY=wayland-0 sh "$CD" open --dry-run "$work/in/foto.png" 2>&1) \
    && printf '%s' "$out" | grep -q -- '--x11=none' && printf '%s' "$out" | grep -q 'GDK_BACKEND=wayland'; then
    ok "en Wayland sin acceso a X11"
else
    ko "en Wayland sin acceso a X11"; printf '      %s\n' "$out"
fi

left=$(find "$XDG_CACHE_HOME/cti-dirty" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l)
[ "$left" -eq 0 ] && ok "los entornos desechables se borran" || ko "quedan $left entornos sin borrar"
sha=$(sha256sum "$work/in/foto.png" | awk '{ print $1 }')
grep -q ",open,$sha,image/png,loupe," "$XDG_DATA_HOME/cti/dirty.log" && ok "registro con SHA-256, tipo y aplicación" || ko "registro con SHA-256, tipo y aplicación"
sh "$CD" --help | grep -q 'selftest' && ok "ayuda" || ko "ayuda"

echo
echo "Fallos: $fails"
[ "$fails" -eq 0 ]
