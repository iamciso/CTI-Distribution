# Manual de usuario

CTI Distribution es una distribución Debian 13 para analistas de ciberinteligencia, OSINT y
responsables de seguridad con enfoque de gobernanza. Este manual explica cómo arrancarla, cómo está
organizada y cómo realizar los flujos de trabajo habituales. Para el diseño interno ver
[arquitectura.md](arquitectura.md); para el modelo de amenazas y los controles, [opsec.md](opsec.md).

## 1. Requisitos y modos de uso

| Modo | Cómo | Requisitos |
|---|---|---|
| En vivo (amnésico) | Arrancar la ISO desde USB o DVD; nada se guarda al apagar | 4 GB de RAM, procesador x86-64 |
| En vivo con persistencia cifrada | La misma ISO más una partición LUKS etiquetada `persistence` | USB de 16 GB o más |
| Instalado | Menú *8. Gobernanza y cumplimiento > Instalar en disco* (Calamares) | Disco de 30 GB (40 recomendados), UEFI o BIOS |
| Máquina virtual | Cualquiera de los anteriores en VirtualBox, VMware o QEMU | 4 GB de RAM, 2 CPU, gráficos VMSVGA/virtio |

La ISO es híbrida: se graba en USB con `dd`, Rufus (modo DD) o Ventoy, y arranca en BIOS y en UEFI
con Secure Boot activado.

Usuario en vivo: `analyst` (contraseña `live`, sin contraseña para `sudo`). En un sistema instalado
el usuario, la contraseña y la contraseña de cifrado son los que se elijan en el instalador.

## 2. Primeros minutos

1. Al iniciar sesión aparece un aviso de bienvenida con la guía rápida (`~/README-ctidistro.txt`).
2. Comprueba la postura de red antes de investigar:

   ```bash
   cti-netcheck
   ```

   Muestra el perfil de red activo, las interfaces, la MAC actual frente a la permanente (aleatoria por
   defecto), la IP pública, si el tráfico sale por Tor y qué resolvedor DNS ven los terceros.

   Si la investigación no debe salir con tu IP, activa antes un perfil con kill switch:

   ```bash
   sudo cti-netprofile vpn      # conecta primero la VPN; solo saldrá tráfico por el túnel
   sudo cti-netprofile tor      # todo el TCP y el DNS por Tor; UDP, ICMP e IPv6 bloqueados
   sudo cti-netprofile direct   # volver a la normalidad
   ```
3. Guarda las claves API de los servicios que uses. Se almacenan en `~/.config/cti/keys.env`
   (permisos 0600) y se exportan automáticamente en cada terminal nuevo:

   ```bash
   cti-keys set SHODAN_API_KEY
   cti-keys list
   ```

4. Descarga los catálogos públicos de referencia (ATT&CK, D3FEND, CAPEC, CWE, KEV, EPSS, NIST CSF
   2.0, SP 800-53, ThreatFox, URLhaus) en `~/cti-data`:

   ```bash
   cti-feeds
   ```

   ATT&CK y CAPEC ya vienen en la imagen (`/opt/cti/data`), así que se puede trabajar sin este paso.

5. Verifica que todas las herramientas están presentes:

   ```bash
   cti-smoke-test
   ```

Recuerda **Ctrl+Alt+Mayús+Retroceso**: es el apagado de emergencia, para cuando alguien va a hacerse con el equipo
encendido. Avisa durante un segundo y apaga sin guardar nada. Más en `docs/opsec.md`.

## 3. El menú de herramientas

El menú (icono superior izquierdo o tecla Super) y la parrilla de aplicaciones agrupan las
herramientas por funcionalidad, al estilo de Kali:

