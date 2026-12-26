#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python=${LP_PYTHON:-$HOME/feature-phone/software/.venv/bin/python}
bash scripts/tune-api.sh
bash scripts/native.sh
bash scripts/transforms.sh
bash scripts/m33.sh
arm-none-eabi-objdump -d build/study/m33/tree.o | grep -E 'uadd8|usub8'
bash scripts/cache-check.sh
bash scripts/media-check.sh
bash scripts/scale-device.sh
bash scripts/tree-check.sh
python3 scripts/access.py
python3 scripts/unify.py build base
python3 scripts/unify.py build final
bash scripts/unify-device.sh
python3 scripts/unify-regress.py
python3 scripts/unify-check.py
bash scripts/unify-full.sh
LP_LARGE_STUDY=1 bash scripts/stage.sh
"$python" scripts/security.py
"$python" scripts/scale-sim.py --dense
