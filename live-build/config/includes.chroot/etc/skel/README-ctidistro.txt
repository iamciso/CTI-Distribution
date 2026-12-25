CTI Distribution - guia rapida
==============================

Antes de investigar:
  sudo cti-netprofile vpn    Kill switch: solo sale trafico por la VPN (conectala antes).
  sudo cti-netprofile tor    Todo el TCP y el DNS por Tor; UDP, ICMP e IPv6 bloqueados.
  sudo cti-netprofile direct Volver a la normalidad (estado tras cada arranque).
  sudo cti-netprofile direct --dns-encrypted   Salida directa con el DNS cifrado.
  cti-netcheck               Comprueba perfil, IP publica, Tor, DNS y MAC.
  cti-timesync               Desfase del reloj por HTTPS (sudo cti-timesync --set lo corrige).
  sudo systemctl start tor   Tor SOCKS 9050 para proxychains4/torsocks sin cambiar de perfil.

Durante la investigacion:
  cti-case new NOMBRE                Carpeta del caso, activa para cti-evidence y cti-report.
  cti-case export / close            Paquete STIX para OpenCTI o MISP / ZIP de entrega sellado.
  cti-persona new NOMBRE --net vpn   Identidad ficticia: Firefox, boveda y diario propios.
  cti-persona open NOMBRE            Solo abre si el perfil de red activo es el suyo.
  cti-dirty triage FICHERO           Analisis sin red de un fichero recolectado.
  cti-dirty open FICHERO             Abrir una copia sin red ni acceso a tu home (o Nautilus >
                                     clic derecho > Scripts > Abrir en zona sucia).
  cti-evidence <fichero> "nota"   Hashea y registra el fichero en el caso activo (o en ~/Evidence)
  Firefox incluye Multi-Account Containers para separaciones ligeras.

Si alguien va a hacerse con el equipo encendido:
  Ctrl+Alt+Mayus+Retroceso   Corta la red, cierra los discos cifrados y apaga. No guarda nada.
  cti-panic --wipe-ram       Lo mismo y ademas sobrescribe la memoria (tarda mas).

Plataformas (en contenedores, con tu usuario y sin sudo):
  cti-stack list             OpenCTI, MISP, DFIR-IRIS, Timesketch, SpiderFoot...
  cti-stack up misp          La prepara, la arranca y muestra direccion y contrasena.
  cti-stack down misp        La para sin perder los datos.

Sin conexion (todo esta en la imagen; lo que pegues no sale del equipo):
  cti-offline cyberchef      Descodificar, descifrar y transformar datos.
  cti-offline navigator      Mapas de tecnicas ATT&CK con los catalogos locales.
  cti-offline docs           Esta documentacion completa, en el navegador.

Comprobar la imagen:
  cti-smoke-test             Verifica que las herramientas clave estan instaladas.
  /opt/cti/manifests/*-failed.txt   Herramientas que fallaron al construir la imagen (si las hay).
  Menu de aplicaciones: herramientas por categorias (1. Reconocimiento ... 7. Plataformas).

Gobernanza y reporting:
  cti-keys set NOMBRE        Guarda una clave API (Shodan, VirusTotal, Censys...).
  cti-feeds                  Descarga ATT&CK, KEV, EPSS, CWE, NIST CSF y 800-53 en ~/cti-data.
  cti-report list            Plantillas (informe, ACH, riesgos, auditoria, politica, playbook).
  cti-report build doc.md    Genera PDF/DOCX con pandoc.
  sudo cti-selfaudit         Lynis + OpenSCAP contra esta estacion (informes en ~/Audit).
  cti-evidence url <URL>     Captura PNG, PDF, HTML y WARC con hash y sello OpenTimestamps.
  sudo cti-update            Actualiza paquetes y herramientas (sistemas instalados).
  cti-extras                 Obsidian, Signal, Element, draw.io... via Flathub.
  Instalar en disco: menu 8. Gobernanza > Instalar en disco (Calamares, con cifrado).

Scripting y notebooks:
  cti-python                 Python con stix2, pymisp, taxii2-client, pandas...
  jupyter notebook           Kernel "Python (CTI)"
