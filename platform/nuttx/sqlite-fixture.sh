#!/usr/bin/env bash
# Source from qualify.sh at the SDK root. Keep the host and firmware builds
# independent of the historical phone SQLite benchmark.
prepare_sqlite_fixture() {
    local phone path overlay
    local revision=b5341b3cba304b86e4c7b8b8cbd310b74ee39f81
    local inputs=(third_party/sqlite/sqlite3.c third_party/sqlite/sqlite3.h
        database/prototype/phone_vfs.c database/prototype/phone_sqlite_config.h
        database/prototype/patches/sqlite-lock-guard.patch)
    phone=$(cd "${PHONE_ROOT:-$HOME/feature-phone/software}" && pwd -P)
    for path in "${inputs[@]}"; do
        [[ -s "$phone/$path" ]] && continue
        # Never combine part of a local prototype with part of the archive.
        if ! GIT_NO_LAZY_FETCH=1 git -C "$phone" cat-file -e "$revision^{commit}" 2>/dev/null; then
            echo "Qualification needs $path. Use a complete PHONE_ROOT or a local checkout containing $revision." >&2
            return 1
        fi
        mkdir -p build
        overlay=$(mktemp -d "$PWD/build/phone-sqlite.XXXXXX")
        LP_SQLITE_FIXTURE=$overlay
        trap 'rm -rf -- "$LP_SQLITE_FIXTURE"' EXIT
        # git show reads local blobs directly, without checkout or archive filters.
        for path in "${inputs[@]}"; do
            mkdir -p "$overlay/${path%/*}"
            GIT_NO_LAZY_FETCH=1 git -C "$phone" show "$revision:$path" > "$overlay/$path"
            test -s "$overlay/$path"
        done
        for path in .venv .tools tools apps nuttx third_party/lua configs services simulator; do
            ln -s "$phone/$path" "$overlay/$path"
        done
        export PHONE_ROOT=$overlay
        echo "Qualification uses the test-only SQLite fixture at $revision"
        return 0
    done
    export PHONE_ROOT=$phone
}
