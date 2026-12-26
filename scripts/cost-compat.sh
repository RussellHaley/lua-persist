#!/bin/bash
set -euo pipefail
tmp=$(mktemp -d build/rc2.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
for phase in seed upgrade check; do
    lua spec/cost/upgrade.lua "$phase" "$tmp/original"
done
