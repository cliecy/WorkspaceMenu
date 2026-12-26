#!/bin/bash
# The switching checks on a Mac in use, as one command. See README.md here. The first use of a checkout: gate.sh build
#   gate.sh <label> [switch burst keys move life load energy]
#   gate.sh build | gate.sh table <label>
set -e
here="$(cd "$(dirname "$0")" && pwd)"
for python in python3.14 python3.13 python3.12 python3.11 python3; do
  command -v "$python" >/dev/null && "$python" -c 'import tomllib' 2>/dev/null && break
done
exec "$python" -B "$here/gate.py" "$@"
