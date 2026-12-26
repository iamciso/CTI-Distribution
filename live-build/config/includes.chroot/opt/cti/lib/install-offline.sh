#!/bin/sh
# Instala lo necesario para trabajar sin conexión según /opt/cti/manifests/offline-tools.txt: CyberChef, ATT&CK
# Navigator, catálogos STIX y la documentación de /opt/cti/docs convertida a HTML. Los sirve cti-offline.
# Uso: install-offline.sh [--upgrade]     (CTI_ROOT cambia /opt/cti en las pruebas)
set -eu
umask 022
ROOT=${CTI_ROOT:-/opt/cti}
MANIFEST=$ROOT/manifests/offline-tools.txt
FAILED=$ROOT/manifests/offline-failed.txt
[ "${1:-}" != --upgrade ] || rm -f "$FAILED"
mkdir -p "$ROOT/offline" "$ROOT/data"
WORK=$(mktemp -d "$ROOT/.offline.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
chmod 755 "$WORK"

download() {   # download URL SHA256 FICHERO
    curl -fsSL --retry 3 --max-time 600 -o "$3" "$1" || return 1
    echo "$2  $3" | sha256sum -c --quiet || { echo "el fichero no es el esperado: $1" >&2; return 1; }
}

get_cyberchef() {   # URL SHA256 CARPETA
    download "$1" "$2" "$WORK/cyberchef.zip" && mkdir "$3" && unzip -q "$WORK/cyberchef.zip" -d "$3" || return 1
    # Copias comprimidas para servidores web: ocupan y aquí no se usan.
    find "$3" -type f \( -name '*.br' -o -name '*.gz' \) -delete
    mv "$3"/CyberChef_v*.html "$3/index.html"
}

get_navigator() {   # REPOSITORIO COMMIT CARPETA
    # git comprueba el contenido contra el identificador del commit.
    git init -q "$WORK/nav" && git -C "$WORK/nav" fetch -q --depth 1 "$1" "$2" || return 1
    mkdir "$3" && git -C "$WORK/nav" archive "$2" | tar -x -C "$3" || return 1
    rm -rf "$3/v2" "$3/v3" "$3/enterprise" "$3/mobile"
    # La web publicada lleva Google Analytics y carga sus ficheros desde mitre-attack.github.io.
    python3 - "$3/index.html" <<'PY'
import re, sys
page = open(sys.argv[1], encoding="utf-8").read()
page = re.sub(r"<script[^>]*googletagmanager[^>]*></script>", "", page)
page = re.sub(r"<script>(?:(?!</script>).)*dataLayer(?:(?!</script>).)*</script>", "", page, flags=re.S)
page = re.sub(r'<base href="[^"]*">', '<base href="./">', page)
# Usa una segunda fuente de iconos que no incluye: sin esto se lee "more_vert" en vez del icono.
page = page.replace("</head>", """<style>.material-symbols-outlined { font: 24px/1 'Material Icons'; text-transform: none;
letter-spacing: normal; white-space: nowrap; font-feature-settings: 'liga'; }</style></head>""", 1)
if re.search(r"googletagmanager|dataLayer|mitre-attack\.github\.io", page):
    sys.exit("la página del Navigator ha cambiado: sigue llamando a servidores externos")
open(sys.argv[1], "w", encoding="utf-8").write(page)
PY
}

get_docs() {   # CARPETA
    ls "$ROOT"/docs/*.md >/dev/null 2>&1 || { echo "no hay documentación en $ROOT/docs" >&2; return 1; }
    mkdir "$1"
    {
        printf -- '---\ntitle: Documentación de CTI Distribution\n---\n\n'
        # El manual, primero.
        for f in "$ROOT/docs/manual.md" "$ROOT"/docs/*.md; do
            printf -- '- [%s](%s)\n' "$(sed -n 's/^# //p;/^# /q' "$f")" "$(basename "$f")"
        done | awk '!seen[$0]++'
    } > "$WORK/index.md"
    for f in "$WORK/index.md" "$ROOT"/docs/*.md; do
        name=$(basename "$f" .md)
        pandoc -s -f gfm+yaml_metadata_block -t html5 --lua-filter "$ROOT/templates/pandoc/web.lua" --metadata lang=es \
            --variable pagetitle="$(sed -n 's/^\(# \|title: \)//p' "$f" | head -n 1)" \
            --include-in-header "$ROOT/templates/pandoc/web.html" -o "$1/$name.html" "$f" || return 1
    done
}

swap() {   # swap NUEVO DESTINO
    rm -rf "$WORK/old"; [ ! -e "$2" ] || mv "$2" "$WORK/old"
    mv "$1" "$2"
}

fail() { echo "!!! fallo instalando $1" >&2; printf '%s\t%s\n' "$1" "$2" >> "$FAILED"; }

grep -vE '^\s*(#|$)' "$MANIFEST" > "$WORK/lista"
while IFS="$(printf '\t')" read -r dest version url check; do
    name=$(basename "$dest")
    echo ">>> sin conexión: $name $version"
    ok=1
    case "$dest" in
        offline/cyberchef) get_cyberchef "$url" "$check" "$WORK/new-$name" ;;
        offline/navigator) get_navigator "$url" "$check" "$WORK/new-$name" ;;
        data/*) download "$url" "$check" "$WORK/new-$name" ;;
        *) false ;;
    esac || ok=0
    if [ $ok -eq 1 ]; then swap "$WORK/new-$name" "$ROOT/$dest"; else fail "$name" "$url"; fi
done < "$WORK/lista"
echo ">>> sin conexión: documentación"
if get_docs "$WORK/new-docs"; then swap "$WORK/new-docs" "$ROOT/offline/docs"; else fail docs "$ROOT/docs"; fi
(cd "$ROOT/data" && sha256sum ./*.json > SHA256SUMS && date -u +%Y-%m-%d > FECHA) || true
