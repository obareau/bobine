#!/bin/sh
# Lance Bobine depuis le dépôt, sans rien installer.
cd "$(dirname "$(readlink -f "$0")")" && exec python3 -m bobine "$@"
