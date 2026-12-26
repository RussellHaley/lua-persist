#import "style.typ": *
#show: template.with("Encrypted native storage",version:"LPS3")
= One writable encrypted format
#note[Use LPS3 for new encrypted native files and 512-byte-sector partitions. Move earlier encrypted LPF1 and LPB2 stores by offline verified copy. Keep a rollback generation until the host confirms activation.]

The 100,000-message seed is 35.4% smaller than the prior encrypted default. Memory was essentially flat. The mixed workload cost 8.5% more time. Scattered gets took 3.75 µs versus 3.08 µs. Recent cached reads held at 1.08 µs. For predominantly random reads, measure the page cache hit rate before enabling more RAM.

#include "unify-tables.typ"

The tables show medians on Apple silicon. Hot and wide are repeated recent and dispersed single gets. Edit includes commit. Write is native bytes issued per edit, before filesystem effects. File is logical seed length. Native and Lua are tracked peaks, RSS is the whole process. They overlap. Copy reports the sum of the two native owner peaks as an upper bound.

#pagebreak()
= What each change bought
- *Base* uses encrypted LPF1 with LZ4 and AES-256-GCM. *Wide* selects the earlier LPS3 writer in the same SDK. Both use compact Lua records. The first LPS3 implementation spent 17.48 KiB per committed edit.
- *Delta* tries byte differences between adjacent leaf entries before LZ4. It keeps cell lengths literal and uses the result only when it saves a whole sector over the best existing representation. It reuses transform buffers. This halved the early LPS3 file for this workload. Reconstructing a cold leaf adds work. High entropy and unrelated values can see little benefit.
- *Metadata* compresses the directory and changed maps independently. Authenticated lengths select the shorter representation. Each map retains three fixed safety slots. Writes fell from 17.10 to 9.10 KiB per edit. The slots still reserve the same capacity. The two synchronization barriers remain.
- *Idle* restores merge and relocation with a bounded leaf budget. The allocator checks current and previous maps before selecting earlier space. A foreground commit restarts the pass. Each visit probes one eligible region for relocation. The publication allocator can still search further. The budget bounds leaf visits, with no hard real-time deadline.
- *Final* makes LPS3 the encrypted default and isolates the original readers. Earlier LPS3 pages and full-length metadata remain readable. Older binaries cannot be assumed to read the new encodings. Keep rollback data separate. Unencrypted trees, SQLite and LMDB retain their own formats.

== Idle cost
A separate 10,000-row fixture deleted 90% of the rows in fixed batches with foreground merging disabled. Six runs per format used the same starting image within each format. Eight inspections per step took about 18 ms total on LPS3 versus 9 ms on LPF1. Run maintenance during idle periods with a scheduler budget. The dense small result remained larger on LPS3 because 28 KiB is reserved before the first data sector. Tiny stores can grow after migration.

== Migration cost
Six verified copies of a 10,000-row LPF1 catalog used 25-row batches, different key generations, full index and row checks and two open owners. Reserve capacity for both generations and transaction headroom. The independent interruption run resumed after three batches and rejected a changed generation identifier. No automatic activation or deletion occurred.

#pagebreak()
= Reproduction and scope
Run the following at the SDK root on a Mac with the existing study dependencies. Keep the SDK checkout fixed while reconstructing the stages. Build the native, LMDB, RC3 and transform fixtures first. The test runner issues synthetic native key references. The simulator uses disposable test keys.

```sh
python3 scripts/unify.py replay
python3 scripts/unify.py mixed
python3 scripts/unify-check.py > build/unify/verify.log
python3 scripts/unify-results.py
python3 scripts/unify-regress.py
python3 scripts/unify-dense.py
python3 scripts/access.py bench
bash scripts/unify-device.sh
bash scripts/unify-full.sh
bash scripts/scale-device.sh
bash scripts/cache-check.sh
bash scripts/media-check.sh
bash scripts/tree-check.sh
bash scripts/m33.sh
bash scripts/transforms.sh sanitize
LP_LARGE_STUDY=1 bash scripts/stage.sh
python3 scripts/scale-sim.py --dense
python3 scripts/security.py
```

Twelve rotated runs per configuration start from an independently seeded file and a new process. Each trial includes 4,000 recent, repeated, dispersed and returning gets plus 100 individual committed updates. The cache can grow from 16 to 256 pages. Seed, close and restart verification are outside the timed interval. Each stage builds on its predecessor. The mixed workload excludes explicit idle jobs and migration. Those have separate measurements. Tiny differences can reflect scheduler noise and encrypted page placement. No service policy is active in the mixed comparison. See `access.typ` for those costs.

Recovery checks cover both publication cut points, interrupted idle relocation, corrupted authenticated structures, rejected wrong keys, exhausted capacity, fixed-device guard sectors and both failed barriers. The simulator and Mac exchanged an encrypted 2,715,880,960-byte volume and checked the final record beyond 2 GiB. This does not establish board performance, physical flash durability, energy cost or secure memory isolation.

== Large-volume check
A paired pass built 1,500,120 rows with 1500-byte high-entropy values on both LPS3 writers. The first writer used 2,715,863,040 bytes and the final writer used 2,715,888,128. Both peaked near 1,319 KiB tracked native on insert. The final build used 632 KiB Lua on insert. The final ordered scan checked every row and the test updated multiple regions across restart. Compression gains on the message fixture do not extend to this data.

The paired run inserted the rows in 14.57 and 14.45 seconds. An earlier standalone final run took 37.59 seconds with dispersed read p95 of 3.57 ms. The paired final p95 was 9.54 µs. The host showed substantial variation in storage latency. Treat this as a capacity and integrity check. The paired timing alone cannot establish a speedup.
