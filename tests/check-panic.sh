#!/bin/bash
# Prueba cti-panic con apagados reales: monta un Debian mínimo con el kernel de la ISO, la raíz y un disco externo
# cifrados con LUKS, lo arranca en QEMU y comprueba qué queda en su memoria (ver check-panic.py).
# Uso: tests/check-panic.sh [normal|ram|atasco]...      necesita root, debootstrap, qemu-system-x86_64, cpio y python3;
# con /dev/kvm tarda un par de minutos.   CTI_TEST_ROOT=CARPETA reutiliza un debootstrap.
set -eu -o pipefail
cd "$(dirname "$0")/.."
INC=$PWD/live-build/config/includes.chroot
[ "$(id -u)" -eq 0 ] || { echo "necesita root" >&2; exit 2; }
for c in cpio python3 qemu-system-x86_64; do command -v $c >/dev/null || { echo "falta $c" >&2; exit 2; }; done
work=$(mktemp -d "${TMPDIR:-/var/tmp}/cti-panic.XXXXXX")
trap 'rm -rf --one-file-system "$work"' EXIT
R=${CTI_TEST_ROOT:-$work/root}
if [ ! -d "$R" ]; then
    echo ">>> debootstrap"
    debootstrap --variant=minbase --include=linux-image-amd64,systemd-sysv,udev,dbus,libpam-systemd,cryptsetup-bin,dmsetup,nftables,psmisc,iproute2,sudo,kmod,e2fsprogs,python3-minimal \
        trixie "$R" "${CTI_TEST_MIRROR:-http://deb.debian.org/debian}" > "$work/debootstrap.log" 2>&1 \
        || { tail -n 20 "$work/debootstrap.log"; exit 1; }
fi
install -D -m 755 "$INC/usr/local/bin/cti-panic" "$R/usr/local/bin/cti-panic"
install -D -m 644 "$INC/etc/sudoers.d/ctidistro-panic" "$R/etc/sudoers.d/ctidistro-panic"
grep -q '^analista:' "$R/etc/passwd" || chroot "$R" useradd -m -s /bin/bash -G sudo analista

# --- init de la máquina: prepara los discos, arranca desde la raíz cifrada o revisa cómo han quedado ---
cat > "$R/init" <<'INIT'
#!/bin/bash
export PATH=/usr/local/bin:/usr/sbin:/usr/bin
mount -t proc proc /proc; mount -t sysfs sys /sys; mount -t devtmpfs dev /dev; mkdir -p /run/cryptsetup
for m in virtio_pci virtio_blk ext4 dm_crypt aesni_intel xts; do modprobe -q $m; done
exec > /dev/ttyS0 2>&1
for _ in {1..50}; do [ -b /dev/vdb ] && break; sleep 0.1; done
abre() { echo -n clave | cryptsetup open --key-file - "$@"; }
case "$(cat /proc/cmdline)" in
    *etapa=prepara*)
        formatea() {   # DISCO BLOQUE_DE_LA_CLAVE NOMBRE
            dd if=/dev/vdc of=/clave bs=64 skip="$2" count=1 status=none
            echo -n clave | cryptsetup luksFormat -q --type luks2 --pbkdf pbkdf2 --pbkdf-force-iterations 1000 \
                --volume-key-file /clave --key-size 512 --key-file - "$1" && abre "$1" "$3" && mkfs.ext4 -q "/dev/mapper/$3"
        }
        formatea /dev/vda 0 raiz && formatea /dev/vdb 1 externo && mount /dev/mapper/raiz /mnt \
            && cp -ax / /mnt/ 2>/dev/null; rm -f /mnt/init /mnt/clave; mkdir -p /mnt/{proc,sys,dev,run,tmp}
        umount /mnt && cryptsetup close raiz && cryptsetup close externo && echo PREPARADO ;;
    *etapa=arranca*)
        abre /dev/vda raiz && mount /dev/mapper/raiz /mnt
        mount --move /proc /mnt/proc; mount --move /sys /mnt/sys; mount --move /dev /mnt/dev
        exec switch_root /mnt /usr/lib/systemd/systemd ;;
    *etapa=repara*)     # como en un arranque normal: recupera el diario del sistema de ficheros
        abre /dev/vda raiz; e2fsck -p /dev/mapper/raiz
        [ $? -le 1 ] && mount /dev/mapper/raiz /mnt && [ "$(cat /mnt/guardado)" = importante ] && echo RAIZ INTACTA; umount /mnt ;;
    *etapa=revisa*)
        abre --readonly /dev/vda raiz; abre --readonly /dev/vdb externo
        e2fsck -fn /dev/mapper/raiz && mount -o ro /dev/mapper/raiz /mnt && [ "$(cat /mnt/guardado)" = importante ] && echo RAIZ INTACTA
        umount /mnt
        e2fsck -fn /dev/mapper/externo && mount -o ro /dev/mapper/externo /mnt && [ "$(cat /mnt/guardado)" = importante ] \
            && [ -s /mnt/escribiendo ] && echo EXTERNO INTACTO ;;
