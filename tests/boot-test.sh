#!/bin/bash
# Arranca la ISO en QEMU sin modificarla, espera al escritorio, ejecuta dentro cti-smoke-test y otras comprobaciones
# (ver boot-test-guest.sh) y acaba pulsando el atajo de apagado de emergencia, que tiene que apagar la máquina.
#
# Uso: tests/boot-test.sh IMAGEN.iso [CARPETA]      resultados en CARPETA (por defecto boot-test/):
#   resultado.txt, tools-inventory.json, diario.txt y capturas de pantalla
#   CTI_BOOT_TIMEOUT=N   segundos de espera como mucho (por defecto 600 con KVM y 5400 sin él)
#   CTI_BOOT_IGNORE=a,b  herramientas que se sabe que faltan en una ISO local (no usar en CI)
# Requiere qemu-system-x86_64 y 4 GB de memoria libre; con /dev/kvm tarda unos minutos, sin él más de media hora.
#
# Las comprobaciones llegan a la máquina como credenciales de systemd (systemd.system-credentials(7)), que solo puede
# darle quien la virtualiza.
set -eu
iso=${1:-}; out=${2:-boot-test}
[ -f "$iso" ] || { sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
# Sin KVM, nada de "-cpu max": con AVX emulado, gnome-shell muere al dibujar (SEGV).
if [ -w /dev/kvm ]; then accel=(-accel kvm -cpu host); limit=${CTI_BOOT_TIMEOUT:-600}; slow=1
else accel=(-accel "tcg,thread=multi" -cpu Nehalem); limit=${CTI_BOOT_TIMEOUT:-5400}; slow=10; echo "AVISO: sin KVM; será lento"; fi
mkdir -p "$out"
rm -f "$out"/{resultado,diario}.txt "$out"/tools-inventory.json "$out"/*.png
work=$(mktemp -d)
qemu=
trap '[ -z "$qemu" ] || kill "$qemu" 2>/dev/null || true; rm -rf "$work"' EXIT

credential() { printf 'type=11,value=io.systemd.credential.binary:%s=%s' "$1" "$(base64 -w0)"; }
unit=$(credential systemd.extra-unit.cti-boot-test.service <<UNIT
[Unit]
Description=Prueba de arranque de CTI Distribution
[Service]
Environment=CTI_BOOT_TIMEOUT=$limit CTI_BOOT_IGNORE=${CTI_BOOT_IGNORE:-}
ExecStart=/bin/bash /run/credentials/@system/cti.boot-test
UNIT
)
wants=$(credential systemd.unit-dropin.multi-user.target <<'UNIT'
[Unit]
Wants=cti-boot-test.service
UNIT
)
port() { printf -- '-chardev\nfile,id=%s,path=%s\n-device\nvirtserialport,chardev=%s,name=cti.%s\n' "$1" "$out/$2" "$1" "$1"; }
mapfile -t ports < <(port resultado resultado.txt; port inventario tools-inventory.json; port diario diario.txt)

mkfifo "$work/monitor"
qemu-system-x86_64 -machine q35 "${accel[@]}" -smp 4 -m 4096 -cdrom "$iso" -boot d -display none -vga std -no-reboot \
    -netdev user,id=n0 -device virtio-net-pci,netdev=n0 -device virtio-serial "${ports[@]}" \
    -smbios "$unit" -smbios "$wants" -fw_cfg "name=opt/io.systemd.credentials/cti.boot-test,file=$here/boot-test-guest.sh" \
    -monitor stdio < "$work/monitor" > "$work/qemu.log" 2>&1 &
qemu=$!
exec 3> "$work/monitor"
monitor() { echo "$1" >&3; }
alive() { kill -0 "$qemu" 2>/dev/null; }
fail() {
    monitor "screendump $out/fallo.png -f png"; sleep 2
    echo "  FALLO $1 (captura en $out/fallo.png)"; tail -n 5 "$work/qemu.log"; exit 1
}
seen=0
progress() {    # enseña las líneas nuevas del resultado
    local n; n=$(grep -c '' "$out/resultado.txt" || true)
    [ "$n" -le "$seen" ] || sed -n "$((seen + 1)),${n}p" "$out/resultado.txt"
    seen=$n
}

echo ">>> $iso"
for _ in 1 2 3 4 5 6; do sleep 5; alive || fail "QEMU no arranca"; monitor "sendkey ret"; done    # menú de arranque
until grep -q '^FIN' "$out/resultado.txt"; do
    [ $SECONDS -lt "$limit" ] || fail "no termina en $limit segundos"
    alive || { progress; echo "  FALLO la máquina se ha apagado sola"; exit 1; }
    progress; sleep 2
done
progress
echo "    ($SECONDS s)"
bad=0
grep -q '^FIN 0$' "$out/resultado.txt" || bad=1
monitor "screendump $out/escritorio.png -f png"; sleep 2

echo ">>> Ctrl+Alt+Mayús+Retroceso"
monitor "sendkey ctrl-alt-shift-backspace 300"
start=$SECONDS
sleep 1; monitor "screendump $out/aviso.png -f png"
while alive && [ $((SECONDS - start)) -lt $((30 * slow)) ]; do sleep 0.5; done
if alive; then echo "  FALLO el atajo no apaga la máquina"; monitor "screendump $out/fallo.png -f png"; sleep 2; bad=1
elif grep -q 'cti-panic: red cortada' "$out/resultado.txt"; then echo "  OK    el atajo apaga la máquina en $((SECONDS - start)) s"
else echo "  FALLO se ha apagado, pero no con cti-panic"; bad=1; fi
[ $bad -eq 0 ] && echo "arranque: todo correcto" || echo "arranque: hay fallos"
exit $bad
