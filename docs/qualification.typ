#import "style.typ": *
#show: template.with("Handset qualification",version:"LPS3")
= Source pin and build boundary
#note[Keep the handset on its tested snapshot. Qualify the candidate in a fresh build directory against disposable data. A source pin alone does not reproduce the handset, key store, toolchain or firmware.]

In `build/tune`, verify the archive digest before extraction. Then run `shasum -a 256 -c SHA256SUMS` and `shasum -a 256 -c inputs.sha256` inside the extracted directory. These hashes identify the files used in this study. Store the trusted expected digest separately.

```text
candidate.zip
b93eed95df7ccdbe3f329663c932c4a9d38adb16bae7ebef68ee52b22487b23d
candidate inputs.sha256
ac40dab80ee9be51db92ae0a1c96ba19cf4972fdf95f16bcc3a6e85e1b1aaaaa
rollback.zip
4c52fae3c3e26dc35b301f764e0db9c2603f65b63695dcf183d5d2b9109d4d63
rollback inputs.sha256
de3cc183bdc01e6a5177e5a996cb3a887afbe85c15b45e88e2f5aef3d5d452e6
```

The 31 rollback inputs match `services/platform/tested-inputs.sha256` byte for byte. The 36 candidate inputs include five additional Lua modules under persist. Add access, packed, interchange, generation and upgrade to the staged list in the independent qualification build. The existing CMake copy list omits them. Pointing it at a new directory alone is insufficient.

== Build inputs
Compile `native/tree.c` and `native/lp_native.c` with all adjacent headers and includes from the manifest. For the macOS tester define LP_FRAMES and LP_HOST_TRANSFORMS. Link the matching Lua ABI, SQLite and phone VFS counters, OpenSSL Crypto, LZ4 and Zstd. The study compiled the included LZ4 source with LZ4_MEMORY_USAGE=12. The handset fixture uses pkg-config libraries whose memory costs can differ. Keep LMDB separate with lp_lmdb.c, mdb.c, midl.c and pthreads. No crash hooks or synthetic issuer belong in deployment.

For the separate NuttX simulation see `native/nuttx/Makefile` and `scripts/stage.sh`. LP_MBED_SIM and its random source are simulator-only. Use CONFIG_FS_LARGEFILE=y. A physical device needs its own qualified key issuer, sector ordering, randomness and memory protection.

#pagebreak()
= Activation and recovery
+ Quiesce work. Hold a host-owned exclusive profile and activation lock across the source, private destination, key generation, credential routing and selector changes. Drain pending reactions. The native engine is single-owner and supplies no cross-process lock. Keep launch paths consistent. Reject aliasing, including file hard links or overlapping partition ranges.
+ Pin the source identity, revision, schema catalog, key and destination to a unique migrationId in host recovery state. Retain the previous binary, SDK, store, vaults and selector. Verify available capacity for both generations, copy overhead and future writes. Never create a replacement in response to an active-store open error.
+ Open encrypted LPF1 files or LPB2 partitions with legacySource=true as described in the developer guide. LPF1 files use 256-byte units and open read-only. LPB2 uses a 512-byte device and rejects writes. Preserve the original compression and key. LPS3 files require 64-bit offsets. Align the file cap to 512 bytes from 40 KiB to 3 GiB. Fixed partitions require a dedicated 512-byte range and explicit blank provisioning once. Reopen without create.
+ Register every collection on both owners. Each `persist.upgrade` call with false, total, name has published a batch and progress in the same transaction. The final true, total is an in-process verification result. It checks logical rows, indexes, counts and the supplied link predicate. There is no separately persisted verified bit. An empty source needs explicit host completion evidence too.
+ Close and reopen the same private destination. Repeat the copier with identical identity until it returns true again. Recheck catalog, application invariants, credential routing and independent source digest. Expect a full verification scan. Both archived builds use ordinary close and discard the file close status. The subsequent SDK working tree offers optional checked shutdown. See `checked-close.typ`. Qualify a new snapshot separately before depending on this capability. The host must check its own synchronization and error reporting before activation.
+ LPS3 uses a single database file or partition. It synchronizes new pages, maps and directory, then the marker. File creation also syncs the parent directory. The host must separately persist and verify the inactive profile file, vaults, migration state and their containing directories. Publish a verified generation selector with a platform-qualified durable replace protocol. Test reopen after each boundary. On fixed media require confirmed flush and independent selector durability.
+ After interruption reopen only the identified inactive copy for resume. On identity, authentication or verification failure quarantine it. Discard only a positively identified inactive generation after confirming the active source and vaults remain recoverable. After an uncertain selector publication reconcile the selector first. Never replay writes blindly. An older reader may resume only against the matching preserved generation. Switching back after new writes requires data reconciliation.

The handset SQLite importer has its own schema, source consistency and sidecar handling. Use a consistent handset-owned snapshot and verify all logical content before switching. Neither the legacy reader nor the generation copier imports arbitrary SQLite files.

#pagebreak()
= Commit certainty and result delivery
`owner:request(binding, fn)` returns true and one callback value, or false and a sanitized descriptor. In the following tested cases stats is false. Only the trusted service retains the descriptor. No application result crosses a failed request.

#table(columns:6,inset:3pt,
[Case],[Category],[Code],[Phase],[Certainty],[Reconcile],
[Before commit],[denied],[DENIED],[prepare],[aborted],[false],
[After commit],[denied],[DENIED],[delivery],[committed],[true],
[Second flush],[unknown],[IO],[commit],[unknown],[true],
[Second writer],[busy],[BUSY],[delivery],[committed],[true])
Cause matches category except for the failed flush, where cause is `io`. A request denied before a writer begins can have certainty none. The second writer case reflects the first successful transaction. Group all dependent edits in one transaction or use separate requests with independent outcome tracking. Propagate failures out of the callback. Do not catch an error and return success. The fixture recovered the first transaction and the row from the uncertain flush. Other uncertain outcomes can differ.

Recheck the lease when the handset worker hands off to the UI. Store operation evidence separately from deletable content. The owner cannot retract data already consumed by a callback. Native locking, delivery receipts and draft revision enforcement remain handset responsibilities.

== Query bounds and cancellation
```lua
local q = c:orderBy("stamp"):requireIndex():select({"id"})
    :requireBounded(4):withStats()
local first = q:page(3)
local second = q:after(first.next):page(3)
```
Keep both calls in one request. Each page visited four candidates including lookahead and returned three. A limit of three visits failed with BUDGET. An expired continuation failed with TOKEN. Encrypted native and canonical seek-capable custom providers passed. Cursor-only providers reject paging with PLAN. Indexed equality with a bounded take and projection passed on all three. Statistics count visits, returned rows, primary fetches and decoded bytes. Physical bytes are unavailable. Projection can decode full records. Checked plans retain the visit limit. Native windows, fused lookup, direct staging and count slots stay disabled.

Revalidation occurs at request entry, operations, policy decisions, each candidate point, before commit, observer delivery and buffered return. An individual provider call, cursor setup, Lua callback, index maintenance between checks, synchronous I/O, cryptographic transform, flush, close and final verification can still block. A visit budget cannot guarantee a lock deadline. Invalidate authority and obscure the display independently. Run storage on a serialized worker and suppress stale callback delivery.

See `spec/tune/contracts.lua`, `spec/tune/activation.lua`, `spec/access/check.lua`, `spec/handoff/key.lua` and `spec/unify/legacy.c`. The test selector is a fixture. No production activation or live profile migration was performed.
