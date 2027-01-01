#!/bin/bash
# The version a build gets, for the version in Info.plist. Until 3.0.0 is released, Info.plist on this line keeps the
# number of a published 2.x, because the commit that changes it is what the Release workflow publishes (AGENTS.md
# "The 3.0 line"). An app with that number would be offered the next 2.x as an update, and look like one in Settings.
set -euo pipefail
version=${1:?Expected the version in Info.plist}
if [[ ${version%%.*} -lt 3 ]]; then version=3.0.0; fi
echo "$version"
