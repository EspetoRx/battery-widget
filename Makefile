.PHONY: build app run test clean install uninstall icon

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
	mkdir -p "$(HOME)/Applications"
	ditto build/BatteryWidget.app "$(HOME)/Applications/BatteryWidget.app"
	@echo "Installed to ~/Applications/BatteryWidget.app"

uninstall:
	rm -rf "$(HOME)/Applications/BatteryWidget.app"

icon:
	./scripts/make-icon.sh