| Categoría | Contenido |
|---|---|
| 1. Reconocimiento | Dominios, subdominios, DNS, certificados, huella web, buscadores de dispositivos, vigilancia RSS |
| 2. Personas y redes sociales | Nombres de usuario, correos, teléfonos, cuentas Google, Instagram, Telegram, archivado de publicaciones |
| 3. Ficheros, medios y metadatos | ExifTool, mat2, OCR, triaje de PDF y Office, carving, esteganografía, códigos QR |
| 4. Análisis CTI | CyberChef, ATT&CK Navigator, YARA, capa, Sigma, IOCs, VirusTotal, GreyNoise, secretos en repositorios, JupyterLab |
| 5. OPSEC y anonimato | Apagado de emergencia, Tor Browser, OnionShare, OpenSnitch, KeePassXC, discos cifrados, BleachBit, Firejail |
| 6. Evidencias e informes | `cti-case`, `cti-evidence`, `cti-report`, CherryTree, LibreOffice, Thunderbird, warcio, OpenTimestamps |
| 7. Plataformas | OpenCTI, MISP, SpiderFoot, CISO Assistant, DFIR-IRIS, Timesketch, GoPhish y Miniflux (en contenedores) |
| 8. Gobernanza y cumplimiento | Lynis, OpenSCAP, testssl, ssh-audit, checkdmarc, OSCAL, Trivy, Grype, Syft, instalador |

Las herramientas de terminal se abren con `cti-run`: una ventana muestra la ayuda del comando y deja
un shell listo para usarlo. El menú se genera a partir de `/opt/cti/menu/tools.tsv`; para añadir una
herramienta basta con una línea en ese fichero y ejecutar `sudo python3 /opt/cti/menu/generate-menu.py`
seguido de `sudo dconf update`.

## 4. Flujos de trabajo

### 4.1 Investigación OSINT con cadena de custodia

1. Crea el caso y anota los requisitos de información en `informe/informe-inteligencia.md`:

   ```bash
   cti-case new 2026-09-ejemplo --titulo "Suplantación de ejemplo.es" --tlp amber
   ```

   Queda activo: lo que registres con `cti-evidence` y los documentos de `cti-report new` van a
   `~/Casos/2026-09-ejemplo`. `cti-case use OTRO` cambia de caso y `cti-case list` los muestra.

2. Elige el perfil de red y compruébalo: `sudo cti-netprofile vpn` o `sudo cti-netprofile tor` y
   después `cti-netcheck` (debe mostrar la IP del túnel o `Tor: SI`). Si el túnel cae, el kill switch
   corta toda la salida en lugar de dejar escapar tu IP. Para una sola herramienta sin cambiar de perfil
   sirven Tor Browser o `proxychains4` con `sudo systemctl start tor`.
   Si necesitas iniciar sesión en plataformas, hazlo siempre con una identidad ficticia de `cti-persona`,
   nunca en el Firefox normal ni con cuentas reales:

   ```bash
   cti-persona new ana-osint --net vpn     # una vez: perfil, bóveda KeePassXC y diario propios
   cti-persona open ana-osint              # se niega si el perfil de red activo no es vpn
   cti-persona note ana-osint "Alta en foro X"
   ```
3. Recolecta con las herramientas de las categorías 1 y 2. Ejemplos:

   ```bash
   theHarvester -d ejemplo.es -b crtsh,duckduckgo
   subfinder -d ejemplo.es -silent | dnsx -silent | httpx -silent -title
   sherlock usuario_objetivo
   holehe correo@ejemplo.es
   ```

4. Nunca abras directamente lo que descargues o recibas. En Nautilus, clic derecho > Scripts >
   *Abrir en zona sucia* o *Triaje en zona sucia*, o desde un terminal:

   ```bash
   cti-dirty triage adjunto.docx        # hashes, ClamAV, oleid/olevba, metadatos; sin red
   cti-dirty open adjunto.docx          # LibreOffice de solo lectura, sin red ni acceso a tu home
   cti-dirty shell paquete.zip          # terminal sin red para extraer y examinar
   ```

