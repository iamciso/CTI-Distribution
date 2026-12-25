.PHONY: build clean check check-netprofile check-docker-firewall check-dns-encrypted check-persona check-dirty lint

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

check-dns-encrypted:
	sudo tests/check-dns-encrypted.sh

check-persona:
	tests/check-persona.sh

check-dirty:
	tests/check-dirty.sh

lint:
	shellcheck live-build/auto/* live-build/config/hooks/normal/*.hook.chroot \
	  live-build/config/includes.chroot/opt/cti/lib/*.sh \
	  live-build/config/includes.chroot/usr/local/bin/* \
	  live-build/config/includes.chroot/etc/skel/.local/share/nautilus/scripts/* tests/*.sh tools/stacks/*.sh tools/release/*.sh
