#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
temp=$(mktemp -d "$PWD/build/host/deliveries.XXXXXX")
trap 'rm -rf "$temp"' EXIT
for profile in full runtime maintenance sensitive; do
    for format in source stripped; do
        root="$temp/$profile-$format"
        flags=()
        if [[ $format == stripped ]]; then flags=(--luac luac); fi
        python3 -B scripts/package07.py --profile "$profile" --output "$root" "${flags[@]}"
        lua spec/sdk/package07.lua "$root" "$PWD/build/host" "$root/store" "$profile"
    done
done
if python3 -B scripts/package07.py --profile full --output "$root" 2>"$temp/refusal"; then exit 1; fi
test -f "$root/inventory.json"