esac
sync; echo o > /proc/sysrq-trigger; sleep 30
INIT
# --- Sesión de trabajo: usuario con programas abiertos, disco externo en uso y tráfico continuo ---
cat > "$R/usr/local/bin/escena" <<'ESCENA'
#!/bin/bash
exec > /dev/ttyS0 2>&1
modprobe virtio_net; sleep 1
nic=$(ls /sys/class/net | grep -v lo | head -n 1)
ip link set "$nic" up; ip addr add 10.0.2.15/24 dev "$nic"; ip route add default via 10.0.2.2
echo -n clave | cryptsetup open --key-file - /dev/vdb externo
mkdir -p /media/analista/USB; mount /dev/mapper/externo /media/analista/USB; chown analista /media/analista/USB
echo importante | tee /guardado > /media/analista/USB/guardado
secreto() { printf '%s' "$1"; for _ in 1 2 3 4; do printf 'SECRETO-'; done; }
secreto FICHERO- > /dev/shm/fichero
sync
cat > /run/reloj.py <<'PY'
import socket, time
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
n = 0
while True:
    n += 1
    if n == 50: open("/run/reloj.listo", "w")
    try: s.sendto(("RELOJ " + open("/proc/uptime").read()).encode(), ("10.0.2.2", 9))
    except OSError: pass
    time.sleep(0.005)
PY
sesion() { systemd-run -q --uid=analista -p PAMName=login -p StandardInput=null "$@"; }
sesion bash -c 'cd /media/analista/USB; while :; do date >> escribiendo; done'
sesion python3 -c 'import time; x = "PROGRAMA-" + "SECRETO-" * 4; open("/tmp/programa.listo", "w"); time.sleep(9999)'
systemd-run -q python3 /run/reloj.py
until [ -e /tmp/programa.listo ] && [ -e /run/reloj.listo ] && [ -s /media/analista/USB/escribiendo ]; do sleep 0.2; done
sleep 1
echo LISTO
read -r modo < /dev/ttyS1
[ "$modo" = ram ] && opciones=--wipe-ram
# Un disco externo que deja de responder: desmontarlo se queda esperando para siempre.
[ "$modo" = atasco ] && dmsetup suspend --noflush --nolockfs externo
# Como lo hace el atajo: desde la sesión del usuario, sin contraseña.
sesion -p StandardOutput=tty -p StandardError=tty -p TTYPath=/dev/ttyS0 /usr/local/bin/cti-panic --now $opciones
ESCENA
chmod +x "$R/init" "$R/usr/local/bin/escena"
cat > "$R/etc/systemd/system/escena.service" <<'UNIT'
[Unit]
After=multi-user.target
[Service]
ExecStart=/usr/local/bin/escena
[Install]
WantedBy=default.target
UNIT
mkdir -p "$R/etc/systemd/system/default.target.wants"
ln -sf ../escena.service "$R/etc/systemd/system/default.target.wants/escena.service"
ln -sf /dev/null "$R/etc/systemd/system/serial-getty@ttyS0.service"
: > "$R/etc/fstab"

echo ">>> initramfs"
ver=$(basename "$(echo "$R"/usr/lib/modules/*)")
chroot "$R" depmod "$ver"
(cd "$R" && find . -xdev \( -path ./boot -o -path ./var/cache -o -path ./var/lib/apt -o -path ./usr/share/doc -o -path ./usr/share/locale \
    -o -path ./usr/share/man -o -path "./usr/lib/modules/$ver/kernel/drivers/gpu" -o -path "./usr/lib/modules/$ver/kernel/drivers/net/ethernet" \
    -o -path "./usr/lib/modules/$ver/kernel/drivers/net/wireless" -o -path "./usr/lib/modules/$ver/kernel/drivers/media" \
    -o -path "./usr/lib/modules/$ver/kernel/sound" -o -path "./usr/lib/modules/$ver/kernel/drivers/infiniband" \) -prune -o -print0 \
    | cpio --quiet --null -o -H newc | gzip -1) > "$work/initrd"
du -h "$work/initrd" | cut -f1
python3 tests/check-panic.py "$R/boot/vmlinuz-$ver" "$work/initrd" "$work" "$@" && echo "cti-panic: todo correcto"
