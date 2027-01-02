#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
temp=$(mktemp -d build/run.XXXXXX)
trap 'rm -rf "$temp"' EXIT
if [ "$#" -eq 0 ]; then set -- memory file; fi
for backend in "$@"; do
    for layout in classic binary; do
        lua spec/cost/count.lua "$backend" "$temp/count-$backend-$layout" "$layout"
        lua spec/sdk/catalog05.lua "$backend" "$temp/catalog-$backend-$layout" "$layout"
        lua spec/sdk/contract.lua "$backend" "$temp/sdk-$backend-$layout" "$layout"
        lua spec/sdk/pquery.lua "$backend" "$temp/pquery-$backend-$layout" "$layout"
        for case in joins operations group-index set-index id-order writes conformance; do
            lua "spec/sdk/pquery-$case.lua" "$backend" "$temp/pq-$case-$backend-$layout" "$layout"
        done
        lua spec/sdk/pquery-tuner.lua "$backend" "$temp/pquery-tuner-$backend-$layout" "$layout"
        if [ "$layout" = binary ]; then lua spec/sdk/pquery-bitmap.lua "$backend" "$temp/pquery-bitmap-$backend"; fi
        lua spec/sdk/floats.lua "$backend" "$temp/floats-$backend-$layout" "$layout"
    done
    lua spec/sdk/pquery-planner.lua "$backend" "$temp/pquery-planner-$backend"
    lua spec/sdk/pquery-windows.lua "$backend" "$temp/pquery-windows-$backend"
    lua spec/cost/layout.lua "$backend" "$temp/dense-$backend"
    lua spec/sdk/reactive.lua "$backend" "$temp/live-$backend"
    lua spec/sdk/rebuild.lua "$backend" "$temp/rebuild-$backend"
    if [ "$backend" != memory ]; then lua spec/sdk/maintenance.lua "$backend" "$temp/maintenance-$backend"; fi
    lua spec/run.lua "$backend" "$temp/db-$backend"
    lua spec/footprint/check.lua "$backend" "$temp/features-$backend"
    case "$backend" in tree|mapped) lua spec/reclaim/check.lua "$backend" "$temp/reclaim-$backend"; lua spec/footprint/space.lua "$backend" "$temp/space-$backend";; esac
    lua spec/memory/check.lua "$backend" "$temp/memory-$backend"
    lua spec/lookup/check.lua "$backend" "$temp/lookup-$backend"
    if [ "$backend" != mapped ]; then lua spec/study/records.lua "$backend" "$temp/records-$backend"; fi
    lua spec/model.lua "$backend" "$temp/model-$backend"
    if [ "$backend" != memory ]; then
        lua spec/limits.lua "$backend" "$temp/limits-$backend"
        for phase in write version fail first finish empty; do lua spec/journal.lua "$backend" "$temp/jobs-$backend" "$phase"; done
        lua spec/run.lua "$backend" "$temp/db-$backend" reopen
    fi
done
lua spec/sdk/tuner.lua
lua spec/sdk/security.lua
lua spec/sdk/secret.lua
lua spec/sdk/retire.lua
lua spec/sdk/maintenance-faults.lua "$temp/maintenance-fault"
lua spec/sdk/maintenance-recovery.lua "$temp/maintenance-recovery"
lua spec/faults.lua "$temp/damage"
