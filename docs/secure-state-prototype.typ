#import "style.typ": *
#show: template.with("Bounded Lua state prototype", version:"LPS3 / RC4")

= A separate state with a wiping allocator

The host probe creates an independent Lua state with a 512 KiB aligned arena. Free, shrink and moving resize clear bytes before reuse. An allocation that exceeds the arena fails without borrowing from the ordinary heap and preserves the existing allocation on failed growth. After `lua_close` the host clears the entire arena. The test covers metadata consistency, alignment, two independent global environments, out-of-memory handling and successful use after exhaustion.

The prototype has no board protection and loads no product bindings. Its allocator only accounts for allocations routed through that Lua state. Native bindings, stacks and values copied to other components require separate treatment.

== Host measurements

Seven fresh process pairs per allocator alternated order. Both arms ran the same deterministic Lua workload with the same Lua 5.5.1 library. The bounded arm coalesces adjacent free blocks and scans for a suitable free block. Open includes clearing and initializing the arena. Close includes the full arena wipe. Reported values are medians. This is a Lua allocator microbenchmark separate from the encrypted database benchmarks.

#table(columns:(2.1fr,1fr,1fr),
[*Metric*],[*Ordinary Lua*],[*Bounded state*],
[Open], [0.014 ms], [0.217 ms],
[Workload], [0.269 ms], [3.435 ms],
[Close and release], [0.015 ms], [0.194 ms],
[Peak live Lua bytes], [47,064 B], [47,064 B],
[Process RSS], [1,753,088 B], [2,146,304 B],
[Dedicated arena reservation], [0 B], [524,288 B])

The standalone pressure test reached 257,849 live bytes before an allocation failed. The first prototype scanned the full arena to coalesce free blocks. Its exploratory workload median was 6.989 ms and its close median was 0.877 ms. Adjacent coalescing improved both, but the final workload still took about 13 times longer than the ordinary allocator in this fixture.

== Decision

Keep this as a feasibility probe. Before using a dedicated Lua state for Sensitive, measure realistic binding and database workloads, worst-case allocation scans, total internal SRAM budget, failure paths and the location of plaintext copies. Prefer provider handles for secrets that do not need Lua materialization. Hardware isolation requires board qualification.

Run `bash scripts/secure-state.sh profile` for the sanitizer test followed by the optimized process pairs. See `spec/memguard/secure-state.c` and `benchmarks/results/secure-state` for the prototype and raw samples.
