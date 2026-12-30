"""Embed the Lua code used by the Sensitive runtime fixture."""

# Keep the encrypted owner and its trusted collection schema options. The
# observe and journal modules also install hooks used by ordinary DB writes.
MODULES = (
    ("persist", "persist/init.lua"),
    ("persist.access", "persist/access.lua"),
    ("persist.catalog", "persist/catalog.lua"),
    ("persist.changes", "persist/changes.lua"),
    ("persist.codec", "persist/codec.lua"),
    ("persist.counts", "persist/counts.lua"),
    ("persist.failure", "persist/failure.lua"),
    ("persist.interchange", "persist/interchange.lua"),
    ("persist.journal", "persist/journal.lua"),
    ("persist.observe", "persist/observe.lua"),
    ("persist.packed", "persist/packed.lua"),
    ("persist.policy", "persist/policy.lua"),
    ("persist.providers.native", "persist/providers/native.lua"),
    ("persist.query", "persist/query.lua"),
    ("persist.query.planner", "persist/query/planner.lua"),
    ("persist.query.executor", "persist/query/executor.lua"),
    ("persist.query.pagination", "persist/query/pagination.lua"),
)


def source_array(symbol, path):
    payload = path.read_bytes()
    lines = [f"static const unsigned char {symbol}[] = {{"]
    for start in range(0, len(payload), 32):
        lines.append("    " + ",".join(map(str, payload[start:start + 32])) + ",")
    lines.append("};")
    return "\n".join(lines)


def bundle(root):
    fixture = root / "spec/sdk"
    arrays = [source_array("sensitive_entry", fixture / "sensitive-runtime.lua")]
    modules = []
    for name, path in MODULES:
        symbol = "sensitive_" + name.replace(".", "_")
        arrays.append(source_array(symbol, root / path))
        modules.append(f'    {{"{name}", {symbol}, sizeof {symbol}}},')
    index = "\n".join([
        "static const struct {",
        "    const char *name;",
        "    const unsigned char *source;",
        "    size_t size;",
        "} sensitive_modules[] = {",
        *modules,
        "};",
    ])
    loader = (fixture / "sensitive-loader.inc").read_text(encoding="utf-8")
    return "\n\n".join([*arrays, index, loader])