5. Captura cada página relevante como evidencia. `cti-evidence url` guarda PNG, PDF, HTML y WARC,
   calcula el SHA-256, anota analista, fecha UTC y nota, y sella el hash con OpenTimestamps:

   ```bash
   cti-evidence url https://ejemplo.es/pagina "Perfil público del objetivo"
   cti-evidence captura.png "Captura manual"
   cti-case verify                      # comprueba todas las evidencias del caso
   ```

   Cada captura son tres visitas al sitio desde tu red actual; `docs/opsec.md` explica qué ve el sitio.
   Los ficheros de fuera del caso se copian a `evidencias/` y el original no se toca. El registro es
   `manifiesto.csv`. Sin caso activo, todo se acumula en `~/Evidence/manifest.csv`.
6. Limpia los metadatos de lo que vayas a publicar (`mat2 fichero`), siempre sobre una copia: modificar una
   evidencia registrada invalida su hash.
7. Rellena el informe del caso (escala Admiralty para las fuentes, niveles de confianza, etiqueta TLP) y
   genera el PDF. La tabla *Indicadores y técnicas* admite dominios, IP, URL, correos y hashes, también
   desactivados (`hxxps://malo[.]es`):

   ```bash
   cti-report build                     # PDF del informe del caso activo
   cti-case export                      # informe/2026-09-ejemplo.stix.json
   ```

   El paquete STIX 2.1 contiene las evidencias, los indicadores y el resumen, marcados con el TLP del informe.
   No lleva tu usuario ni el nombre del equipo, pero sí las notas que pusiste a cada evidencia: revísalo antes
   de compartirlo. En OpenCTI se importa desde *Data > Import*; en MISP, con *Import from… > STIX 2*. Volver a
   exportar e importar actualiza los mismos objetos en OpenCTI, sin duplicarlos.
8. Cierra el caso:

   ```bash
   cti-case close                       # ~/Casos/entregas/2026-09-ejemplo-FECHA.zip y su .sha256
   ```

   No se cierra si falta o ha cambiado alguna evidencia. Los hashes de toda la entrega (`SHA256SUMS`) se sellan
   con OpenTimestamps, así que hace falta red. Quien la reciba la comprueba con `sha256sum -c SHA256SUMS`. Las
   notas de trabajo quedan fuera salvo con `--con-notas`, y el ZIP no va cifrado: para enviarlo,
   `age -p entrega.zip > entrega.zip.age`. `cti-case reopen` permite seguir trabajando en él.

### 4.2 Panorama de amenazas o perfil de actor

1. Dibuja las técnicas del actor en ATT&CK Navigator y consulta el catálogo desde Python. Todo funciona sin
   conexión; con red, `cti-feeds` descarga antes las versiones más recientes:

   ```bash
   cti-offline navigator
   cti-offline list                    # versión y fecha de los catálogos en uso
   cti-python -c "import json; d=json.load(open('/opt/cti/data/attack-enterprise.json')); print(len(d['objects']))"
   ```

2. Prioriza vulnerabilidades con KEV y EPSS (`~/cti-data/cisa-kev.json`, `epss.csv.gz`) desde
   JupyterLab (kernel *Python (CTI)*) o VisiData.
3. Contrasta hipótesis con la matriz ACH (`cti-report new matriz-ach`).
4. Publica el informe con `cti-report build`, indicando la etiqueta TLP en la cabecera.

### 4.3 Análisis sin conexión

`cti-offline cyberchef`, `cti-offline navigator` y `cti-offline docs` abren en Firefox las copias incluidas en la
imagen. Las sirve un pequeño servidor que solo atiende a este equipo, y el navegador tiene prohibido cargar nada
de fuera desde esas páginas: lo que pegues en CyberChef no sale. Por lo mismo, sus operaciones que consultan
Internet (*HTTP request*, *DNS over HTTPS*, mapas) no funcionan ahí. El servidor se para al cerrar la sesión o con
`cti-offline stop`.

El Navigator usa el catálogo de ATT&CK más reciente entre el de la imagen y el de `~/cti-data`. Los enlaces a
`attack.mitre.org` de cada técnica sí salen a Internet si los pulsas.

### 4.4 Auditoría y cumplimiento

- Postura de correo del dominio: `checkdmarc ejemplo.es`.
- Configuración TLS y SSH de servicios propios: `testssl servidor:443`, `ssh-audit servidor`.
- Hardening de un sistema: `sudo lynis audit system` o, sobre la propia estación, `sudo cti-selfaudit`
  (informes en `~/Audit`).
