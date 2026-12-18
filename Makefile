.PHONY: all build install run test package clean cheatsheet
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

cheatsheet:
	@python3 scripts/cheatsheet.py

clean:
	@rm -rf build
