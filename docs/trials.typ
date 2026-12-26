#import "style.typ": note
#pagebreak()
= NuttX simulator / base trial
Latency in microseconds. Each cell shows the median of the three trial p50s followed by the median of the three trial p95s. One job seed batch includes its reaction. Single enqueue and reaction timings are separate.
#table(columns: (1.3fr,1fr,1fr,),
[*Operation*],[*Tree*],[*SQLite*],
[25 contacts],[2166 / 2397],[1761 / 1988],
[25 messages],[2740 / 2907],[2174 / 2375],
[25 jobs + reaction],[2895 / 3066],[2610 / 2765],
[Message by ID],[54 / 65],[38 / 42],
[Phone index],[98 / 128],[67 / 84],
[Latest 20],[732 / 861],[363 / 483],
[Flag update],[469 / 609],[436 / 570],
[Enqueue],[398 / 545],[436 / 546],
[React + ack],[381 / 525],[360 / 529],
)
== Storage and recovery
#table(columns:(1fr,1fr,1fr,1fr,1fr),
[*Provider*],[*File MiB*],[*Writes MiB*],[*Sync calls*],[*Open ms*],
[Tree],[5.81],[25.21],[1440],[18.082],
[SQLite],[3.75],[53.30],[3604],[0.363],
)
Tree peak dirty pages reached 12 (48 KiB of page payload), in addition to the 64 KiB cache, 32 KiB allocation map and control structures. SQLite reported 143,288 bytes of managed heap at peak. Neither measure includes total Lua or process memory.
#note[File size is the final database length. Write and sync totals cover timed operations only. Reopen includes registration and journal recovery with a warm host filesystem. The tree traverses retained generations. SQLite opens lazily.]
#pagebreak()
= Mac host / base trial
Latency in microseconds. Each cell shows the median of the three trial p50s followed by the median of the three trial p95s. One job seed batch includes its reaction. Single enqueue and reaction timings are separate.
#table(columns: (1.3fr,1fr,1fr,1fr,),
[*Operation*],[*Tree*],[*Mapped*],[*SQLite*],
[25 contacts],[514 / 559],[505 / 564],[587 / 668],
[25 messages],[677 / 735],[692 / 750],[759 / 865],
[25 jobs + reaction],[776 / 830],[797 / 881],[933 / 1094],
[Message by ID],[20 / 29],[20 / 28],[10 / 15],
[Phone index],[31 / 43],[30 / 41],[15 / 21],
[Latest 20],[72 / 75],[72 / 78],[72 / 76],
[Flag update],[255 / 284],[272 / 305],[256 / 315],
[Enqueue],[240 / 271],[246 / 279],[286 / 400],
[React + ack],[242 / 273],[253 / 281],[269 / 358],
)
== Storage and recovery
#table(columns:(1fr,1fr,1fr,1fr,1fr),
[*Provider*],[*File MiB*],[*Writes MiB*],[*Sync calls*],[*Open ms*],
[Tree],[5.81],[25.21],[1440],[12.476],
[Mapped],[5.81],[25.21],[1440],[12.218],
[SQLite],[3.75],[53.30],[3604],[0.195],
)
Tree peak dirty pages reached 12 (48 KiB of page payload), in addition to the 64 KiB cache, 32 KiB allocation map and control structures. SQLite reported 146,880 bytes of managed heap at peak. Neither measure includes total Lua or process memory.
#note[File size is the final database length. Write and sync totals cover timed operations only. Reopen includes registration and journal recovery with a warm host filesystem. The tree traverses retained generations. SQLite opens lazily.]
#pagebreak()
= Mac host / large trial
Latency in microseconds. Each cell shows the median of the three trial p50s followed by the median of the three trial p95s. One job seed batch includes its reaction. Single enqueue and reaction timings are separate.
#table(columns: (1.3fr,1fr,1fr,1fr,),
[*Operation*],[*Tree*],[*Mapped*],[*SQLite*],
[25 contacts],[594 / 649],[603 / 646],[647 / 766],
[25 messages],[755 / 838],[780 / 877],[787 / 937],
[25 jobs + reaction],[952 / 1011],[1018 / 1110],[971 / 1187],
[Message by ID],[24 / 36],[24 / 36],[11 / 16],
[Phone index],[34 / 50],[33 / 49],[16 / 23],
[Latest 20],[73 / 76],[74 / 84],[74 / 78],
[Flag update],[310 / 364],[336 / 402],[257 / 377],
[Enqueue],[324 / 367],[356 / 411],[287 / 365],
[React + ack],[330 / 374],[368 / 409],[286 / 402],
)
== Storage and recovery
#table(columns:(1fr,1fr,1fr,1fr,1fr),
[*Provider*],[*File MiB*],[*Writes MiB*],[*Sync calls*],[*Open ms*],
[Tree],[78.05],[467.34],[25200],[169.079],
[Mapped],[78.05],[467.34],[25200],[163.614],
[SQLite],[46.88],[866.43],[59744],[0.201],
)
Tree peak dirty pages reached 16 (64 KiB of page payload), in addition to the 64 KiB cache, 32 KiB allocation map and control structures. SQLite reported 146,880 bytes of managed heap at peak. Neither measure includes total Lua or process memory.
#note[File size is the final database length. Write and sync totals cover timed operations only. Reopen includes registration and journal recovery with a warm host filesystem. The tree traverses retained generations. SQLite opens lazily.]