- Dependencias y contenedores: `syft dir:proyecto -o cyclonedx-json`, `grype dir:proyecto`,
  `trivy image imagen:tag`, `osv-scanner -r proyecto`.
- Marcos de control en OSCAL (`trestle`), catálogo NIST 800-53 y CSF 2.0 en `~/cti-data`.
- Registro de riesgos, política de seguridad, playbook de incidentes y cuestionario de proveedores:
  `cti-report list` muestra las plantillas disponibles.
- Plataforma GRC completa: `cti-stack up ciso-assistant` (ver `docs/plataformas.md`).

### 4.5 Gestión de incidentes y casos

DFIR-IRIS (casos), Timesketch (líneas de tiempo) y MISP (compartición) se arrancan con `cti-stack up
iris`, `timesketch` o `misp` (ver `docs/plataformas.md`). Para el triaje de correos y ficheros sospechosos sin abrirlos: `unfurl` para URLs,
`olevba` y `oleid` para Office, `pdfid` para PDF, `capa` y `yara` para binarios, todo dentro de
`firejail` si se necesita ejecutar algo.

## 5. Persistencia cifrada en USB

1. Crea una partición adicional en el USB (o en un segundo disco) y cífrala:

   ```bash
   sudo cryptsetup luksFormat --type luks2 /dev/sdX2
   sudo cryptsetup open /dev/sdX2 persist
   sudo mkfs.ext4 -L persistence /dev/mapper/persist
   sudo mount /dev/mapper/persist /mnt && echo "/home union" | sudo tee /mnt/persistence.conf
   sudo umount /mnt && sudo cryptsetup close persist
   ```

2. Al arrancar, la ISO pide la contraseña del volumen y monta la persistencia.
3. `/home union` conserva solo los datos del usuario (casos, claves, evidencias) y sobrevive a los
   cambios de versión de la ISO. `/ union` conserva todo el sistema, pero debe recrearse al actualizar
   la ISO.

## 6. Instalación en disco

Desde la sesión en vivo, menú *8. Gobernanza y cumplimiento > Instalar en disco*. El asistente
(Calamares) permite borrar el disco con cifrado LUKS de todo el sistema, crea el usuario con los mismos
grupos que el usuario en vivo y deja el sistema con las actualizaciones de seguridad automáticas,
auditd y el cortafuegos activos. Tras instalar:

```bash
sudo cti-update            # paquetes Debian y herramientas (versiones fijadas en los manifiestos)
sudo cti-update --latest   # últimas versiones publicadas de las herramientas externas
cti-extras                 # Obsidian, Logseq, Signal, Element, draw.io, Zotero vía Flathub
```

## 7. Servicios apagados por defecto

Tor, OpenSnitch, ClamAV (freshclam), dnscrypt-proxy, Avahi y USBGuard están instalados pero
apagados; el analista los activa de forma consciente. La instancia `tor@ctidistro` la gestiona
`cti-netprofile tor` y no debe arrancarse a mano; el DNS cifrado se activa con
`sudo cti-netprofile direct --dns-encrypted`, no arrancando dnscrypt-proxy.

```bash
sudo systemctl start tor                  # SOCKS 9050 para proxychains4/torsocks sin cambiar de perfil
sudo systemctl start opensnitch           # la interfaz aparece en la siguiente sesión
sudo freshclam && clamscan -r carpeta
sudo sh -c 'usbguard generate-policy > /etc/usbguard/rules.conf' && sudo systemctl enable --now usbguard usbguard-dbus
```

## 8. Resolución de problemas

