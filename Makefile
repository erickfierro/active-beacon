.PHONY: build test app install setup-signing clean

build:
	swift build

test:
	swift test

app:
	./scripts/build-app.sh

install:
	./scripts/install.sh

setup-signing:
	./scripts/setup-signing.sh

clean:
	swift package clean
	rm -rf dist
