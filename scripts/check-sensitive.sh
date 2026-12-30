#!/bin/bash
# Local verification only. Reuse the isolated worktree's prepared dependencies.
set -euo pipefail
cd "$(dirname "$0")/.."
ulimit -c 0
mkdir -p build
log=$(mktemp build/check-sensitive.XXXXXX)
echo "Local log in $PWD/$log"
{
    make doctor
    bash scripts/native.sh
    bash scripts/secure-state.sh
    python3 scripts/sensitive.py
    typst compile docs/sensitive-study.typ build/sensitive-study.pdf
    git diff --check
    echo "PASS local Sensitive checks"
} 2>&1 | tee "$log"
