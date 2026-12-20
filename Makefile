# Unload: common tasks. Run `make help` to list them.
APP := build/Unload.app/Contents/MacOS/Unload

.PHONY: help build test dmg install demo clean

help:            ## list the tasks
	@grep -E '^[a-z]+:.*##' $(MAKEFILE_LIST) | sed 's/:.*## /\t/'

build:           ## build build/Unload.app
	scripts/build.sh

test: build      ## build, then run the tests (fake cards, no hardware needed)
	python3 -m unittest discover -v tests

dmg: build       ## build, then pack build/Unload-<version>.dmg for a release
	scripts/package.sh

install:         ## build, copy to Applications and turn on automatic import
	./install.sh

demo: build      ## preview a screen: make demo SCREEN=settings
	"$(APP)" --demo $(or $(SCREEN),welcome)

clean:           ## delete build output
	rm -rf build
