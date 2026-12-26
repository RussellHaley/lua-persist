.PHONY: test check lmdb nuttx docs sanitize verify
PYTHON ?= $(HOME)/feature-phone/software/.venv/bin/python
check:
	@for f in persist/*.lua persist/providers/*.lua spec/*.lua spec/five/*.lua spec/study/*.lua spec/seven/*.lua spec/lookup/*.lua spec/memory/*.lua spec/footprint/*.lua spec/reclaim/*.lua spec/compare/*.lua spec/media/*.lua spec/sdk/*.lua spec/cost/*.lua spec/rc3/*.lua; do luac -p "$$f" || exit 1; done
	luarocks lint lua-persist-0.2.0-1.rockspec
	luarocks lint lua-persist-0.3.0rc1-1.rockspec
	luarocks lint lua-persist-0.3.0rc2-1.rockspec
	luarocks lint lua-persist-0.3.0rc3-1.rockspec

test: check
	sh scripts/test.sh

lmdb: check
	sh scripts/build-lmdb.sh
	sh scripts/test.sh lmdb

nuttx:
	$(PYTHON) scripts/nuttx.py

sanitize: lmdb
	sh scripts/asan.sh

docs:
	mkdir -p build
	@for f in requirements architecture developer measurement five storage seven lookup memory footprint reclaim compare media sdk cost rc3; do typst compile docs/$$f.typ build/$$f.pdf || exit 1; done

verify: test sanitize nuttx docs tree-check native-sim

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

benchmark: native native-sim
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
