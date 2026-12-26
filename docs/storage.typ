#import "style.typ": *
#show: template.with("Storage design studies")
= Study A / Record representation

The reference path uses the existing LuaPersist/2 record and ordered key formats. Alternatives use LuaPersist/3 with short numeric namespaces. Opening a database requires its original layout. No migration runs at startup.

#table(columns:(1fr,2.5fr),
  [*Variant*],[*What changes*],
  [Classic],[Original tagged maps and hexadecimal ordered keys.],
  [Binary keys],[The original value codec paired with a two-byte collection slot, one-byte index numbers, binary scalar components and short secondary references.],
  [MessagePack],[Restricted map profile. Values retain their field names and record IDs. Strings are binary, integers signed 32-bit or narrower.],
  [CBOR],[Definite maps and byte strings with integer keys or byte keys, booleans and signed 32-bit values. Neither profile accepts arbitrary extension types.],
  [Compact],[One declared field list per collection. Store the ID only in the primary key. Encode version, revision, two 16-bit masks and present fields. Integers occupy four bytes and byte strings use a two-byte length.],
)

== Constraints and assumptions
Use a stable slot in 1…65535, at most 254 indexes, version in 1…255 and up to 16 flat fields. Declare required and optional fields explicitly. The presence mask distinguishes absent from false. Byte strings preserve embedded zeros. Ordered integer keys flip the high sign bit. Zero bytes in string keys are escaped. The binary layout relies on bytewise key collation.

Schema mismatches must reject access. Unknown fields fail a compact write. No general CBOR or MessagePack decoder is exposed to applications. Older databases stay on the classic path. Use a new destination for conversion and explicitly reconcile durable work before switching.

#note[*Decision.* Use compact records for new, stable collections. Keep generic maps for evolving content. Take packed LZ4 forward for the native engine. Keep authentication independent of compression and keep both behind explicit options until board qualification.]

#pagebreak()
= A / Measurements
== Storage and memory
#include "storage-a.typ"

File is final logical length. Write counts bytes issued over the workload, including journal traffic. Lua is peak requested heap and RSS is host process high water. Extra is native transform workspace. Dirty counts peak staged tree pages. Zero for SQLite means unavailable. SQLite reported 146,880 bytes of managed heap high water on these runs.

== Latency
#include "storage-a-time.typ"

Times are microseconds except open in milliseconds. Batch and p95 describe 25-message inserts. Update is a one-row commit. Get is one lookup. Last 20 is a descending indexed read. Each column uses the median across three trials of the per-run median or indicated percentile.

#note[Compact reduced native file length by 52.4% and SQLite by 50.2%. Binary keys alone saved about 26% on both. Compact increased peak Lua requests by 36–41 KiB. SQLite update latency rose from 267 to 318 µs. Recheck update-heavy collections on the board.]

#pagebreak()
= B / Native page transforms
Start from compact records. Plain retains fixed 4 KiB pages. Pack trims pages and rounds to 256 bytes. Prefix shares adjacent key bytes. LZ4 and Zstandard level 1 operate independently on each page. AES means authenticated AES-256-GCM with packing. The last two modes compress before encryption. Keep the original bytes when compression fails to save a whole allocation unit.

#include "storage-b.typ"
#include "storage-b-time.typ"

Units and aggregation match study A. Comparing within B, LZ4 saved 48.2% relative to plain and reduced issued bytes by 74.2%. Its median batch took 479 µs compared with 451 µs. Combining LZ4 with authentication cost 31.5 KiB of file space over LZ4 and raised process RSS by 1.92 MiB on the OpenSSL host. The extra parent references affect branch density and commit traffic.

Zstandard saved another 111.5 KiB over LZ4 in the unencrypted database. It needed roughly eleven times the observed workspace and was slower to reopen. Prefix coding used little memory but saved much less space. File size depends on reusable runs, fragmentation, two retained generations and page splits. Encrypted lengths can vary slightly with compressed parent metadata.

#note[The mixed workload used 1,010 KiB with LZ4 and AES-GCM compared with 3,968 KiB for the classic tree. These measurements justify an opt-in prototype. They do not establish a flash endurance improvement.]

#pagebreak()
= Sensitivity to payloads
== Binary messages
Repeat the entire database run with every message body replaced by 80–252 deterministic pseudo-random bytes. The same compact indexes, contacts, jobs and receipts remain. Compare each result to the plain case in this table, since the average message length also changed.
#include "storage-binary.typ"
#include "storage-binary-time.typ"

LZ4 saved about 21% versus the plain compact tree here, compared with 48% for mixed messages. Even with hard-to-compress bodies, the indexes and record metadata still compress. Do not assume this ratio for attachments, photographs or pre-encrypted blobs.

== Isolated page codec comparison
#include "storage-screen.typ"

The screen extracted all 459 reachable logical pages from a single mixed compact tree, taking 1,579,533 used bytes. Each pass encoded and verified the pages. Timings cover one full pass on the host. Rounded includes a 48-byte header and 256-byte granularity. It excludes descriptors and obsolete generations. State measures explicit static bytes excluding I/O buffers. FastLZ instead places a large hash table on the stack.

The NuttX LZF implementation used a 12-bit table. It beat LZ4 by only 256 rounded bytes. Heatshrink used an 8-bit window and 4-bit lookahead. Its small static memory may suit much smaller targets. The external-state LZ4 interface provides a useful compromise here.

#pagebreak()
= STM32U5G9 resource budget
#include "storage-arm.typ"

