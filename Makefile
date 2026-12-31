BLOOD ?= blood

.PHONY: check inception
check:
	$(BLOOD) check
	$(BLOOD) lint
	$(BLOOD) test --release

inception:
	$(BLOOD) run veil.inception.main -- --listen 127.0.0.1:8443
