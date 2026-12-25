# OPSEC del analista

## Modelo de amenazas

El analista de CTI/OSINT investiga a actores que pueden tener capacidad de contraespionaje. Los
riesgos que la distribución debe reducir:

1. **Atribución del analista**: el objetivo descubre quién le investiga (IP corporativa, MAC,
   huella del navegador, cuentas reales).
2. **Contaminación de identidades**: mezclar una persona ficticia con la identidad real en el mismo
   perfil de navegador o sesión.
3. **Exposición de la organización**: fugas de DNS, telemetría del sistema o del navegador, servicios
   escuchando en red.
4. **Compromiso del puesto**: abrir ficheros maliciosos recolectados durante la investigación.
5. **Pérdida o incautación del equipo**: datos de casos en claro.
6. **Integridad de la evidencia**: no poder demostrar qué se recolectó, cuándo y sin alteraciones.

## Controles incluidos

| Riesgo | Control | Dónde |
|---|---|---|
| 1, 3 | MAC aleatoria por conexión y en escaneo Wi-Fi | `etc/NetworkManager/conf.d/99-mac-randomization.conf` |
| 1, 3 | Arranque en silencio: nada sale del equipo hasta que el analista actúa, y la red local no ve su nombre | `etc/NetworkManager/conf.d/20-ctidistro-huella.conf`, hook `0350` |
| 1, 3 | Firefox sin telemetría ni cuenta, DoH sin filtrado, protección de rastreo estricta, uBlock y los ajustes de arkenfox | `etc/firefox/policies/policies.json`, `opt/cti/firefox/` |
| 1, 3 | DNS cifrado del sistema con un comando: `cti-netprofile direct --dns-encrypted` | `etc/dnscrypt-proxy/ctidistro.toml`, `etc/systemd/system/cti-dnscrypt.service` |
| 3 | nftables: todo lo entrante cerrado | `etc/nftables.conf` |
| 3 | Tor, freshclam, dnscrypt y OpenSnitch instalados pero apagados | hook `0300` |
| 4 | Contenedores con Podman sin root ni demonio: el usuario no está en el grupo `docker`, que equivale a ser root | `cti-stack`, `etc/containers`, hook `0300` |
| 1, 3 | `cti-netprofile`: perfiles de red con kill switch en nftables. `vpn` solo deja salir tráfico por el túnel y hacia su extremo; `tor` torifica de forma transparente TCP y DNS con una instancia de Tor dedicada y bloquea UDP, ICMP e IPv6 | `usr/local/bin/cti-netprofile`, `opt/cti/netprofile/torrc` |
| 1 | `cti-netcheck` verifica perfil activo, IP pública, salida por Tor y resolvedor DNS antes de empezar | `usr/local/bin/cti-netcheck` |
| 2 | `cti-persona`: cada identidad ficticia con su perfil de Firefox endurecido, su red obligatoria, su bóveda KeePassXC y un diario de uso con la IP de salida | `usr/local/bin/cti-persona` |
| 2 | Multi-Account Containers para separaciones ligeras; Tor Browser para la máxima separación | Firefox / torbrowser-launcher |
| 4 | Zona sucia `cti-dirty`: los ficheros recolectados se abren (o se analizan) como copia en un entorno Firejail desechable sin red, sin el home real, sin medios extraíbles ni capacidades | `usr/local/bin/cti-dirty`, `etc/firejail/cti-dirty.profile` |
| 1, 2, 4 | `cti-evidence url` abre las páginas con la sandbox de Chromium, un perfil desechable y un User-Agent de navegador común | `usr/local/bin/cti-evidence` |
| 4 | Medios extraíbles montados con `noexec,nosuid,nodev` | `etc/udisks2/mount_options.conf` |
| 5 | Modo amnésico por defecto; persistencia solo cifrada con LUKS; zuluCrypt | `auto/config` |
| 6 | `cti-case`: manifiesto por caso, comprobación de hashes y entrega sellada que el destinatario puede verificar | `usr/local/bin/cti-case` |
| 6 | `cti-evidence`: SHA-256, marca UTC, analista, nota, captura de páginas (PNG, PDF, HTML, WARC) y sello OpenTimestamps | `usr/local/bin/cti-evidence` |
| 4, 5 | Hardening de la estación: sysctl restrictivo, auditd con reglas base, actualizaciones de seguridad automáticas, AppArmor, Secure Boot con shim firmado | `etc/sysctl.d`, `etc/audit/rules.d`, hook `0300`, `auto/config` |
| 4 | USBGuard instalado pero apagado: su política generada en el build está vacía y bloquearía teclados y discos USB. Activar con `sudo sh -c 'usbguard generate-policy > /etc/usbguard/rules.conf' && sudo systemctl enable --now usbguard usbguard-dbus` | hook `0300` |
| 3 | `cti-selfaudit`: Lynis y OpenSCAP (perfil ANSSI BP-28) contra la propia estación, informe HTML en `~/Audit` | `usr/local/bin/cti-selfaudit` |
| 1 | `cti-keys`: claves API en `~/.config/cti/keys.env` (0600), nunca en el historial ni en scripts | `usr/local/bin/cti-keys` |

