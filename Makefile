.PHONY: test check lmdb nuttx docs sanitize verify
PYTHON ?= $(HOME)/feature-phone/software/.venv/bin/python
check:
	@for f in persist/*.lua persist/query/*.lua persist/providers/*.lua spec/*.lua spec/five/*.lua spec/study/*.lua spec/seven/*.lua spec/lookup/*.lua spec/memory/*.lua spec/footprint/*.lua spec/reclaim/*.lua spec/compare/*.lua spec/media/*.lua spec/sdk/*.lua spec/cost/*.lua spec/rc3/*.lua; do luac -p "$$f" || exit 1; done
	luarocks lint lua-persist-0.2.0-1.rockspec
	luarocks lint lua-persist-0.3.0rc1-1.rockspec
	luarocks lint lua-persist-0.3.0rc2-1.rockspec
	luarocks lint lua-persist-0.3.0rc3-1.rockspec
	luarocks lint lua-persist-0.3.0rc4-1.rockspec
	luarocks lint lua-persist-0.3.0rc5-1.rockspec
	luarocks lint lua-persist-0.4.0rc1-1.rockspec
	luarocks lint lua-persist-0.4.0-1.rockspec
	luarocks lint lua-persist-0.5.0-1.rockspec
	luarocks lint lua-persist-0.6.0-1.rockspec
	luarocks lint lua-persist-0.7.0beta1-1.rockspec
	luarocks lint lua-persist-0.7.0-1.rockspec
	luarocks lint lua-persist-0.8.0-1.rockspec
	luarocks lint lua-persist-scm-1.rockspec

test: check
	sh scripts/test.sh

lmdb: check
	sh scripts/build-lmdb.sh
	sh scripts/test.sh lmdb

nuttx:
	$(PYTHON) scripts/nuttx.py

sanitize: lmdb
	sh scripts/asan.sh

.PHONY: diagrams
diagrams:
	mkdir -p docs/figures
	typst compile --root . docs/diagrams.typ 'docs/figures/luapersist-{p}.svg'

docs:
	mkdir -p build
	typst compile --root . docs/diagrams.typ build/diagrams.pdf
	@for f in $$(grep -l '^#show: template' docs/*.typ) benchmarks/specification.typ platform/qualification.typ; do typst compile --root . "$$f" "build/$$(basename "$$f" .typ).pdf" || exit 1; done

verify-platform: test sanitize nuttx docs tree-check native-sim

.PHONY: native native-sim tree-check benchmark benchmark-large
native: check
	bash scripts/native.sh
	sh scripts/test.sh tree mapped sqlite

native-sim:
	mkdir -p build
	bash scripts/stage.sh >build/stage.log 2>&1 || { tail -40 build/stage.log; exit 1; }
	$(PYTHON) scripts/sim_native.py

tree-check: native
	bash scripts/tree-check.sh

benchmark-legacy: native native-sim
	$(PYTHON) scripts/bench.py

benchmark-large: native
	$(PYTHON) scripts/bench.py --large

.PHONY: lua32
lua32: native
	bash scripts/lua32.sh

.PHONY: five
five:
	bash scripts/five-build.sh
	$(PYTHON) scripts/five.py
	$(PYTHON) scripts/five-isolate.py
	$(PYTHON) scripts/five-results.py
	typst compile docs/five.typ build/five.pdf

.PHONY: study study-check
study-check: tree-check
	bash scripts/study-deps.sh
	bash scripts/transforms.sh sanitize
	LP_STUDY=1 bash scripts/stage.sh >build/study/stage.log 2>&1
	$(PYTHON) scripts/security.py
	bash scripts/m33.sh

study: study-check
	bash scripts/five-build.sh
	bash scripts/transforms.sh
	$(PYTHON) scripts/study.py a
	$(PYTHON) scripts/study.py b
	$(PYTHON) scripts/study.py binary
	bash scripts/screen.sh
	$(PYTHON) scripts/study-results.py
	typst compile docs/storage.typ build/storage.pdf

.PHONY: seven seven-check
seven-check: study-check
	python3 scripts/seven-check.py
	python3 scripts/footprint-check.py
	python3 scripts/reclaim-check.py
	bash scripts/media-check.sh
	bash scripts/seven-arm.sh

seven: seven-check
	python3 scripts/seven-replay.py before after reads
	bash scripts/seven.sh window
	bash scripts/transforms.sh trace
	python3 scripts/seven-write.py
	python3 scripts/seven-results.py
	typst compile docs/seven.typ build/seven.pdf

.PHONY: lookup
lookup: seven-check
	bash scripts/five-build.sh
	bash scripts/transforms.sh
	python3 scripts/lookup-base.py
	python3 scripts/lookup.py
	python3 scripts/lookup-results.py
	typst compile docs/lookup.typ build/lookup.pdf

.PHONY: memory
memory:
	bash scripts/study-deps.sh
	bash scripts/native.sh
	bash scripts/transforms.sh
	bash scripts/memory-build.sh
	python3 scripts/memory-replay.py
	python3 scripts/memory-isolate.py
	python3 scripts/memory-results.py
	typst compile docs/memory.typ build/memory.pdf

.PHONY: footprint
footprint: native-sim
	bash scripts/study-deps.sh
	bash scripts/native.sh
	bash scripts/transforms.sh
	bash scripts/memory-build.sh
	python3 scripts/footprint-replay.py
	$(PYTHON) scripts/footprint-sim.py
	python3 scripts/footprint-results.py
	typst compile docs/footprint.typ build/footprint.pdf

.PHONY: reclaim
reclaim:
	bash scripts/study-deps.sh
	bash scripts/native.sh
	bash scripts/transforms.sh
	bash scripts/memory-build.sh
	bash scripts/reclaim-build.sh
	python3 scripts/reclaim.py
	typst compile docs/reclaim.typ build/reclaim.pdf

.PHONY: compare
compare:
	bash scripts/study-deps.sh
	bash scripts/seven.sh compare
	python3 scripts/seven.py bulk
	bash scripts/memory-build.sh
	bash scripts/compare-build.sh
	python3 scripts/compare.py
	bash scripts/compare-vacuum.sh
	python3 scripts/compare-results.py
	typst compile docs/compare.typ build/compare.pdf

.PHONY: media
media:
	bash scripts/study-deps.sh
	bash scripts/seven.sh media
	bash scripts/memory-build.sh
	bash scripts/compare-build.sh
	bash scripts/media-build.sh
	python3 scripts/media.py
	python3 scripts/media-results.py
	typst compile docs/media.typ build/media.pdf

.PHONY: sdk
sdk: check
	bash scripts/five-build.sh
	sh scripts/test.sh memory file tree mapped lmdb sqlite
	lua spec/sdk/example.lua
	bash scripts/sdk-compat.sh
	python3 scripts/sdk-compare.py
	python3 scripts/sdk-large.py
	python3 scripts/sdk-manifest.py
	typst compile docs/sdk.typ build/sdk.pdf

.PHONY: cost
cost: check
	bash scripts/study-deps.sh
	bash scripts/five-build.sh
	bash scripts/transforms.sh
	bash scripts/cost-build.sh
	python3 scripts/cost-prepare.py
	bash scripts/cost-compat.sh
	python3 scripts/cost.py
	python3 scripts/sdk-large.py cost
	python3 scripts/cost-results.py
	typst compile docs/cost.typ build/cost.pdf

.PHONY: rc3 rc3-phone
rc3: check
	bash scripts/rc3-build.sh
	python3 scripts/rc3.py
	python3 scripts/rc3-results.py
	python3 scripts/sdk-manifest.py
	typst compile docs/rc3.typ build/rc3.pdf
rc3-phone:
	bash scripts/rc3-phone.sh

# Standalone host path. Platform reproduction remains opt-in.
.NOTPARALLEL:
.PHONY: doctor host regression recovery verify-platform qualify benchmark-legacy benchmark-quick benchmark-full benchmark-scale benchmark-compare benchmark-security benchmark-types benchmark-read-profile benchmark-crypto-mac benchmark-crypto-nuttx benchmark-wolfcrypt sensitive-profile report update-readme update-readme-new-series report-check
doctor:
	bash platform/host/doctor.sh
host: doctor
	bash platform/host/build.sh
regression: host check
	bash platform/host/check.sh regression
recovery: host
	bash platform/host/check.sh recovery

.PHONY: sensitive-check sensitive-profile sensitive-qualify
sensitive-check: host
	bash -ec 'source platform/host/env.sh; python3 -B scripts/sensitive-runtime.py check'
sensitive-qualify: host
	bash -ec 'source platform/host/env.sh; python3 -B scripts/sensitive-runtime.py qualify'
sensitive-profile: host
	bash -ec 'source platform/host/env.sh; python3 -B scripts/sensitive-runtime.py profile'

.PHONY: security04 security04-lab
security04-lab: host
	bash -ec 'source platform/host/env.sh; python3 -B scripts/security04.py'
security04: security04-lab sensitive-check

.PHONY: sbom sbom-check
sbom: host
	bash -ec 'source platform/host/env.sh; python3 -B scripts/sbom04.py'
sbom-check:
	bash -ec 'source platform/host/env.sh; python3 -B scripts/sbom04.py --check'

# The upgrade check also needs the local v0.3.0rc5 tag and its source.
.PHONY: rc5-roundtrip
rc5-roundtrip: host
	bash -ec 'source platform/host/env.sh; python3 -B scripts/rc5-roundtrip.py'

verify: regression recovery security04 sbom docs report-check package-check tree-only
	$(MAKE) sbom-check
qualify:
	bash platform/nuttx/qualify.sh
benchmark: benchmark-full
benchmark-quick benchmark-full: host
	bash -ec 'source platform/host/env.sh; python3 benchmarks/run.py $(@:benchmark-%=%)'
	python3 benchmarks/report.py render build/benchmarks/$(@:benchmark-%=%)
benchmark-scale: host
	python3 benchmarks/scale.py
benchmark-crypto-mac:
	bash -ec 'source platform/host/env.sh; python3 benchmarks/crypto_provider.py --rows 10000 --trials 7'
WOLFSSL_SRC ?= build/study/deps/wolfssl-5.5.4
benchmark-wolfcrypt:
	$(PYTHON) benchmarks/crypto_nuttx.py --wolfssl "$(WOLFSSL_SRC)" --compare-wolfcrypt --rows 10000 --trials 7 --report build/crypto-nuttx/wolfcrypt-report.json
benchmark-crypto-nuttx:
	$(PYTHON) benchmarks/crypto_nuttx.py --rows 10000 --trials 7 --report build/crypto-nuttx/report.json
benchmark-read-profile: host
	python3 benchmarks/read_profile.py getmany
	python3 benchmarks/read_profile.py float
benchmark-types: host
	bash -ec 'source platform/host/env.sh; python3 benchmarks/numeric_crud.py'
benchmark-security: host
	bash -ec 'source platform/host/env.sh; python3 benchmarks/security.py'
benchmark-compare:
	python3 benchmarks/report.py compare build/benchmarks/full
report:
	python3 benchmarks/report.py render $(if $(wildcard build/benchmarks/full/environment.json),build/benchmarks/full,benchmarks/results/latest)
update-readme:
	python3 benchmarks/report.py publish build/benchmarks/full
update-readme-new-series:
	python3 benchmarks/report.py publish-new-series build/benchmarks/full
report-check:
	python3 benchmarks/report.py check benchmarks/results/latest
	python3 benchmarks/test_report.py
	lua spec/sdk/query-advisor-report.lua
	python3 benchmarks/archive.py

.PHONY: research
research:
	python3 scripts/sdk-compare.py
	python3 scripts/sdk-large.py
	python3 scripts/checked.py bench
	python3 scripts/ram32.py
	python3 scripts/ram32-results.py
	python3 scripts/ram32-locality.py

.PHONY: benchmark-sdk
benchmark-sdk: host
	python3 benchmarks/sdk.py

.PHONY: verify-clean
verify-clean:
	python3 scripts/verify-clean.py

# Keep bulk trials independent of the matched v3 comparison.
.PHONY: benchmark-transactions benchmark-transactions-full benchmark-transactions-large benchmark-flash benchmark-footprint benchmark-recovery
benchmark-transactions: host
	bash -ec 'source platform/host/env.sh; python3 benchmarks/transactions.py --suite smoke $(TX_ARGS)'
benchmark-transactions-full: host
	bash -ec 'source platform/host/env.sh; python3 benchmarks/transactions.py --suite full $(TX_ARGS)'
benchmark-transactions-large: host
	bash -ec 'source platform/host/env.sh; python3 benchmarks/transactions.py --suite extended --resume $(TX_ARGS)'
benchmark-flash:
	python3 benchmarks/flash04.py --sectors
benchmark-footprint: host
	python3 benchmarks/footprint04.py
benchmark-recovery: recovery

.PHONY: benchmark-index-rebuild
benchmark-index-rebuild: host
	bash scripts/index-nor-build.sh
	$(PYTHON) benchmarks/index-rebuild.py --profile ram32 --rows 10000 --output build/benchmarks/index-ram32.csv
	$(PYTHON) benchmarks/index-rebuild.py --profile nor --rows 10000 --output build/benchmarks/index-nor.csv
	$(PYTHON) benchmarks/index-rebuild.py --profile pc --rows 100000 --output build/benchmarks/index-pc.csv

.PHONY: tree-only benchmark-indexed package-check
package-check: host
	bash platform/host/package07.sh
tree-only:
	bash platform/host/tree-only.sh
benchmark-indexed: host
	bash -ec 'source platform/host/env.sh; python3 -B benchmarks/compare07.py --output build/benchmarks/indexed-$$(date +%Y%m%d-%H%M%S) $(INDEX_ARGS)'

# Run sequentially. Give each comparison its own persistent results directory.
.PHONY: benchmark-server benchmark-update100k
benchmark-server: SERVER_OUT ?= build/benchmarks/server-smoke
benchmark-update100k: SERVER_OUT ?= build/benchmarks/server-update100k
benchmark-server benchmark-update100k: host
	bash -ec 'source platform/host/env.sh; python3 -B benchmarks/server07.py --output "$(SERVER_OUT)" $(SERVER_ARGS) $(if $(filter benchmark-update100k,$@),--suite update100k)'

# Three separate suites. Existing CRUD contracts and historical output remain in place.
.PHONY: benchmark-pquery-crud benchmark-pquery-syntax benchmark-pquery-sqlite benchmark-pquery-fixtures
PQUERY_BUNDLE ?= build/pquery-fixtures
PQUERY_SQLITE_FIXTURES ?= build/pquery-sqlite-fixtures
PQUERY_CRUD_OUT ?= build/benchmarks/pquery-crud
PQUERY_SYNTAX_OUT ?= build/benchmarks/pquery-syntax
PQUERY_SQLITE_OUT ?= build/benchmarks/pquery-sqlite
PQUERY_SYNTAX_ARGS ?=
PQUERY_SQLITE_ARGS ?=
benchmark-pquery-crud: benchmark-quick benchmark-full
	python3 -B benchmarks/pquery-suites/capture-crud.py --source build/benchmarks --out "$(PQUERY_CRUD_OUT)"
benchmark-pquery-fixtures:
	python3 -B benchmarks/pquery-suites/advanced.py --bundle "$(PQUERY_BUNDLE)" --sqlite "$(PQUERY_SQLITE_FIXTURES)" --prepare
benchmark-pquery-syntax: host
	python3 -B benchmarks/pquery-suites/syntax.py --bundle "$(PQUERY_BUNDLE)" --out "$(PQUERY_SYNTAX_OUT)" $(PQUERY_SYNTAX_ARGS)
benchmark-pquery-sqlite: host
	bash -ec 'source platform/host/env.sh; python3 -B benchmarks/pquery-suites/advanced.py --bundle "$(PQUERY_BUNDLE)" --sqlite "$(PQUERY_SQLITE_FIXTURES)" --out "$(PQUERY_SQLITE_OUT)" $(PQUERY_SQLITE_ARGS)'

.PHONY: benchmark-pquery-manual benchmark-pquery-all
PQUERY_MANUAL ?= benchmarks/pquery-suites/manual.md
PQUERY_MANUAL_OUT ?= build/benchmarks/pquery-manual-check.json
benchmark-pquery-manual: host
	python3 -B benchmarks/pquery-suites/manual.py --bundle "$(PQUERY_BUNDLE)" --manual "$(PQUERY_MANUAL)" --out "$(PQUERY_MANUAL_OUT)"
benchmark-pquery-all: benchmark-pquery-crud benchmark-pquery-syntax benchmark-pquery-sqlite

.PHONY: conformance
CONFORMANCE_OUT ?= build/conformance
conformance: host
	bash -ec 'source platform/host/env.sh; python3 -B scripts/conformance.py --out "$(CONFORMANCE_OUT)"'

# Suite 4 owns separate fixtures. Keep the original three-suite entry point stable.
.PHONY: benchmark-diversity-fixtures benchmark-diversity benchmark-diversity-memory benchmark-diversity-report
DIVERSITY_DIR := benchmarks/pquery-suites/diversity
DIVERSITY_FIXTURES ?= build/diversity-fixtures
DIVERSITY_OUT ?= build/benchmarks/diversity
DIVERSITY_ARGS ?=
DIVERSITY_TRIALS ?= 21
benchmark-diversity-fixtures: host
	python3 -B $(DIVERSITY_DIR)/fixture.py --fixtures "$(DIVERSITY_FIXTURES)" $(DIVERSITY_ARGS)
benchmark-diversity: host
	bash -ec 'source platform/host/env.sh; python3 -B $(DIVERSITY_DIR)/run.py --fixtures "$(DIVERSITY_FIXTURES)" --out "$(DIVERSITY_OUT)/raw" --trials $(DIVERSITY_TRIALS) $(DIVERSITY_ARGS)'
benchmark-diversity-memory: host
	bash -ec 'source platform/host/env.sh; python3 -B $(DIVERSITY_DIR)/pressure.py --fixtures "$(DIVERSITY_FIXTURES)" --out "$(DIVERSITY_OUT)/host" $(DIVERSITY_ARGS)'
benchmark-diversity-report:
	python3 -B $(DIVERSITY_DIR)/report4.py --fixtures "$(DIVERSITY_FIXTURES)" --out "$(DIVERSITY_OUT)"

.PHONY: check-pquery-memory
check-pquery-memory: host
	bash -ec 'source platform/host/env.sh; python3 -B benchmarks/pquery-suites/memory-check.py --bundle "$(PQUERY_BUNDLE)" --fixtures "$(DIVERSITY_FIXTURES)"'
