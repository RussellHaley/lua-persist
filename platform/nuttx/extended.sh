#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
export LP_PYTHON=${LP_PYTHON:-${PHONE_ROOT:-$HOME/feature-phone/software}/.venv/bin/python}
bash platform/stm32/check.sh
python3 scripts/seven-check.py
python3 scripts/footprint-check.py
python3 scripts/reclaim-check.py
LP_SANITIZE=1 UBSAN_OPTIONS=halt_on_error=1 python3 scripts/checked.py
python3 scripts/checked.py
LP_SANITIZE=1 UBSAN_OPTIONS=halt_on_error=1 python3 scripts/ram32.py check
python3 scripts/ram32.py check
LP_RAM32_SIM=1 LP_LARGE_STUDY=1 bash scripts/stage.sh
"$LP_PYTHON" scripts/ram32-sim.py
