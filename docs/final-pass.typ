#import "style.typ": *
#show: template.with("Seven storage paths", version:"LPS3")
= 10,000 messages
#note[Encrypted native LuaPersist is the baseline. The other six paths store unencrypted data. Compare application work and resource use with this protection difference in mind.]
#include "final-base.typ"

Total is milliseconds for ten timed phases. The remaining latency columns are microseconds per operation. Get reads a full message. Edit updates one flag. Phone finds a contact by indexed number. Last 20 fetches complete messages and Peers projects one field. Peaks are recorded before final verification. RSS includes runtime, libraries and resident mapped pages. Component peaks overlap. File is final logical length, excluding key files and transient journals.

On this fixture encrypted LPS3 took 18.4% less total time than C SQLite and used about half the disk. Their primary get medians tied at the displayed precision. The C implementation used 2.80 MiB peak RSS versus 6.34 MiB and delivered a latest-message window in about half the time. Unencrypted native plain was fastest overall.

== Method
Seven fresh processes per path per scale rotated through each position. Each used the same 64 synthetic 96-byte message bodies, timestamp and phone indexes, batches of 25 and result checks. Repetitive bodies favor compression. C and Lua SQL use prepared relational statements and explicit queue handling. LP uses bulk insertion with compact records, revision tracking and durable reactions. Native close used checked shutdown outside the timed phases. Each encrypted process used a disposable key file. The results are host medians. Other host activity and filesystem caching can affect timing.

#pagebreak()
= 100,000 messages
#include "final-large.typ"

The small workload loaded 1,000 contacts and 1,000 jobs. The large run loaded 10,000 contacts and 100,000 jobs. Both performed 500 dispersed gets, 300 phone lookups, 100 full windows, 100 projected windows, 100 updates, 50 enqueues and 50 dispatches. Both reopened and verified results. Totals include loading and job processing. Comparing the two totals alone cannot isolate database growth.

== How to read the larger run
The encrypted file was the smallest. It used 56% less disk than direct C SQLite. C SQLite used 2.81 MiB peak process memory versus 6.39 MiB and fetched a single message in 3.71 µs versus 6.62 µs. The encrypted median edit took 192.42 µs versus 206.58 µs. The LP on LMDB process touched a large mapped working set. RSS does not measure how much heap LMDB requires.

Host totals were noisy. Encrypted LPS3 ranged from 3.01 to 7.62 seconds, C SQLite from 3.54 to 7.67 seconds and direct Lua SQLite from 3.18 to 9.12 seconds. The encrypted path finished sooner in five of seven blocks against C SQLite. The trials establish no consistent speed ranking for physical storage. The unencrypted LZ4 file reached 7,868 KiB, near that configuration's 8 MiB ceiling. Its format and allocation units differ from LPS3, so these two rows cannot isolate the cost of AES alone.

== Separate checked-close repeat
The 100,000-message cache study used 16,000 reads, 100 updates, a 256-page ceiling and an opaque test key. Across 30 blocks, checked LPS3 measured 46.67 ms for timed operations, 3.13 µs per scattered get, 147.60 µs per update and 50.48 µs per verification close. Native peak was 1,134.17 KiB and Lua peaked at 486.01 KiB. The larger cache and different schema preclude direct comparison with the seven-path rows.
