#!/usr/bin/env python3
"""Apaga de verdad máquinas QEMU con cti-panic y busca en su memoria lo que no debería quedar. Lo lanza check-panic.sh.
Uso: check-panic.py KERNEL INITRD CARPETA [normal|ram|atasco]...

La máquina tiene la raíz y un disco externo cifrados con claves conocidas. Se vuelca su memoria antes de cti-panic
(las claves tienen que aparecer: si no, la búsqueda no demuestra nada) y después de apagarse."""
import json
import mmap
import os
import re
import shutil
import socket
import subprocess
import sys
import time

KERNEL, INITRD, WORK = sys.argv[1:4]
MODES = sys.argv[4:] or ["normal", "ram", "atasco"]
KVM = os.access("/dev/kvm", os.W_OK)
SLOW = 1 if KVM else 8
MEM = 1536
bad = 0


def check(ok, text):
    global bad
    bad += not ok
    print(("  OK    " if ok else "  FALLO ") + text, flush=True)


class VM:
    def __init__(self, name, stage, disks):
        self.name, self.log = name, f"{WORK}/{name}.log"
        self.pcap = f"{WORK}/{name}.pcap"
        for path in (self.log, f"{WORK}/{name}.qmp", f"{WORK}/{name}.ctl"):
            if os.path.exists(path):
                os.unlink(path)
        accel = ["-accel", "kvm", "-cpu", "host"] if KVM else ["-accel", "tcg,thread=multi", "-cpu", "max"]
        self.proc = subprocess.Popen(
            ["qemu-system-x86_64", "-machine", "q35", *accel, "-smp", "2", "-m", str(MEM), "-display", "none", "-no-shutdown",
             "-no-reboot", "-kernel", KERNEL, "-initrd", INITRD, "-append", f"console=ttyS0 quiet loglevel=6 panic=-1 etapa={stage}",
             "-serial", f"file:{self.log}", "-serial", f"unix:{WORK}/{name}.ctl,server=on,wait=off",
             "-qmp", f"unix:{WORK}/{name}.qmp,server=on,wait=off",
             "-netdev", "user,id=n0", "-device", "virtio-net-pci,netdev=n0", "-object",
             f"filter-dump,id=f0,netdev=n0,file={self.pcap}",
             *[a for d in disks for a in ("-drive", f"file={d},format=raw,if=virtio,cache=unsafe")]])
        self.qmp = self.connect(f"{WORK}/{name}.qmp").makefile("rw")
        self.qmp.readline()
        self.cmd("qmp_capabilities")

    @staticmethod
    def connect(path):
        for _ in range(100):
            try:
                s = socket.socket(socket.AF_UNIX)
                s.connect(path)
                return s
            except OSError:
                time.sleep(0.1)
        sys.exit("QEMU no arranca")

    def cmd(self, name, **args):
        self.qmp.write(json.dumps({"execute": name, "arguments": args}) + "\n")
        self.qmp.flush()
        while True:
            reply = json.loads(self.qmp.readline())
            if "error" in reply:
                sys.exit(f"{name}: {reply['error']}")
            if "return" in reply:
                return reply["return"]

    def text(self):
        return open(self.log, errors="replace").read() if os.path.exists(self.log) else ""

    def wait_text(self, pattern, seconds):
        end = time.time() + seconds * SLOW
        while time.time() < end:
            if re.search(pattern, self.text()):
                return
            if self.cmd("query-status")["status"] != "running":
                break
            time.sleep(0.3)
        self.die(f"no aparece «{pattern}»")

    def wait_off(self, seconds):
        start = time.time()
        while time.time() < start + seconds * SLOW:
            if self.cmd("query-status")["status"] == "shutdown":
                return time.time() - start
            time.sleep(0.1)
        self.die("no se apaga")

    def die(self, why):
        print(self.text()[-4000:])
        self.proc.kill()
        sys.exit(f"{self.name}: {why}")

    def dump(self, needles):
        """Cuántas veces aparece cada cosa en la memoria física. De las claves, cada mitad: el kernel las guarda separadas."""
        path = f"{WORK}/{self.name}.mem"
        if self.cmd("query-status")["status"] == "running":
            self.cmd("stop")
        self.cmd("pmemsave", val=0, size=MEM << 20, filename=path)
        with open(path, "rb") as f, mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as m:
            found = {k: sum(len(re.findall(re.escape(p), m)) for p in ((v[:32], v[32:]) if k in keys else (v,)))
                     for k, v in needles.items()}
        os.unlink(path)
        return found

    def quit(self):
        self.qmp.write('{"execute": "quit"}\n')
        self.qmp.flush()
        self.proc.wait(30)


