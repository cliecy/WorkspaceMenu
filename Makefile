.PHONY: all build install run test package clean
all: build

build:
	@bash scripts/build.sh native

install: build
	@sh scripts/install.sh
	@open "$(HOME)/Applications/WorkspaceMenu.app"

run: build
	@open build/WorkspaceMenu.app

test:
	@sh scripts/test.sh

package:
	@bash scripts/build.sh universal
	@sh scripts/package.sh

clean:
	@rm -rf build
