#!/usr/bin/env bash
# Historical qualification needs the separate phone source tree and the Arm toolchain.
set -euo pipefail
cd "$(dirname "$0")/../.."
export LP_PYTHON=${LP_PYTHON:-${PHONE_ROOT:-$HOME/feature-phone/software}/.venv/bin/python}
export LUA_SRC=${LUA_SRC:-${PHONE_ROOT:-$HOME/feature-phone/software}/third_party/lua}
source platform/nuttx/sqlite-fixture.sh
prepare_sqlite_fixture
make verify-platform PYTHON="$LP_PYTHON"
bash scripts/study-deps.sh
bash scripts/rc3-build.sh
bash scripts/five-build.sh
bash scripts/transforms.sh
bash scripts/lua32.sh
python3 scripts/cost-prepare.py
bash scripts/cost-compat.sh
bash scripts/sdk-compat.sh
bash scripts/tune-check.sh
bash platform/nuttx/extended.sh
