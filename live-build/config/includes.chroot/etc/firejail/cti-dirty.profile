# Zona sucia de CTI Distribution (cti-dirty): ficheros recolectados abiertos sin red, con un home
# desechable, sin medios extraíbles, sin dispositivos ni capacidades. Tras cualquier cambio en este
# fichero ejecuta "cti-dirty selftest", que comprueba el aislamiento real.
include disable-common.inc
include disable-programs.inc
include disable-xdg.inc

# Medios extraíbles y montajes (/mnt, /media, /run/media, /run/mount)
disable-mnt

# Sockets del usuario que una aplicación comprometida podría usar: agentes de claves y audio
blacklist ${RUNUSER}/gnupg
blacklist ${RUNUSER}/keyring
blacklist ${RUNUSER}/gcr
blacklist ${RUNUSER}/pulse
blacklist ${RUNUSER}/pipewire-0
blacklist ${RUNUSER}/pipewire-0-manager

# Sin red: espacio de nombres de red propio con solo la interfaz de loopback
net none
protocol unix,inet,inet6,netlink

# Sin privilegios
caps.drop all
nonewprivs
noroot
nogroups
seccomp

# Sin dispositivos ni hardware
private-dev
private-tmp
nodvd
noinput
nosound
notv
nou2f
novideo
no3d
machine-id

# Bus de sistema cerrado; el bus de sesión lo filtra cti-dirty por aplicación
dbus-system none
