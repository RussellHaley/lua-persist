#!/usr/bin/env bash
# Old fixtures put ./build/*.so first. Isolate so historical phone modules cannot shadow host binaries.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "$PWD/build/host/check.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/build"
cp -R scripts spec persist "$work/"
cp build/host/regression/*.so build/host/crash-pool build/crash-runner "$work/build/"
cp build/host/lp_native.so "$work/build/frames.so"
cp -R build/host/pool build/host/pool-mbedtls "$work/build/"
if [[ $1 == recovery ]]; then
    source platform/host/env.sh
    checkflags=(-O2)
    if [[ ${LP_STORAGE_SANITIZE:-0} == 1 ]]; then
        checkflags=(-O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer)
    fi
    "${CC:-cc}" "${checkflags[@]}" -Inative \
        -DLP_HOST_TRANSFORMS -DLP_FRAMES -DLZ4_MEMORY_USAGE=12 -Ibuild/study/deps/lz4/lib \
        $(pkg-config --cflags openssl libzstd) native/tree.c spec/sdk/storage04.c \
        build/host/lz4.o $(pkg-config --libs openssl libzstd) -o "$work/build/storage04"
    "${CC:-cc}" "${checkflags[@]}" -DLP_CRASH_TEST -DLP_HOST_TRANSFORMS -DLP_FRAMES \
        -DLP_INTERNAL_RAM32 -DLP_RAM32_HOST_TEST -DLZ4_MEMORY_USAGE=12 -Ibuild/study/deps/lz4/lib \
        $(pkg-config --cflags openssl libzstd) spec/sdk/extent-capacity.c \
        build/host/lz4.o $(pkg-config --libs openssl libzstd) -o "$work/build/extent-capacity"
fi
cd "$work"
case "$1" in
    regression)
        sh scripts/test.sh memory file tree mapped sqlite lmdb
        lua spec/sdk/example.lua
        lua spec/sdk/compat04.lua
        lua spec/sdk/index-check.lua memory - classic
        lua spec/sdk/index-check.lua file build/index-list-file classic
        export LUA_CPATH='./build/?.so;;'
        for provider in memory file tree mapped sqlite lmdb; do
            lua spec/sdk/hotpath04.lua "$provider" "build/hotpath-$provider"
            lua spec/sdk/bulk04.lua "$provider" "build/bulk-$provider"
            lua spec/sdk/update04.lua "$provider" "build/update-$provider"
        done
        for layout in classic binary; do
            for provider in memory cursor file tree mapped sqlite lmdb; do
                lua spec/sdk/id-plan.lua "$provider" "build/primary-$provider-$layout" "$layout"
                lua spec/sdk/update-id-plan.lua "$provider" "build/update-plan-$provider-$layout" "$layout"
            done
        done
        lua spec/sdk/index-callbacks.lua build/index-callbacks
        for provider in tree mapped sqlite lmdb; do
            lua spec/sdk/compound-window.lua "$provider" "build/window-$provider"
            lua spec/sdk/native-batch.lua "$provider" "build/batch-$provider"
            lua spec/sdk/update07.lua "$provider" "build/patch-$provider"
            for layout in classic binary; do
                lua spec/sdk/index-rebuild.lua "$provider" "build/index-$provider-$layout" "$layout"
                lua spec/sdk/index-journal.lua "$provider" "build/journal-$provider-$layout" "$layout"
                lua spec/sdk/index-check-owner.lua "$provider" "build/owner-$provider-$layout" "$layout"
                lua spec/sdk/index-check.lua "$provider" "build/check-$provider-$layout" "$layout"
            done
        done
        for provider in tree mapped; do
            for mode in direct workspace alternating; do
                lua spec/sdk/index-preflight.lua "$provider" "build/preflight-$provider-$mode" "$mode"
            done
        done
        lua spec/sdk/tuner.lua tree build/tuner-db
        for location in database workspace; do
            lua spec/sdk/index-package.lua "build/index-package-$location" - "$location"
        done
        for provider in tree mapped; do
            lua spec/sdk/spill.lua "$provider" "build/spill-$provider"
        done
        LUA_CPATH="./build/frames.so" lua spec/sdk/spill.lua tree build/spill-lz4 lz4
        for phase in atomic job; do
            status=0
            lua spec/sdk/interrupt04.lua "$phase" build/interrupt || status=$?
            test "$status" -eq 81
        done
        lua spec/sdk/interrupt04.lua recover build/interrupt
        lua spec/sdk/jobfast04.lua build/adaptive-jobs
        lua spec/sdk/jobs.lua build/bulk-jobs ;;
    recovery)
        python3 scripts/crash.py
        umask 077
        head -c32 /dev/urandom > build/key
        LUA_CPATH='./build/pool/?.so' lua spec/ram32/check.lua build/db build/key
        LUA_CPATH='./build/pool/?.so' lua spec/sdk/retire.lua build/retired-db build/key
        for mod in pool pool-mbedtls; do
            status=0
            LUA_CPATH="./build/$mod/?.so" lua spec/sdk/pressure04.lua "build/pressure-$mod" build/key exit || status=$?
            test "$status" -eq 82
            LUA_CPATH="./build/$mod/?.so" lua spec/sdk/pressure04.lua "build/pressure-$mod" build/key recover
            LUA_CPATH="./build/$mod/?.so" lua spec/sdk/compound-window.lua tree "build/window-$mod" build/key
            for suite in joins operations group-index set-index id-order writes conformance; do
                LUA_CPATH="./build/$mod/?.so" lua "spec/sdk/pquery-$suite.lua" tree "build/$suite-$mod" binary build/key
            done
            for phase in prepare batch; do
                LUA_CPATH="./build/$mod/?.so" lua spec/ram32/spill-locality.lua "build/run-$mod" build/key "$phase"
            done
            LUA_CPATH="./build/$mod/?.so" lua spec/sdk/id-plan.lua tree "build/primary-$mod" binary build/key
            LUA_CPATH="./build/$mod/?.so" lua spec/sdk/update-id-plan.lua tree "build/update-plan-$mod" binary build/key
            LUA_CPATH="./build/$mod/?.so" lua spec/sdk/native-batch.lua tree "build/batch-$mod" build/key
            LUA_CPATH="./build/$mod/?.so" lua spec/sdk/update07.lua tree "build/patch-$mod" build/key
            LUA_CPATH="./build/$mod/?.so" lua spec/sdk/index-callbacks.lua "build/callbacks-$mod" build/key
            for mode in direct alternating; do
                LUA_CPATH="./build/$mod/?.so" lua spec/sdk/index-preflight.lua tree "build/preflight-$mod-$mode" "$mode" build/key
            done
            LUA_CPATH="./build/$mod/?.so" lua spec/sdk/index-journal.lua tree "build/journal-$mod" binary build/key
            LUA_CPATH="./build/$mod/?.so" lua spec/sdk/index-check-owner.lua tree "build/owner-$mod" binary build/key
            LUA_CPATH="./build/$mod/?.so" lua spec/sdk/spill04-encrypted.lua "build/spill-$mod" build/key
            for layout in classic binary; do
                LUA_CPATH="./build/$mod/?.so" lua spec/sdk/index-check.lua tree "build/check-$mod-$layout" "$layout" build/key
            done
            for location in database alternating; do
                LUA_CPATH="./build/$mod/?.so" lua spec/sdk/index-package.lua "build/index-package-$mod-$location" build/key "$location"
            done
            for phase in verify cleanup; do
                status=0
                LUA_CPATH="./build/$mod/?.so" lua spec/sdk/index-rebuild.lua tree "build/index-$mod-$phase" binary build/key "exit-$phase" || status=$?
                test "$status" -eq 83
                LUA_CPATH="./build/$mod/?.so" lua spec/sdk/index-rebuild.lua tree "build/index-$mod-$phase" binary build/key "$phase"
            done
        done
        for boundary in PAGES ROOT; do
            capacity=(build/extent-capacity "build/extent-capacity-$boundary" build/key)
            "${capacity[@]}" prepare
            status=0
            env "LP_STOP_$boundary=1" "${capacity[@]}" edit || status=$?
            if [[ $boundary == PAGES ]]; then phase=original; test "$status" -eq 81
            else phase=published; test "$status" -eq 82; fi
            "${capacity[@]}" "$phase"
            if [[ $boundary == PAGES ]]; then
                "${capacity[@]}" edit
                "${capacity[@]}" published
            fi
            file="build/spill-locality-$boundary"
            probe=(build/crash-pool spec/ram32/spill-locality.lua "$file" build/key)
            "${probe[@]}" prepare
            "${probe[@]}" rollback
            status=0
            env "LP_STOP_$boundary=1" "${probe[@]}" edit || status=$?
            if [[ $boundary == PAGES ]]; then phase=original; test "$status" -eq 81
            else phase=published; test "$status" -eq 82; fi
            "${probe[@]}" "$phase"
            if [[ $boundary == PAGES ]]; then
                "${probe[@]}" edit
                "${probe[@]}" published
            fi
            file="build/index-cutover-$boundary"
            build/crash-runner spec/sdk/index-rebuild.lua tree "$file" binary build/key prepare-cutover
            status=0
            env "LP_STOP_$boundary=1" build/crash-runner spec/sdk/index-rebuild.lua tree "$file" binary build/key cutover || status=$?
            if [[ $boundary == PAGES ]]; then phase=verify; test "$status" -eq 81
            else phase=cleanup; test "$status" -eq 82; fi
            build/crash-runner spec/sdk/index-rebuild.lua tree "$file" binary build/key "$phase"
        done
        for location in database workspace alternating; do
            for boundary in PAGES ROOT; do
                file="build/index-package-$location-$boundary"
                build/crash-runner spec/sdk/index-package.lua "$file" build/key "$location" prepare
                status=0
                env "LP_STOP_$boundary=1" build/crash-runner spec/sdk/index-package.lua "$file" build/key "$location" cutover || status=$?
                if [[ $boundary == PAGES ]]; then phase=pages; test "$status" -eq 81
                else phase=root; test "$status" -eq 82; fi
                build/crash-runner spec/sdk/index-package.lua "$file" build/key "$location" "$phase"
            done
        done
        for location in workspace alternating; do
            file="build/index-package-replay-$location"
            build/crash-runner spec/sdk/index-package.lua "$file" build/key "$location" prepare-workspace
            status=0
            LP_STOP_ROOT=1 build/crash-runner spec/sdk/index-package.lua "$file" build/key "$location" cutover || status=$?
            test "$status" -eq 82
            build/crash-runner spec/sdk/index-package.lua "$file" build/key "$location" workspace-replay
        done
        for mode in classic encrypted; do
            UBSAN_OPTIONS=halt_on_error=1 build/storage04 "build/storage-$mode" "$mode" build/key
        done
        head -c32 /dev/urandom > build/wrong-key
        LUA_CPATH='./build/pool/?.so' lua spec/sdk/frame-keyfile.lua build/tampered-db build/key build/wrong-key
        LUA_CPATH='./build/pool-mbedtls/?.so' lua spec/ram32/check.lua build/db-mbedtls build/key
        LUA_CPATH='./build/pool-mbedtls/?.so' lua spec/sdk/frame-keyfile.lua build/tampered-db-mbedtls build/key build/wrong-key ;;
    *) exit 2 ;;
esac
