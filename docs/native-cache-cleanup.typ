#import "style.typ": *
#show: template.with("Encrypted cache slot cleanup", version:"LPS3 / RC4")

= Clear a detached encrypted cache page

An encrypted framed write can detach a cached page and leave its memory slot empty. The write path now wipes that page as soon as it detaches the slot. Cache eviction overwrites the full page immediately. Releasing an expansion block clears the full block. Those paths have no additional per-page wipe. Cache capacity and the on-disk format remain the same.

Encrypted reads that fail storage, frame decoding or page validation now clear the output page and frame workspaces. Failed encrypted writes clear the frame workspaces. The caller retains ownership of its write buffer so normal abort handling can wipe and release it. The fixtures inject read and write storage failures and check cleared bytes and the preserved error status.

The sanitizer fixture exercises both 16 and 32 resident slots. It checks every byte of the detached page, keeps a synthetic marker in an adjacent page intact, and verifies the slot can be reused. It also tests branch retention, periodic eviction and whole-pool purge. See `spec/ram32/eviction.c`. Clearing a slot leaves other worker-stack copies and records already returned to Lua as separate work.

== Host measurement

Seven fresh encrypted RAM32 processes ran the existing 1,000-row SDK lifecycle workload per arm. Both arms used LZ4, the same SDK and build settings. The control used the native sources at `4159055` and the candidate added the detached-page wipe. The two groups ran sequentially on the same Mac. This timing isolates the slot wipe and predates the follow-up change for error exits. Times are medians across trial medians. The small differences are within the range expected from host timing variation.

#table(columns:(2fr,1fr,1fr),
[*Metric*],[*Control*],[*Wipe*],
[Insert 25], [229.96 µs], [229.08 µs],
[Warm read], [0.83 µs], [0.83 µs],
[Autocommit update], [113.96 µs], [113.42 µs],
[Delete 10], [176.50 µs], [174.96 µs],
[Compaction], [1.793 ms], [1.799 ms],
[Peak native allocation], [220,064 B], [220,064 B],
[Peak Lua allocation], [646,692 B], [646,692 B],
[Peak process RSS], [7,077,888 B], [7,045,120 B],
[Reserved pool], [384 KiB], [384 KiB],
[Final logical disk length], [34,816 B], [34,816 B])

Use `make host` then `python3 benchmarks/sdk.py` on each revision. Save `build/benchmarks/sdk/lifecycle.csv` after each arm. The control and candidate trials are in `benchmarks/results/cache-residue`. Run `bash scripts/ram32-eviction.sh` and `make verify` to check the native behavior. On-device timing, ownership and hardware isolation require separate qualification.