keys = {"raíz": os.urandom(64), "externo": os.urandom(64)}
base = [f"{WORK}/raiz.img", f"{WORK}/externo.img"]
for path, size in zip(base, (1400, 64)):
    with open(path, "wb") as f:
        f.truncate(size << 20)
with open(f"{WORK}/claves.img", "wb") as f:
    f.write(keys["raíz"] + keys["externo"] + bytes(4096 - 128))
print(">>> preparando los discos cifrados", flush=True)
vm = VM("prepara", "prepara", [*base, f"{WORK}/claves.img"])
vm.wait_off(120)
if "PREPARADO" not in vm.text():
    vm.die("no se han preparado los discos")
vm.quit()

for mode in MODES:
    print(f">>> cti-panic --now{ {'ram': ' --wipe-ram', 'atasco': ' con un disco que no responde'}.get(mode, '')}", flush=True)
    disks = [shutil.copyfile(p, f"{WORK}/{mode}-{os.path.basename(p)}") for p in base]
    vm = VM(mode, "arranca", disks)
    vm.wait_text("LISTO", 90)
    # La marca se forma aquí para que no esté escrita entera en ningún script de la máquina.
    needles = {**keys, "fichero en memoria": b"FICHERO-" + b"SECRETO-" * 4, "programa": b"PROGRAMA-" + b"SECRETO-" * 4}
    before = vm.dump(needles)
    check(all(before.values()) and min(before[k] for k in keys) > 1, f"control: antes, todo está en la memoria {before}")
    vm.cmd("cont")
    control = VM.connect(f"{WORK}/{mode}.ctl")
    control.sendall(f"{mode}\n".encode())
    seconds = vm.wait_off(60)
    check(seconds < {"normal": 15, "ram": 40, "atasco": 25}[mode] * SLOW, f"apagada en {seconds:.1f} s")
    log = vm.text()
    after = vm.dump(needles)
    vm.quit()
    print("       ", after)
    check(after["raíz"] == 0, "la clave del disco del sistema no queda en la memoria")
    check(after["externo"] == 0, "la clave del disco externo no queda en la memoria")
    if mode == "ram":
        check(after["fichero en memoria"] == 0 and after["programa"] == 0, "tampoco los ficheros ni los programas")
        check("cti-panic: memoria sobrescrita" in log, "la memoria se sobrescribe hasta el final")
    check("cti-panic: claves borradas" in log, "llega al último paso")
    # Cada paquete lleva la hora de la máquina (/proc/uptime), la misma que usan los mensajes del kernel.
    cut = re.search(r"\[ *(\d+\.\d+)\] cti-panic: red cortada", log)
    sent = [float(x) for x in re.findall(rb"RELOJ (\d+\.\d+)", open(vm.pcap, "rb").read())]
    late = [x for x in sent if cut and x > float(cut.group(1)) + 0.02]
    check(bool(cut) and len(sent) > 10 and not late, f"nada sale tras cortar la red ({len(sent)} paquetes antes, {len(late)} después)")
    vm = VM(f"{mode}-revisa", "repara" if mode == "atasco" else "revisa", disks)
    vm.wait_off(60)
    for what in ("RAIZ INTACTA", "EXTERNO INTACTO")[:1 if mode == "atasco" else 2]:
        check(what in vm.text(), what.lower())
    if bad:
        print(log[-3000:], vm.text()[-2500:])
    vm.quit()
sys.exit(bool(bad))
