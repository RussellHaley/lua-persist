#import "style.typ": *
#show: template.with("Secret security mode", version:"0.4 design")

= Provider-owned secret operations

Secret gives a trusted host a request facade for operations on opaque provider handles. The provider owns any key, seed or underlying value. The SDK accepts only a grant token, a declared operation name and an opaque handle validated by that provider. The facade has no database, query, record, generic callback or raw-value interface.

```lua
local owner = persist.open(nil, {
    security = "secret",
    secretProvider = trustedProvider,
    policy = trustedGuard,
    secretOperations = {
        verify = {result = "boolean"},
        current_code = {result = "decimal", digits = 6},
    },
})
local allowed, approved = owner:request(grant, "verify", opaqueHandle)
```

The host adopts a provider only if its deployment contract has been qualified. `trustedProvider:qualified()` attests that the host permits that provider. `validate(handle, operation)` verifies the handle's ownership, scope and lifetime. `invoke(operation, handle)` returns a boolean or a nonnegative integer smaller than the declared decimal width. The facade formats that integer as a six- to eight-digit string. String and table results from the provider are rejected, as are extra request arguments. The provider must count attempts and enforce its own operation-specific security and retry rules.

The policy guard supplies `authority()`, `valid(grant, phase)` and `authorize(request, grant)`. The owner verifies the authority generation and checks grants before invoking an operation and before returning its result. Provider and policy exceptions become stable error descriptors. Neither the original exception nor a raw result is delivered on failure. The host should discard already delivered codes or booleans when their UI or protocol lifetime ends.

== Lock and revocation

The trusted host calls `owner:retire()` on the serialized worker even when the client is idle. It closes admission first and calls `trustedProvider:retire()`. Retirement during a request fences the result immediately and defers cleanup until that request unwinds. Failed cleanup leaves the owner fenced and the host can retry retirement. The provider must make retirement retry safe even when its previous call reported an ambiguous failure. A provider's successful retirement attests to release of its operations or keys under its own contract. It does not certify disk durability or physical memory erasure.

== Verification and costs

The tests use an inert provider-owned fixture handle. They cover operation admission, foreign handles, result typing, revoked delivery, reentrant and idle cleanup, and sanitized errors. `capabilities().securityWarning` warns that provider crossings and authorization can add latency. Run `make benchmark-security` for seven fresh-process trials of the inert facade's invoke, denial and reopen costs in `build/benchmarks/security/`; see `security-benchmark.typ`. These numbers exclude the provider. Measure the real provider on the target before quoting latency or memory. The host adapter tests do not verify hardware key custody or handset deployment. Production providers must verify key isolation, reset, revocation, and handle scoping in the target's threat model.