## Perfiles de red (`cti-netprofile`)

El cortafuegos base (`/etc/nftables.conf`, tabla `inet ctidistro`) cierra las entradas y deja libres las
salidas. `cti-netprofile` añade por encima una segunda tabla, `inet ctidistro_killswitch`, con una cadena
de salida de política *drop*; como en nftables basta con que una cadena base descarte un paquete para
que se pierda, el perfil se puede quitar o cambiar sin tocar el cortafuegos base.

| Perfil | Qué sale | Cuándo usarlo |
|---|---|---|
| `direct` | Todo (solo el cortafuegos base) | Fuentes propias o de confianza; estado tras cada arranque |
| `vpn` | Solo por la interfaz del túnel (WireGuard, OpenVPN) y hacia la IP del extremo; DHCP y descubrimiento de vecinos IPv6 | Redes sociales y plataformas que bloquean Tor; investigación con identidades ficticias |
| `tor` | TCP y DNS redirigidos a la instancia `tor@ctidistro` (TransPort 9040, DNSPort 5353); el propio proceso de Tor; DHCP. UDP, ICMP e IPv6 bloqueados | Máximo anonimato, consulta de servicios .onion, fuentes hostiles |

```bash
sudo cti-netprofile vpn            # detecta wg0/tun0 y el extremo del túnel (o --iface IF --endpoint IP:PUERTO)
sudo cti-netprofile tor            # arranca tor@ctidistro, redirige y apunta /etc/resolv.conf a Tor
sudo cti-netprofile status
cti-netcheck                       # verificación independiente: IP pública, "Tor: SI/NO", resolvedor visible
sudo cti-netprofile direct         # restaura DNS y conectividad
sudo cti-netprofile direct --dns-encrypted   # salida directa, pero con el DNS del sistema cifrado
sudo cti-netprofile render tor     # imprime las reglas sin aplicarlas (auditoría; la CI las valida con nft -c)
```

Decisiones de diseño:

- **Kill switch real.** En `vpn` no hay regla de "conexiones establecidas": si el túnel cae, incluso las
  conexiones abiertas dejan de salir. Al cambiar de perfil se vacía la tabla de conntrack.
- **DNS.** En `tor`, NetworkManager deja de gestionar `/etc/resolv.conf` (drop-in `dns=none`) y el fichero
  apunta a `127.0.0.1`; la redirección nftables lleva el puerto 53 al DNSPort de Tor. En `vpn`, si la VPN no
  entrega resolvedor, el DNS simplemente no funciona (fallo visible, no fuga): configúralo en la conexión.
- **DNS cifrado en `direct`.** Con `--dns-encrypted` el sistema resuelve por DoH (dnscrypt-proxy en
  `127.0.2.1`, servicio `cti-dnscrypt`). La red local y el proveedor dejan de ver qué nombres consultas,
  aunque siguen viendo las IP a las que conectas; no sustituye a `vpn` ni a `tor`.
  - Usa Quad9 sin filtrado (`9.9.9.10`) y, de reserva, Mullvad sin filtrado. No el Quad9 habitual
    (`9.9.9.9`), porque responde "no existe" a los dominios maliciosos que se quieren investigar.
  - Si los resolvedores no responden (portal cautivo, red que los bloquea) avisa y deja el sistema sin DNS
    en vez de volver al de la red sin decirlo. `sudo cti-netprofile direct` recupera el normal.
  - No cubre las herramientas que eligen su propio resolvedor (`dnsx`, `amass`, `dig @servidor`), Firefox
    (que ya usa su propio DoH) ni los contenedores con root (Docker, `sudo podman`). Los de `cti-stack` sí lo
    usan si se arrancan después de activarlo.
  - Los nombres de la red local (`router.lan`, `*.local`) no se resuelven ni se envían fuera.
