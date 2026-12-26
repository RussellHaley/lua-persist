package = "lua-persist"
version = "0.3.0rc2-1"
source = { url = "git+https://github.com/RussellHaley/lua-persist" }
description = {
    summary = "Transactional ordered collections and observable queries for Lua",
    license = "BSD-3-Clause"
}
dependencies = { "lua >= 5.4" }
build = {
    type = "builtin",
    modules = {
        ["persist"] = "persist/init.lua",
        ["persist.journal"] = "persist/journal.lua",
        ["persist.intent"] = "persist/intent.lua",
        ["persist.providers.native"] = "persist/providers/native.lua",
        ["persist.packed"] = "persist/packed.lua",
        ["persist.migrate"] = "persist/migrate.lua",
        ["persist.interchange"] = "persist/interchange.lua",
        ["persist.codec"] = "persist/codec.lua",
        ["persist.compat"] = "persist/compat.lua",
        ["persist.observe"] = "persist/observe.lua",
        ["persist.counts"] = "persist/counts.lua",
        ["persist.ranges"] = "persist/ranges.lua",
        ["persist.rebuild"] = "persist/rebuild.lua",
        ["persist.query"] = "persist/query.lua",
        ["persist.record"] = "persist/record.lua",
        ["persist.providers.memory"] = "persist/providers/memory.lua",
        ["persist.providers.lmdb"] = "persist/providers/lmdb.lua"
    },
    copy_directories = {"docs"}
}
