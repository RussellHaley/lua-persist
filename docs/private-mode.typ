#import "style.typ": *
#show: template.with("Private security mode", version:"0.4 design")

= A restricted encrypted owner

Private is an opt-in policy owner for an encrypted native LPS3 store. The trusted caller supplies the native key reference, a policy guard that validates the live grant, and a per-collection allowlist. The ordinary store API keeps its current behavior when the profile is omitted or set to Standard. Sensitive and Secret use separate host contracts described in the memory security review.

The Private interface supports projected point reads, bounded batches and opt-in indexed ordering. A trusted collection may enable insert, conditional update and conditional delete independently. Generic queries, caller-defined projections, subscriptions, and maintenance remain unavailable through the request interface. The trusted owner can retire the connection independently of request traffic. Returned records are still Lua values in the recipient's state and follow the recipient's lifetime.

== Selection and projection

In 0.5, provision the catalog through a trusted writable owner before opening restricted requests. The request's lookup accepts only the name. The stored schema must match the trusted declaration.

```lua
local owner = persist.open(path, {
    provider = "tree",
    security = "private",
    layout = "binary",
    compression = "lz4",
    encryption = {keyRef = profileKey},
    policy = trustedGuard,
    privateCollections = {
        items = {
            schema = {slot = 1, fields = {
                {"label", "bytes"}, {"body", "bytes"},
            }},
            fields = {"label"},
        },
    },
})

local allowed, result = owner:request(grant, function(db)
    return db:collection("items"):get(42)
end)
```

Set the schema at the owner boundary. An application request supplies a known collection name and IDs. A point read can return the selected label, while the stored body stays inside the database operation. A batch provides IDs and found flags in input order. A revision read also provides the row revision. These metadata are visible to a granted point reader even when the field projection does not include them.

== Bounded ordered reads and conditional writes

The owner can add an `order` list to a collection's configuration. Each entry must also be in `fields` and have a declared simple index, or be the primary ID. Use `c:ordered("label", 20, true)` for up to 20 rows in descending order. The limit must be from 1 through 128. This operation reads one indexed snapshot, resolves ties by ID and authorizes both the point and the projected fields for each row. An unauthorized row fails the whole request. An ordered read never falls back to a scan. It returns neither pagination tokens nor query statistics.

The owner can configure `writes = {insert={"label"}, update={"label"}, delete=true}`. Fields are explicit per operation and values must be scalar. Pass an ID with `c:insert(row)`. For an existing record get its revision using `c:getWithRevision(id)`, then call `c:updateIf(id, patch, revision)` or `c:deleteIf(id, revision)`. The guard checks the target ID, write intent, actual changed fields and affected indexes. An update keeps fields absent from the patch. A stale revision is a conflict. Each call performs a single transaction and returns only a success flag. Use one mutation per owner request. The usual commit-certainty result applies if authority changes or delivery fails after a write.

== Trust boundary

The host authenticates the user, supplies the profile and configuration, issues generation-scoped grants and restricts which modules may open providers directly. See `handset-retirement.typ` for the handset storage-worker integration and its verification boundary. The key service owns the opaque key reference. LuaPersist verifies the desired profile at open, enforces that owner's API and denies delivery after revocation. It does not configure CPU or DMA access permissions. Record and index bytes can still share a decrypted page in the authorized worker.

Private mode uses a known owner-provided schema. The handset qualifies the bounded interfaces on a disposable encrypted profile before enrolling any production profile. Verification must demonstrate that denied point reads and batches never deliver a row, an absent field does not reveal its value, and lock schedules retirement when the client is idle.

== 0.4 handset candidate evidence

The handset test `phone-lp-private-qualification` builds the candidate SDK with the handset record-protection provider and vault code. The fixture acquires an opaque key lease and opens a disposable encrypted LPS3 store. It checks bounded ascending and descending order, field and row denial, insert, conditional update and delete, stale revisions, and an actual write denial followed by rollback. It revokes the grant and key, waits for an independent process to claim the ownership lock before allowing the candidate process to exit, and reopens with a fresh key lease to verify the durable rows.

The frozen handset source and SDK candidate passed seven CTests. They covered the Private fixture, idle retirement, tree recovery, RC3, access integration, and both operator builds. The SDK inputs manifest SHA-256 is `48c24a28784485fdaec75151944d9b9a0fcf726eb3fdba943f488aedf62d25a0`. The source snapshot prevented app changes in the shared checkout from invalidating the compiled module inventory during the run.

This is an isolated host candidate using the handset's key and storage components. The separate idle-retirement test drives actual handset events. Existing application profiles still use the previous policy wrapper and SDK pin. A production migration requires explicit activation and rollback evidence for the new SDK, handset application coverage, and physical-device qualification.

== Release boundary

Use 0.4.0 for the first supported security-mode release. The SDK gains a new public selection and capability contract, along with host responsibilities for provisioning, authority and delivery. Existing 0.3 stores keep their encoding. Qualification for 0.4 covers hosted activation, stale deliveries, failure cases and version rollback. RC4 stays available while these changes are under development.

== Performance measurement

Run `make benchmark-security` for the separate seven-trial Standard/Private/inert-Secret contract. It measures projected reads, batches, ordered reads, conditional writes, denials and checked reopen without changing the published Standard v2 workload. See `security-benchmark.typ` for the measurements and interpretation limits.