- **Contenedores.** Podman sin root saca su tráfico como un programa más del usuario, así que sigue el
  perfil: en `vpn` va por el túnel, y si cae no sale nada; en `tor`, su TCP y su DNS van por Tor. En todos los
  perfiles los contenedores se hablan entre sí y las plataformas se abren en `127.0.0.1:PUERTO`, pero la red
  local no llega a ellas aunque se publiquen con `-p PUERTO:PUERTO`. Lo comprueba `tests/check-podman.sh`.
  - Un contenedor sin root que escapase tendría los permisos de tu usuario, no los del sistema. Sigue siendo
    tu usuario: las plataformas no son un sitio para ejecutar muestras (para eso, `cti-dirty`).
  - Si instalas Docker, o usas Podman con `sudo`, ese tráfico pasa por la cadena de reenvío: en `vpn` sale por
    el túnel y en `tor` no sale (`tests/check-docker-firewall.sh`).
- **Recarga del cortafuegos.** `systemctl reload nftables` conserva el kill switch y las reglas de Docker.
  `systemctl restart` y `stop` no: el servicio de Debian borra todas las reglas al parar. Después hay que
  volver a aplicar el perfil y reiniciar Docker.
- **Instancia propia de Tor.** `tor@ctidistro` no interfiere con el servicio `tor` estándar (SOCKS 9050) ni
  con Tor Browser (9150). En perfil `tor`, Tor Browser haría Tor sobre Tor: usa Firefox o lánzalo con
  `TOR_SKIP_LAUNCH=1 TOR_SOCKS_PORT=9052`.
- **Sin persistencia.** El perfil vive en `/run` y el sistema arranca siempre en `direct`, para que una
  configuración olvidada no sorprenda al siguiente arranque.
- **Limitaciones conocidas.** Sin NTP en `tor` (UDP bloqueado): usa `cti-timesync`; la red local es inaccesible en `tor`
  (como en Tails); las aplicaciones que usan UDP (vídeo en directo, QUIC) no funcionan en `tor`.

## Huella del sistema

**Al arrancar.** Lo único que sale es lo necesario para tener IP: DHCP, ARP y descubrimiento de vecinos
IPv6. `tests/check-boot-silence.sh` arranca la ISO en QEMU, captura el tráfico y falla si aparece otra cosa.

| Qué delataba | Qué se hace |
|---|---|
| Avahi anunciaba el nombre del equipo por mDNS a toda la red | Enmascarado. Las impresoras y los nombres `.local` no se descubren solos. Para recuperarlo: `sudo systemctl unmask avahi-daemon.service avahi-daemon.socket` |
| colord buscaba escáneres por la red al abrir la sesión | Sin acceso a la red; las aplicaciones de escaneo siguen buscando cuando se usan |
| ClamAV y fwupd descargaban sus datos solos | Apagados; a demanda con `sudo freshclam` y `fwupdmgr refresh` |
| APT consulta los repositorios cada día | Apagado en vivo. En un sistema instalado sigue activo por las actualizaciones de seguridad: es la única conexión automática que queda. Para apagarla: `sudo systemctl disable --now apt-daily.timer apt-daily-upgrade.timer` |
| El nombre del equipo viajaba en cada petición DHCP | No se envía |
| El identificador DHCPv6 era fijo aunque cambiara la MAC | Cambia en cada arranque |
| Comprobación de portal cautivo | Desactivada. En un hotel o aeropuerto abre `http://neverssl.com` para que salte el portal |

**Nombre del equipo.** Es `debian`, el que propone el instalador de Debian: pasa inadvertido. Uno aleatorio
sería, por único, más fácil de seguir. El instalador también propone `debian`; antes proponía el nombre del
usuario y el modelo del equipo.

