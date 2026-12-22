.DEFAULT_GOAL := doctor
TARGET ?= legacy
DEVICE ?=
export TARGET DEVICE

.PHONY: bootstrap doctor prepare build deploy deploy-usb
bootstrap:
	python3 scripts/modern-legacy.py bootstrap

doctor:
	python3 scripts/modern-legacy.py doctor

prepare:
	python3 scripts/modern-legacy.py prepare "$$TARGET"

build:
	python3 scripts/modern-legacy.py build "$$TARGET"

deploy:
	python3 scripts/modern-legacy.py deploy "$$TARGET" "$$DEVICE"

deploy-usb:
	python3 scripts/modern-legacy.py deploy-usb "$$TARGET" "$$DEVICE"