| Síntoma | Causa y solución |
|---|---|
| ¿Qué versión hay de una herramienta? | `cti-inventory` lo lista todo en JSON; por ejemplo `cti-inventory \| jq '.go'` |
| Una herramienta no aparece en `cti-smoke-test` | Revisa `/opt/cti/manifests/*-failed.txt`; `sudo cti-update pipx` (o `go`, `release`) la reintenta |
| GDM no arranca tras cambiar de ISO con persistencia `/ union` | El `/etc/passwd` antiguo enmascara al nuevo; recrea el volumen o usa `/home union` |
| El instalador rechaza el disco | Exige 30 GB libres; la imagen descomprimida ocupa unos 15 GB |
| El instalador tarda minutos en "recopilando información" | os-prober se bloquea con instalaciones antiguas en el disco; bórralas antes (`sudo sgdisk --zap-all /dev/sdX`) |
| GRUB pide contraseña y cae a su consola | Volúmenes LUKS2 con Argon2 no son compatibles con GRUB; el instalador usa LUKS1 por este motivo |
| OpenSCAP marca todas las reglas como no aplicables | trixie aún no incluye la guía SSG de Debian 13; usa el resultado de Lynis |
| Sin teclado ni USB en hardware real | Pasa con la ISO #14 y anteriores: USBGuard arrancaba con una política vacía. Usa una imagen nueva |
| Tor no conecta o las fechas no cuadran | Reloj desajustado: `cti-timesync` y `sudo cti-timesync --set` (o `--set "AAAA-MM-DD HH:MM"` si el desfase es muy grande) |
| No salta la página de acceso del wifi (hotel, aeropuerto) | La detección automática está desactivada: abre `http://neverssl.com` en Firefox |
| No aparecen las impresoras o los nombres `.local` | El descubrimiento por la red está apagado; ver "Huella del sistema" en `docs/opsec.md` |
| `cti-persona open` dice que el perfil de red no coincide | Es intencionado: activa la red de la identidad (`sudo cti-netprofile vpn`) o cámbiala de forma consciente con `cti-persona set NOMBRE --net RED` |
| `cti-dirty open` dice que no abre ese tipo | Ejecutables, comprimidos y tipos desconocidos no se abren: `cti-dirty triage FICHERO` o `cti-dirty shell FICHERO` |
| El equipo se ha apagado de golpe | ¿Ctrl+Alt+Mayús+Retroceso? Es el apagado de emergencia; se cambia o se quita en Configuración > Teclado > Atajos personalizados |
| Una aplicación no arranca en la zona sucia | `cti-dirty selftest` comprueba el aislamiento; `cti-dirty open --dry-run FICHERO` muestra la orden exacta de Firejail para probarla a mano |
| No puedo ejecutar un programa desde un USB | Es intencionado (`noexec`): cópialo al disco y analízalo con `cti-dirty triage` antes de nada |
| Sin red tras `cti-netprofile vpn` | Es el kill switch: el túnel no está arriba o la VPN no entrega DNS; `sudo cti-netprofile status`, reconecta la VPN y vuelve a aplicar el perfil, o `sudo cti-netprofile direct` |
| Sin DNS tras `cti-netprofile direct --dns-encrypted` | La red bloquea los resolvedores cifrados o hay un portal cautivo: `sudo cti-netprofile direct`, inicia sesión en el portal y vuelve a activarlo |
| Un contenedor no tiene Internet | Sigue el perfil de red: en `vpn` solo sale por el túnel y en `tor` solo TCP y DNS por Tor. Si acabas de cambiar de perfil, `cti-stack down` y `cti-stack up` |
| `permission denied` al publicar un puerto menor de 1024 | Los contenedores no tienen root: usa un puerto a partir de 1024 (`-p 127.0.0.1:8080:80`) |
| Otro equipo de la red no ve una plataforma publicada | Es intencionado: el cortafuegos solo permite abrirlas desde el propio equipo (`127.0.0.1`) |
| `cti-netprofile tor` tarda o `cti-netcheck` no dice `Tor: SI` | Tor aún se está conectando: `journalctl -u tor@ctidistro -f`; en redes que bloquean Tor hacen falta puentes (`Bridge` en `/etc/tor/instances/ctidistro/torrc`) |
| VirtualBox muy lento en Windows | Hyper-V o WSL2 activos obligan a VirtualBox a usar su modo de compatibilidad |
