#!/bin/sh
# Host feasibility test. Sanitizers instrument the arena and test driver.
set -eu
cd "$(dirname "$0")/.."
mkdir -p build/secure-state
build_probe() {
    # pkg-config returns a word list of compiler and linker options.
    # shellcheck disable=SC2046
    "${CC:-cc}" -std=c11 -g -Wall -Wextra -Werror "$@" \
        $(pkg-config --cflags lua) spec/memguard/secure-state.c \
        $(pkg-config --libs lua) -o "build/secure-state/$target"
}
target=probe
build_probe -O1 -fsanitize=address,undefined -fno-omit-frame-pointer
UBSAN_OPTIONS=halt_on_error=1 build/secure-state/probe
if [ "${1:-}" = profile ]; then
    target=profile
    build_probe -O2
    evidence=build/secure-state/profiles.csv
    printf 'trial,arm,open_ms,work_ms,close_ms,lua_peak_bytes,reserved_bytes,process_rss_bytes\n' > "$evidence"
    trial=1
    while [ "$trial" -le 7 ]; do
        if [ "$((trial % 2))" -eq 1 ]; then
            set -- ordinary bounded
        else
            set -- bounded ordinary
        fi
        for arm do
            stats=$(build/secure-state/profile "$arm")
            printf '%s,%s\n' "$trial" "$stats" >> "$evidence"
        done
        trial=$((trial+1))
    done
    cat "$evidence"
fi
