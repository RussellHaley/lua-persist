#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/study/deps
cd build/study/deps
fetch_pinned_source() {
    local path=$1 project=$2 revision=$3
    if [[ ! -d "$path/.git" ]]; then
        git init -q "$path"
    fi
    if ! git -C "$path" cat-file -e "$revision^{commit}" 2>/dev/null; then
        git -C "$path" fetch -q --depth=1 "https://github.com/$project.git" "$revision"
        git -C "$path" checkout -q --detach "$revision"
    fi
    test "$(git -C "$path" rev-parse HEAD)" = "$revision"
    git -C "$path" diff --exit-code --quiet HEAD
}
fetch_pinned_source lz4 lz4/lz4 e77959bd33ba139156219bbe939206564062a5b3
fetch_pinned_source heatshrink atomicobject/heatshrink 7d419e1fa4830d0b919b9b6a91fe2fb786cf3280
fetch_pinned_source fastlz ariya/FastLZ b1342dabcf5257ab303743c9332fe75e9147a011
fetch_pinned_source mbedtls Mbed-TLS/mbedtls 82e69999f91126589a28b70dd75b69fbcabe2711
fetch_pinned_source stm32u5xx-hal-driver STMicroelectronics/stm32u5xx-hal-driver e2007e33cad187ed599a483d63c9b0299e944b73
fetch_pinned_source cmsis-device-u5 STMicroelectronics/cmsis-device-u5 624374fa1e21ca195d6f2102ac0caaa50d0ea4c8
fetch_pinned_source CMSIS_5 ARM-software/CMSIS_5 55b19837f5703e418ca37894d5745b1dc05e4c91
