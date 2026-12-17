.PHONY: build clean check check-netprofile check-persona lint

build:
	cd live-build && sudo lb build 2>&1 | tee build.log

clean:
	cd live-build && sudo lb clean --purge

check:
	tests/check-packages.sh

check-netprofile:
	sudo tests/check-netprofile.sh

check-persona:
	tests/check-persona.sh

lint:
	shellcheck live-build/auto/* live-build/config/hooks/normal/*.hook.chroot \
	  live-build/config/includes.chroot/opt/cti/lib/*.sh \
	  live-build/config/includes.chroot/usr/local/bin/* tests/*.sh tools/stacks/*.sh tools/release/*.sh
