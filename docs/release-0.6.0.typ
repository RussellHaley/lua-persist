#import "style.typ": *
#show: template.with("LuaPersist 0.6.0 release notes", version: "0.6.0")

= LuaPersist 0.6.0

LuaPersist now supports offline add, change, drop and rebuild for
secondary indexes. Load `require("persist.index")` to start one
operation, query its durable status, advance it in bounded steps or cancel
before publication.

The existing database is the default workspace. You can supply a separate
database to stage encoded index entries before loading them into the
source. Use a function that opens the workspace on RAM32 so the SDK can
alternate the source and workspace handles in the single native pool.
Close other application handles and keep exclusive access throughout
maintenance, including after a restart.

Preflight checks storage headroom. The job pauses on definite capacity
exhaustion and resumes from the saved checkpoint. Build and verify a new
index before publishing it. Change and rebuild keep the existing index
available through verification. Drop publishes removal and then reclaims
the old entries. Optional progress and error callbacks report job state.
Index maintenance emits no record-change notifications.

See #link("index-rebuild.pdf")[Offline index maintenance] for examples,
budget options, recovery and provider support.

== Install

```sh
git clone --branch v0.6.0 https://github.com/WinLua/lua-persist.git
cd lua-persist
luarocks make lua-persist-0.6.0-1.rockspec
```

For native adapters, run `make host` from the same tag and put
`./build/host/?.so` on `LUA_CPATH`. See the
#link("api-reference.pdf")[API reference] for the supported Lua contract.

== Upgrade and compatibility

The SDK opens existing stores. Back up the database and upgrade every
reader before starting index maintenance. The first maintenance job
records an extended format marker that older SDKs reject, including if
the job is later cancelled. An older application version needs a backup
from before that marker was written.

The native tree and mapped providers support all four operations. SQLite
and LMDB retain the existing in-place rebuild. In-flight jobs from the
development rebuild API remain resumable. Restricted profiles keep their
current access rules. Where the host supplies a frozen collection
declaration, update it after changing that collection's indexes.

For applications upgrading from 0.4, see the
#link("release-0.5.0.pdf")[strict catalog migration].
