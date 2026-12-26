# Arquitectura

## Por qué Debian + live-build

Se evaluaron cuatro opciones:

| Opción | Ventajas | Inconvenientes | Veredicto |
|---|---|---|---|
| Debian stable + live-build | Reproducible, archivo enorme, persistencia LUKS e instalador integrados, precedente en Kali/Parrot/Tails | Paquetes algo antiguos (se mitiga con pipx/Go/contenedores) | **Elegida** |
| Ubuntu + Cubic / remastering | Fácil de empezar | Proceso manual, difícil de reproducir en CI | Descartada |
| Arch + archiso | Herramientas muy recientes | Rolling release: rompe con frecuencia, mal para uso profesional | Descartada |
| NixOS | Reproducibilidad total | Curva de aprendizaje alta, muchas herramientas OSINT sin empaquetar | Interesante para el futuro |

## Capas

```
┌─────────────────────────────────────────────────────────────┐
│ 5. Plataformas (Podman sin root, bajo demanda: cti-stack)   │  OpenCTI, MISP, DFIR-IRIS...
├─────────────────────────────────────────────────────────────┤
│ 4. Herramientas fuera de Debian (pipx, Go, releases GitHub) │  Maigret, subfinder, TruffleHog...
├─────────────────────────────────────────────────────────────┤
│ 3. Herramientas Debian por dominio (package-lists 20-40)    │  theHarvester, yara, tor...
├─────────────────────────────────────────────────────────────┤
│ 2. Capa OPSEC (includes.chroot + hooks)                     │  nftables, MAC random, Firefox endurecido
├─────────────────────────────────────────────────────────────┤
│ 1. Escritorio GNOME + menú por categorías (lista 10, hook 0400)│
├─────────────────────────────────────────────────────────────┤
│ 0. Debian 13 base + kernel + firmware (package-list 00)     │
└─────────────────────────────────────────────────────────────┘
```

Cada capa corresponde a un fichero en `live-build/config/package-lists/` o a un hook, de forma que se
puede eliminar o sustituir una capa sin tocar las demás.

## Flujo de construcción

1. `lb config` (vía `auto/config`) fija distribución, áreas del archivo, kernel, opciones de arranque.
2. `lb bootstrap` crea el chroot mínimo de Debian.
3. `lb chroot`: instala las listas de paquetes, copia `includes.chroot/` sobre el sistema y ejecuta los
   hooks en orden numérico:
   - `0100` instala herramientas Python con pipx (`/opt/cti/lib/install-pipx.sh`).
   - `0150` crea `/opt/cti/venv` con librerías CTI (stix2, pymisp) y un kernel de Jupyter.
   - `0200` compila herramientas Go.
   - `0250` descarga binarios oficiales de GitHub Releases (herramientas que no admiten `go install`).
   - `0300` habilita/deshabilita servicios, grupos del usuario, permisos, hardening y Flathub.
   - `0400` rasteriza el fondo, genera el menú de herramientas por categorías desde
     `/opt/cti/menu/tools.tsv` (lanzadores `.desktop`, menú XDG y carpetas de GNOME) y compila dconf.
4. `lb binary` genera el squashfs, el cargador de arranque y la ISO híbrida (BIOS + UEFI, grabable en USB).

Los fallos de herramientas de terceros (PyPI o GitHub caídos, dependencias rotas) no abortan el build:
quedan registrados en `/opt/cti/manifests/*-failed.txt` para revisarlos.

## Modos de uso

| Modo | Cómo | Para qué |
|---|---|---|
| Amnésico | Arrancar la ISO sin persistencia | Investigaciones sensibles, no queda rastro local |
| Persistente cifrado | USB con partición `persistence` cifrada con LUKS | Estación portátil con casos y credenciales |

Persistencia: con `persistence.conf` = `/ union` se guarda todo el sistema (incluidos `/etc/passwd` y la
configuración que live-config escribe al arrancar), así que **al cambiar de versión de la ISO hay que
recrear el volumen** o el sistema nuevo arrancará con ficheros de sistema antiguos (por ejemplo, GDM falla
porque falta el usuario `Debian-gdm`). Para conservar solo los datos entre versiones usa `/home union`
(casos, claves API, evidencias) y deja el sistema en modo amnésico.
| Instalado | Calamares desde la sesión en vivo (menú 8. Gobernanza > Instalar en disco), con cifrado LUKS; también el instalador de Debian en texto desde el menú de arranque | Estación de trabajo fija o máquina virtual. Requiere un disco de al menos 30 GB (recomendado 60 GB; el sistema descomprimido ocupa 15 GB) y 4 GB de RAM |

