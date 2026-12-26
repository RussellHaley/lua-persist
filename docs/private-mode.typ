#import "style.typ": *
#show: template.with("Private security mode", version:"0.4 design")

= A restricted encrypted owner

Private is an opt-in policy owner for an encrypted native LPS3 store. The trusted caller supplies the native key reference, a policy guard that validates the live grant, and a per-collection allowlist. The ordinary store API keeps its current behavior when the profile is omitted or set to Standard. Sensitive and Secret remain reserved.

The first Private interface supports point reads and bounded batches. It selects approved scalar fields from detached rows, omitting other fields. No state-changing method, generic query, callback projector, subscription or maintenance method is exposed through the Private request interface. The trusted owner can retire the connection independently of request traffic. Returned records are still Lua values in the recipient's state and follow the recipient's lifetime.

== Selection and projection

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

== Trust boundary

The host authenticates the user, supplies the profile and configuration, issues generation-scoped grants and restricts which modules may open providers directly. See `handset-retirement.typ` for the handset storage-worker integration and its verification boundary. The key service owns the opaque key reference. LuaPersist verifies the desired profile at open, enforces that owner's API and denies delivery after revocation. It does not configure CPU or DMA access permissions. Record and index bytes can still share a decrypted page in the authorized worker.

Private mode is initially for an existing store with a known schema. Application writes and ordered query projections need a separate contract and tests before a handset profile can opt in. Verification must demonstrate that denied point reads and batches never deliver a row, an absent field does not reveal its value, and lock schedules retirement when the client is idle.

== Release boundary

Use 0.4.0 for the first supported security-mode release. The SDK gains a new public selection and capability contract, along with host responsibilities for provisioning, authority and delivery. Existing 0.3 stores keep their encoding. Qualification for 0.4 covers hosted activation, stale deliveries, failure cases and version rollback. RC4 stays available while these changes are under development.
