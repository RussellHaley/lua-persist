#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
bash scripts/ram32-arm.sh
bash scripts/ram32-eviction.sh
