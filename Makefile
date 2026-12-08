.PHONY: build app run test clean install uninstall icon

INSTALL_DIR ?= /Applications

build:
	swift build

app:
	./scripts/build-app.sh

run: app
	open build/BatteryWidget.app

test:
	swift test

clean:
	rm -rf .build build

install: app
	mkdir -p "$(INSTALL_DIR)"
	ditto build/BatteryWidget.app "$(INSTALL_DIR)/BatteryWidget.app"
	@echo "Installed to $(INSTALL_DIR)/BatteryWidget.app"

uninstall:
	rm -rf "$(INSTALL_DIR)/BatteryWidget.app"

icon:
	./scripts/make-icon.sh
