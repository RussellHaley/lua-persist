#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
phone=${PHONE_ROOT:-$HOME/feature-phone/software}
src=${LUA_SRC:-$phone/third_party/lua}
tmp=$(mktemp -d build/lua32.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
cp "$src"/*.[ch] "$tmp/"
python3 - "$tmp/luaconf.h" <<'PY'
import re,sys
from pathlib import Path
p=Path(sys.argv[1])
s,n=re.subn(r'(?m)^#define LUA_32BITS\s+0$', '#define LUA_32BITS 1',p.read_text())
assert n==1
p.write_text(s)
PY
cc -O2 -I"$tmp" -I"$phone/third_party/sqlite" -DMAKE_LIB -DLP_NATIVE "$tmp/onelua.c" spec/runner.c native/{tree,lp_native}.c build/{sql-kv,sql-vfs}.o -o "$tmp/runner" -lm -pthread
echo 'assert(math.maxinteger==2147483647 and string.packsize("n")==4) print("PASS Lua integer/number widths",math.maxinteger,string.packsize("n"))' > "$tmp/width.lua"
"$tmp/runner" "$tmp/width.lua"
"$tmp/runner" spec/seven/check.lua "$tmp/windows"
for provider in tree sqlite; do
    "$tmp/runner" spec/sdk/hotpath04.lua "$provider" "$tmp/hotpath-$provider"
    "$tmp/runner" spec/sdk/pquery-windows.lua "$provider" "$tmp/pq-window-$provider"
    for suite in group-index set-index; do
        "$tmp/runner" "spec/sdk/pquery-$suite.lua" "$provider" "$tmp/pq-$suite-$provider" binary
    done
    "$tmp/runner" spec/sdk/bulk04.lua "$provider" "$tmp/bulk-$provider"
    "$tmp/runner" spec/sdk/compound-window.lua "$provider" "$tmp/compound-window-$provider"
    "$tmp/runner" spec/sdk/id-plan.lua "$provider" "$tmp/primary-$provider" binary
    "$tmp/runner" spec/sdk/update-id-plan.lua "$provider" "$tmp/update-plan-$provider" binary
    "$tmp/runner" spec/sdk/native-batch.lua "$provider" "$tmp/native-batch-$provider"
    "$tmp/runner" spec/sdk/update07.lua "$provider" "$tmp/patch-$provider"
    "$tmp/runner" spec/sdk/update04.lua "$provider" "$tmp/update-$provider"
    "$tmp/runner" spec/cost/layout.lua "$provider" "$tmp/layout-$provider"
    "$tmp/runner" spec/cost/count.lua "$provider" "$tmp/count-$provider"
    "$tmp/runner" spec/sdk/contract.lua "$provider" "$tmp/sdk-$provider" binary
    "$tmp/runner" spec/sdk/index-rebuild.lua "$provider" "$tmp/index-$provider" binary
    "$tmp/runner" spec/sdk/index-check.lua "$provider" "$tmp/index-check-$provider" binary
    if [[ $provider == tree ]]; then
        for location in database workspace alternating; do
            "$tmp/runner" spec/sdk/index-package.lua "$tmp/index-package-$location" - "$location"
        done
    fi
    for layout in classic binary; do
        "$tmp/runner" spec/sdk/floats.lua "$provider" "$tmp/floats-$provider-$layout" "$layout"
    done
    "$tmp/runner" spec/run.lua "$provider" "$tmp/$provider"
    "$tmp/runner" spec/footprint/check.lua "$provider" "$tmp/features-$provider"
    if [ "$provider" = tree ]; then "$tmp/runner" spec/reclaim/check.lua tree "$tmp/reclaim"; "$tmp/runner" spec/footprint/space.lua tree "$tmp/space"; fi
    "$tmp/runner" spec/memory/check.lua "$provider" "$tmp/memory-$provider"
    "$tmp/runner" spec/lookup/check.lua "$provider" "$tmp/lookup-$provider"
    "$tmp/runner" spec/study/records.lua "$provider" "$tmp/records-$provider"
    "$tmp/runner" spec/model.lua "$provider" "$tmp/model-$provider"
    "$tmp/runner" spec/limits.lua "$provider" "$tmp/limit-$provider"
    for phase in write version fail first finish empty; do
        "$tmp/runner" spec/journal.lua "$provider" "$tmp/jobs-$provider" "$phase"
    done
done