The table uses Cortex-M33 GCC at size optimization with Thumb instructions. Text includes read-only data before linker garbage collection. Frame is the largest individual compiler-reported stack frame in each object. These figures exclude callers and interrupts. The tree object uses newlib headers with mapping disabled and the packed page path enabled. HAL and Mbed TLS objects were compiled separately. This is a compile check, with no board image or peripheral execution.

== Working memory
The Arm ABI size probe found 100,184 bytes for the tree owner, including its allocation map and sixteen cached pages. Each dirty node adds 4,120 bytes. Seven dirty nodes plus a 12,588-byte frame context and 4,128 bytes of external LZ4 state total 145,740 bytes including the owner. A software GCM context adds 616 bytes before any separate allocations. At the 128-page limit the same unsealed sum reaches 644,260 bytes. Add Lua, the worker stack, allocator overhead, libraries, VFS and OS.

The LZ4 function used here takes a 24-byte entry frame and its safe decoder takes 48 bytes. The 4,144-byte maximum belongs to another entry point. Recursive tree validation uses 4,168 bytes per level and the simulator reserves 96 KiB for the worker. Measure a stack watermark at maximum supported depth before reducing it.

#pagebreak()
= Encryption and the board
The #link("https://www.st.com/en/microcontrollers-microprocessors/stm32u5g9nj.html")[STM32U5G9NJ product description] lists AES, secure AES, a random generator and on-the-fly decryption. The #link("https://github.com/STMicroelectronics/stm32u5xx-hal-driver/blob/main/Src/stm32u5xx_hal_cryp.c")[ST CRYP driver] includes GCM support. The local NuttX common STM32 AES implementation inspected exposes ECB, CBC and CTR. A device GCM adapter needs explicit implementation and validation.

Use an isolated owner for key handles and peripheral arbitration. Evaluate secure AES key sharing, a hardware random source and the vendor GCM path against Mbed TLS on the same board. Include setup, short transfers, tails, timeouts and authentication failures. Reserve DMA for cases that demonstrate a benefit. A vendor software library alone does not establish peripheral acceleration. The #link("https://www.st.com/resource/en/reference_manual/rm0456-stm32u575585-armbased-32bit-mcus-stmicroelectronics.pdf")[ST reference manual] describes OTFDEC for transparent external-memory reads. It cannot supply the authenticated write and commit protocol required here. Variable-length compressed pages also require decoding into RAM.

== Prototype trust boundary
The macOS host uses OpenSSL EVP. The private NuttX simulator uses Mbed TLS 3.6.8 with Darwin randomness. Each synthetic database gets a fresh disposable key. Frames use 96-bit random nonces and 128-bit tags. The header authenticates location, method, lengths and nonce. Parent references bind child nonces. Follow #link("https://csrc.nist.gov/pubs/sp/800/38/d/final")[NIST SP 800-38D] for IV uniqueness and per-key limits. The laboratory has no persistent invocation accounting or key rotation. Require both before shipping.

File length, write patterns, mode and page sizes remain visible. Avoid co-compressing secrets and attacker-controlled data. For sensitive content prefer encryption without compression. Client plaintext can exist in Lua, process memory and stack buffers. File keys are for testing only. Database encryption is separate from end-to-end message protection.

== Recovery evidence
Both libraries reopened the other's encrypted LZ4 files. Sanitized tests covered wrong keys, permissive key files, omitted encryption, damaged headers, tags, payloads, missing pages and process exits after each sync boundary. Encrypted reaction jobs resumed after errors and restarts. These tests do not cover full-store rollback, hardware entropy failure or arbitrary power cuts. An invalid encrypted descriptor fails closed even if the other verifies.

#pagebreak()
= Method and assumptions
== Workload
All 69 whole-store runs used fresh temporary stores on an Apple M4 Max. Three runs per case rotated the starting case. The fixture uses 1,000 contacts, 10,000 messages, 1,000 jobs, 40 receipts, 100 updates, 500 point reads and 100 latest-window queries. Writes include fixture construction. Jobs dispatch one durable reaction per 25 rows. Reopen includes collection registration and journal recovery. Each run verified all message values, counts and an indexed contact after reopen.

The mixed fixture uses 20% deterministic binary bodies, 10% short replies, 40% multilingual snippets and 30% longer templated messages. It contains no production data. Formatting and repeated templates favor compression. The binary control helps estimate sensitivity. Three trials give descriptive results. Host scheduling, caches, allocator behavior and filesystem sync variability limit timing precision.

== Accounting
Each trial uses a fresh process. Lua allocation tracking and process RSS are sampled through the timed work before final exhaustive verification. Native workspace is sampled at the end of writes. It includes retained codec state and excludes temporary library allocations, including OpenSSL. SQLite reports its own managed peak. These overlap with RSS and must not be added to it. The CSV also reports host allocated bytes from file blocks and sync calls. Neither file blocks nor issued bytes measure physical NOR programming or erasure.

== Deployment constraints
Assume 3 MiB internal SRAM, 32 MiB PSRAM and a shared 16 MiB external flash budget pending board confirmation. The framed allocator addresses 32,768 units, limiting a file to 8 MiB including two descriptors and retained generations. The classic tree addresses 128 MiB. Neither limit guarantees usable free space. Contiguous allocation, fragmentation and migration scratch reduce capacity.

Before deployment, repeat on a reserved partition with real erase geometry. Record stack and heap high water, p95 and worst-case commit latency, actual erase counts and integrated energy per commit. Exercise repeated updates, full storage, reset during program and erase, key loss and authenticated restore. No board energy, hardware AES throughput or flash lifetime is inferred from this study.

#note[The original measurements predate the seven-path read optimizations. The updated tree owner is 105,320 bytes. Run `make study` to regenerate the tables and `make docs` for the complete Typst set. The developer guide covers format selection, verified copy and the private simulator.]