**Hora.** No hay sincronización automática. `cti-timesync` mide el desfase por HTTPS con varios sitios y a
través del perfil de red activo (en `tor`, por Tor); `sudo cti-timesync --set` lo corrige. Conviene mirarlo
antes de recoger evidencias: sus fechas salen del reloj del equipo. Un desfase grande impide que Tor conecte.

**Firefox.** `/etc/firefox-esr/ctidistro.js` aplica [arkenfox](https://github.com/arkenfox/user.js) (v144)
y unos pocos ajustes propios (`/opt/cti/firefox/ctidistro-overrides.js`) como valores por defecto de
cualquier perfil. Se cambian en `about:config`. Lo que más se nota:

- Borra las cookies al cerrar, así que hay que volver a iniciar sesión. Las identidades de `cti-persona`
  las conservan.
- Avisa antes de abrir una página sin HTTPS.
- WebRTC está desactivado: las videollamadas no funcionan hasta activar `media.peerconnection.enabled`.
- El DNS va por Quad9 sin filtrado, para poder abrir dominios maliciosos.
- Al abrirlo por primera vez descarga las extensiones de `addons.mozilla.org`: elige antes el perfil de red.

## Captura de páginas (`cti-evidence url`)

La página capturada puede ser maliciosa y su dueño puede leer los registros del servidor.

- **Aislamiento.** Chromium se ejecuta con su sandbox, que en Debian 13 usa los *user namespaces* del kernel. Ni
  Debian ni `etc/sysctl.d/90-ctidistro.conf` los restringen (Podman sin root también los necesita), así que no
  hace falta el paquete `chromium-sandbox`, que añadiría un binario setuid root. Si los desactivas, instálalo.
- **Si no hay sandbox, no hay captura.** `cti-evidence` avisa y guarda solo lo que descarga wget (HTML y WARC),
  que no ejecuta nada. Nunca recurre a `--no-sandbox`. Ocurre, por ejemplo, si se ejecuta como root.
- **Sin rastro entre capturas.** El PNG y el PDF usan cada uno un perfil temporal nuevo, que se borra al terminar:
  ni cookies ni almacenamiento pasan de una captura a otra, ni se mezclan con tu perfil de Chromium. wget no
  apunta los sitios visitados en `~/.wget-hsts`.
- **User-Agent.** Sin tocar nada, Chromium anunciaría `HeadlessChrome` y wget `Wget/...`. Los dos envían el de
  Chrome en Linux con la versión del Chromium instalado:
  `Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/156.0.0.0 Safari/537.36`.
  No se hace pasar por Windows, más común, porque JavaScript y las cabeceras `Sec-CH-UA` seguirían diciendo Linux:
  la contradicción llama más la atención que el sistema. El WARC conserva el que se envió.

Lo que sigue siendo visible para el sitio:

- Tres visitas seguidas y sin cookies desde la misma IP (PNG, PDF y wget). La IP depende de `cti-netprofile`.
- wget no ejecuta JavaScript, no pide imágenes y no envía las mismas cabeceras ni el mismo saludo TLS que Chromium.
  Basta para que no destaque en un registro de accesos, no para superar un sistema antibots.
- Un script puede detectar el modo headless (por ejemplo, por el tamaño de pantalla de 800x600) y ver la zona
  horaria del equipo. Si eso importa, abre la página con la identidad de `cti-persona` y registra la captura manual.

Además, cada lanzamiento de Chromium contacta con servicios de Google (`update.googleapis.com`,
`accounts.google.com`, `edgedl.me.gvt1.com`...) para buscar componentes. El sitio capturado no lo ve y ese tráfico
sigue el perfil de red activo, pero sí lo ve quien observe la red en `direct`. Las opciones de Chromium que se
han probado no lo eliminan.

`tests/check-evidence.sh` comprueba el aislamiento, los perfiles y el User-Agent con Chromium real en cada push.

## Identidades ficticias (`cti-persona`)

Cada identidad (sock puppet) vive en `~/.local/share/cti/personas/NOMBRE` con permisos 700:

| Elemento | Qué aporta |
|---|---|
| Perfil de Firefox propio | Cookies, historial, caché y extensiones separados de cualquier otra identidad; se lanza con `--no-remote` para no compartir proceso |
| `user.js` endurecido | `resistFingerprinting` (zona horaria UTC, idioma en-US, ventana estándar), WebRTC y geolocalización desactivados, sin conexiones especulativas ni contraseñas guardadas |
| Red obligatoria | Se fija al crearla (`--net` con `direct`, `vpn` o `tor`, sin valor por defecto) y `open` se niega a lanzar el navegador si `cti-netprofile` no está en esa red; en `tor` además verifica que la salida es Tor |
| Bóveda KeePassXC propia | Credenciales, teléfono, correo y datos de la leyenda de cada identidad, con contraseña distinta |
| Diario `journal.csv` | Alta, cada apertura y cierre con fecha UTC, perfil de red e IP de salida, cambios de red y notas: permite reconstruir desde dónde se usó cada identidad |
| Carpeta de descargas y lanzador | Las descargas no se mezclan; el lanzador aparece en la carpeta OPSEC del menú |

```bash
cti-persona new ana-osint --net vpn       # pide la contraseña de su bóveda
sudo cti-netprofile vpn
cti-persona open ana-osint
cti-persona note ana-osint "Alta en foro X; verificación con número virtual"
cti-persona list
```

La identidad no oculta lo que el analista hace dentro del navegador: el patrón de uso, los horarios y
el estilo de escritura siguen siendo huella. El diario y las notas sirven para mantener la coherencia de
la leyenda y para demostrar, si hace falta, que la identidad nunca salió por la red real.

## Zona sucia (`cti-dirty`)

Todo lo recolectado (documentos, imágenes, páginas guardadas, adjuntos, muestras) se considera hostil.
`cti-dirty` nunca abre el original: copia el fichero a una carpeta desechable que Firejail monta como
home, ejecuta la aplicación dentro y borra la carpeta al cerrar.

| Barrera | Cómo |
|---|---|
| Sin red | `net none`: espacio de nombres de red propio con solo `lo`; un documento no puede avisar a nadie de que se ha abierto ni descargar una segunda fase |
| Sin datos del analista | `--private=CARPETA`: el home es la carpeta desechable; casos, claves API, bóvedas y perfiles de las identidades no existen dentro |
| Sin medios ni sockets sensibles | `disable-mnt` (/media, /mnt, /run/media); agentes GnuPG y de claves, audio bloqueados; en Wayland sin acceso a X11 (`--x11=none`) |
| Sin privilegios | Sin capacidades, `nonewprivs`, `noroot`, seccomp, `/dev` mínimo, sin 3D, cámara, micrófono ni U2F |
| Bus de sesión filtrado | LibreOffice y Firefox sin bus; las aplicaciones GTK solo pueden registrar su propio nombre |
| Aplicación prudente | LibreOffice en modo lectura con perfil nuevo (macros sin firmar desactivadas); HTML en Firefox sin JavaScript salvo `--js` |

Ejecutables, archivos comprimidos y tipos desconocidos no se abren: para ellos están `cti-dirty triage`
(hashes, ClamAV, pdfid, oleid/olevba, capa, ExifTool y YARA, también ejecutados dentro de la sandbox,
porque los analizadores procesan contenido hostil) y `cti-dirty shell` (terminal sin red con los
ficheros copiados). Cada uso queda en `~/.local/share/cti/dirty.log` con el SHA-256.

`cti-dirty selftest` verifica el aislamiento real en la máquina; la CI lo ejecuta con Firejail en cada
push. El issue original proponía además un usuario `quarantine` separado. Se descartó porque, en Wayland,
dar a otro usuario una aplicación gráfica exige abrirle el socket del compositor y el directorio de
runtime, lo que debilita el aislamiento en lugar de reforzarlo.

Los medios extraíbles que monta el escritorio llevan `noexec,nosuid,nodev` (udisks2): un USB recibido
no puede ejecutar nada por doble clic.

## Reglas operativas que la herramienta no puede sustituir

- Nunca iniciar sesión con cuentas reales en el mismo navegador que las personas ficticias.
- Dar de alta las personas ficticias desde la red y dispositivo que se usará después con ellas.
- Registrar cada evidencia en el momento de recolectarla, no al final del día.
- Limpiar metadatos (`mat2`) de todo lo que se comparta fuera del equipo.
- Mantener el cumplimiento legal: RGPD/LOPDGDD para datos personales, términos de servicio de las
  plataformas y autorización documentada del cliente para cada investigación.
