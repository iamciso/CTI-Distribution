// Ajustes de CTI Distribution sobre arkenfox (/opt/cti/firefox/arkenfox-user.js, licencia MIT).
// build-prefs.sh une los dos en /etc/firefox-esr/ctidistro.js como valores por defecto del sistema: valen
// para cualquier perfil, también los de cti-persona, y se pueden cambiar en about:config.

// WebRTC desactivado: arkenfox solo limita las IP que muestra. Reactívalo para videollamadas.
pref("media.peerconnection.enabled", false);
// Sin sondeos ni balizas al salir de una página.
pref("browser.send_pings", false);
pref("beacon.enabled", false);
pref("geo.enabled", false);
// La infraestructura investigada suele tener TLS antiguo: se avisa en el candado, no se bloquea.
pref("security.ssl.require_safe_negotiation", false);