## Convenciones

- Scripts propios: prefijo `cti-`, POSIX sh, en `/usr/local/bin` (`cti-run` abre una herramienta de
  terminal desde el menú; `generate-menu.py` es la excepción en Python).
- Menú de herramientas: una línea por herramienta en `/opt/cti/menu/tools.tsv` (categoría, tipo,
  nombre, comando o `.desktop`, descripción). Añadir una herramienta = añadir una línea.
- Las versiones de las herramientas externas están fijadas en los manifiestos (reproducibilidad); `cti-update --latest`
  las ignora para pasar a las últimas publicadas. La imagen no incluye documentación de paquetes ni traducciones
  distintas de español e inglés (`includes.chroot_before_packages/etc/dpkg/dpkg.cfg.d`), y el compilador Go se purga
  tras compilar las herramientas.
- Manifiestos de herramientas externas en `/opt/cti/manifests/` (fuente única de verdad para el build,
  para `cti-update` y para el smoke test). Los instaladores viven en `/opt/cti/lib/` y los hooks del
  build solo los invocan, de modo que un sistema instalado se actualiza con la misma lógica.
- Plantillas de documentos en `/opt/cti/templates/` (`cti-report`), catálogos públicos descargables con
  `cti-feeds` y claves API gestionadas con `cti-keys`.
- Trabajo sin conexión: el hook 0260 instala en `/opt/cti/offline` y `/opt/cti/data` lo que lista
  `manifests/offline-tools.txt`, con versión y hash fijados, y convierte `docs/` a HTML. `cti-offline` lo sirve en
  `127.0.0.1:8449` con una política que impide al navegador cargar nada de fuera. Del Navigator que publica MITRE
  se quitan Google Analytics y las referencias a su web. La CI lo prueba sin red con Firefox
  (`tests/check-offline.sh`).
- El smoke test vive en la imagen (`/usr/local/bin/cti-smoke-test`); `tests/smoke-test.sh` es un
  envoltorio para ejecutarlo desde el repositorio.
- Cada ISO se arranca en QEMU nada más construirse (`tests/boot-test.sh`): espera al escritorio, ejecuta dentro el smoke
  test y otras comprobaciones, y acaba con el atajo de apagado de emergencia. La ISO no se modifica ni lleva nada para
  la prueba: las órdenes entran como credenciales de systemd, que solo puede dar quien ejecuta la máquina virtual.
- `cti-inventory` lista en JSON lo instalado y su versión. Cada build lo publica como `tools-inventory.json`.
- Servicios con impacto en OPSEC o recursos (Tor, freshclam, dnscrypt) instalados pero
  **deshabilitados**: el analista los activa de forma consciente.
- Perfiles de red en `/opt/cti/netprofile/` (torrc de la instancia `tor@ctidistro`) y `cti-netprofile`;
  sus reglas nftables se validan en CI con `nft -c` (`tests/check-netprofile.sh`).
- Identidades ficticias en `~/.local/share/cti/personas/` gestionadas por `cti-persona`; la CI lo prueba
  con navegador, red y salida simulados (`tests/check-persona.sh`).
- Zona sucia: `cti-dirty` con el perfil `/etc/firejail/cti-dirty.profile`; la CI prueba la elección de
  aplicación (`tests/check-dirty.sh`) y el aislamiento real con Firejail (`cti-dirty selftest`).
- Apagado de emergencia: `cti-panic`, con permiso en `/etc/sudoers.d/ctidistro-panic` para ejecutarse sin contraseña.
  El último paso corre desde una copia en memoria, porque al borrar la clave del disco del sistema ya no se puede leer
  ningún programa. La CI apaga máquinas QEMU con discos cifrados y busca las claves en su memoria
  (`tests/check-panic.sh`).

## Evolución prevista

- Metapaquetes Debian (`ctidistro-osint`, `ctidistro-cti`, `ctidistro-opsec`) servidos desde un
  repositorio APT propio, para actualizar el conjunto de herramientas sin regenerar la ISO.
- Variante "lab" con las plataformas preinstaladas y variante "lite" sin escritorio para servidores.
- Build reproducible bit a bit (`SOURCE_DATE_EPOCH`; las versiones ya están fijadas en los manifiestos).
