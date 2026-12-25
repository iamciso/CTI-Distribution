# Plataformas en contenedores

Las plataformas grandes no van en la ISO: `cti-stack` descarga el despliegue oficial de cada proyecto y lo
arranca con Podman, **con tu usuario y sin `sudo`**.

```bash
cti-stack list              # plataformas y estado
cti-stack up misp           # la primera vez la prepara; muestra dirección, usuario y contraseña
cti-stack info misp         # los vuelve a mostrar
cti-stack down misp         # la para; los datos se conservan
cti-stack update misp       # versión nueva
cti-stack remove misp       # la borra con todos sus datos (pide confirmación)
```

| Plataforma | Nombre | Dirección | RAM orientativa |
|---|---|---|---|
| OpenCTI: conocimiento CTI en STIX 2.1 | `opencti` | `http://localhost:8080` | 12 GB |
| MISP: compartición de indicadores | `misp` | `https://localhost:10443` | 6 GB |
| DFIR-IRIS: casos e incidentes | `iris` | `https://localhost:8444` | 4 GB |
| CISO Assistant: ISO 27001, NIS2, DORA, ENS | `ciso-assistant` | `https://localhost:8443` | 4 GB |
| Timesketch: líneas de tiempo forenses | `timesketch` | `http://localhost:8445` | 8 GB |
| SpiderFoot: automatización OSINT | `spiderfoot` | `http://localhost:5001` | 2 GB |
| ATT&CK Navigator: mapas de técnicas | `navigator` | `http://localhost:4200` | 2 GB |
| GoPhish: concienciación frente al phishing | `gophish` | `https://localhost:3333` | 2 GB |
| Miniflux: lector RSS | `miniflux` | `http://localhost:8446` | 2 GB |

- **Contraseñas.** Se generan al azar en cada equipo, en lugar de las de ejemplo de cada proyecto. Quedan en
  `~/cti-stacks/NOMBRE`, legibles solo por tu usuario. Los certificados HTTPS son autofirmados: el navegador
  avisará la primera vez.
- **Red.** Solo se abren desde el propio equipo y siguen el perfil de `cti-netprofile` (`docs/opsec.md`). Tras
  cambiar de perfil, `cti-stack down` y `cti-stack up`.
- **Modo en vivo.** Sin persistencia, las imágenes ocupan RAM y los datos se pierden al apagar. Para trabajo
  real, persistencia cifrada o instalación en disco.
- **OpenCTI.** No arranca `xtm-composer`, que exige controlar todos los contenedores del usuario, ni XTM One,
  el asistente de IA. Se activan con `COMPOSE_PROFILES=composer,xtm-one` en `~/cti-stacks/opencti/.env`.
- **Otros contenedores.** `docker` y `docker compose` funcionan (los atiende Podman), con dos diferencias: no
  hay `sudo` y los puertos publicados empiezan en 1024.

`.github/workflows/plataformas.yml` arranca cada una cada semana en un Debian como el de la ISO.
