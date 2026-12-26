.PHONY: build clean check check-netprofile check-docker-firewall check-podman check-dns-encrypted check-timesync check-boot-silence boot-test check-persona check-case check-captura check-offline check-panic check-dirty lint

build:
	cd live-build && sudo lb build   # auto/build guarda build.log y devuelve el código de lb build

clean:
	cd live-build && sudo lb clean --purge

check:
	tests/check-packages.sh

check-netprofile:
	sudo tests/check-netprofile.sh

check-docker-firewall:
	sudo tests/check-docker-firewall.sh

check-podman:
	sudo tests/check-podman.sh

check-dns-encrypted:
	sudo tests/check-dns-encrypted.sh

check-timesync:
	tests/check-timesync.sh

boot-test:
	tests/boot-test.sh live-build/*.iso

check-boot-silence:
	tests/check-boot-silence.sh live-build/*.iso

check-persona:
	tests/check-persona.sh

check-case:
	tests/check-case.sh

check-captura:
	tests/check-captura.sh

check-offline:
	sudo tests/check-offline.sh

check-panic:
	sudo tests/check-panic.sh

check-dirty:
	tests/check-dirty.sh

lint:
	shellcheck live-build/auto/* live-build/config/hooks/normal/*.hook.chroot \
	  live-build/config/includes.chroot/opt/cti/lib/*.sh live-build/config/includes.chroot/opt/cti/firefox/*.sh \
	  $$(grep -lE '^#!/bin/(ba)?sh' live-build/config/includes.chroot/usr/local/bin/*) \
	  live-build/config/includes.chroot/etc/skel/.local/share/nautilus/scripts/* tests/*.sh tools/release/*.sh
