#!/bin/bash
set -euo pipefail
python3 scripts/sdk-before.py
tmp=$(mktemp -d build/upgrade.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
for mode in tree mapped sqlite lmdb file; do
  for layout in classic binary; do
    for phase in seed update check; do
      root=build/sdk/before
      if [[ "$phase" == update ]]; then root=.; fi
      lua spec/sdk/compat.lua "$root" "$mode" "$tmp/$mode-$layout" "$layout" "$phase"
    done
    echo "PASS compatibility $mode $layout"
  done
done
lua spec/sdk/protected.lua "${PHONE_ROOT:-$HOME/feature-phone/software}/services/platform/protected_provider.lua" "$tmp/private"
