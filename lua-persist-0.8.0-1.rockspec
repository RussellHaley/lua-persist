package = "lua-persist"
version = "0.8.0-1"
source = { url = "git+https://github.com/WinLua/lua-persist", tag = "v0.8.0" }
description = {
    summary = "Transactional ordered collections and observable queries for Lua",
    license = "BSD-3-Clause"
}
dependencies = { "lua >= 5.4" }
build = {
    type = "builtin",
    modules = {
        ["persist"] = "persist/init.lua",
        ["persist.catalog"] = "persist/catalog.lua",
        ["persist.bulk"] = "persist/bulk.lua",
        ["persist.stream"] = "persist/stream.lua",
        ["persist.jobs"] = "persist/jobs.lua",
        ["persist.changes"] = "persist/changes.lua",
        ["persist.journal"] = "persist/journal.lua",
        ["persist.intent"] = "persist/intent.lua",
        ["persist.providers.native"] = "persist/providers/native.lua",
        ["persist.packed"] = "persist/packed.lua",
        ["persist.migrate"] = "persist/migrate.lua",
        ["persist.interchange"] = "persist/interchange.lua",
        ["persist.codec"] = "persist/codec.lua",
        ["persist.compat"] = "persist/compat.lua",
        ["persist.observe"] = "persist/observe.lua",
        ["persist.failure"] = "persist/failure.lua",
        ["persist.upgrade"] = "persist/upgrade.lua",
        ["persist.access"] = "persist/access.lua",
        ["persist.secret"] = "persist/secret.lua",
        ["persist.policy"] = "persist/policy.lua",
        ["persist.generation"] = "persist/generation.lua",
        ["persist.counts"] = "persist/counts.lua",
        ["persist.query.planner"] = "persist/query/planner.lua",
        ["persist.query.executor"] = "persist/query/executor.lua",
        ["persist.query.pagination"] = "persist/query/pagination.lua",
        ["persist.query.relations"] = "persist/query/relations.lua",
        ["persist.query.joins"] = "persist/query/joins.lua",
        ["persist.query.keys"] = "persist/query/keys.lua",
        ["persist.query.aggregate"] = "persist/query/aggregate.lua",
        ["persist.query.groups"] = "persist/query/groups.lua",
        ["persist.query.sets"] = "persist/query/sets.lua",
        ["persist.maintenance"] = "persist/maintenance.lua",
        ["persist.index_rebuild"] = "persist/index_rebuild.lua",
        ["persist.index"] = "persist/index.lua",
        ["persist.rebuild"] = "persist/rebuild.lua",
        ["persist.query"] = "persist/query.lua",
        ["persist.tuner"] = "persist/tuner.lua",
        ["persist.record"] = "persist/record.lua",
        ["persist.providers.memory"] = "persist/providers/memory.lua",
        ["persist.providers.lmdb"] = "persist/providers/lmdb.lua"
    },
    copy_directories = {"docs"}
}
