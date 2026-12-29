-- Return only closed-set categories. Never forward provider messages.
local M={}
local categories={
    ABORTED="aborted",DIRTY_LIMIT="dirty",KEY_LIMIT="item",VALUE_LIMIT="item",ALLOCATION="memory",
    INTEGRITY="integrity",AUTH="authentication",KEY_HANDLE="denied",
    CAPACITY="capacity",MAP_LIMIT="capacity",SPACE_LIMIT="capacity",IO="io",
    READ="io",DEVICE_BUSY="busy",WRITE="storage",REOPEN="storage",TREE_OPEN="io",SQLITE_OPEN="io",BUSY="busy",CONFLICT="conflict",
    PLAN="plan",NO_INDEX="plan",NO_ORDER_INDEX="plan",BUDGET="budget",
    SECURITY_PROFILE="plan",SECURITY_UNAVAILABLE="denied",
    STALE="stale",TOKEN="stale",DENIED="denied",SCHEMA="schema",
    OUTCOME_UNKNOWN="unknown",RECOVERY_REQUIRED="unknown",COMMIT="io",
    INDEX_MAINTENANCE="busy",INDEX_REBUILD="plan",INDEX_REBUILD_STALE="stale",INDEX_LIMIT="capacity",INDEX_WORKSPACE="storage",
    INDEX_PROVIDER="plan",INDEX_EXISTS="schema",OVERSIZED="budget",
    INDEX_CHECK="plan",INDEX_CHECK_STALE="stale",
    COLLECTION_OPTIONS="schema",COLLECTION_EXISTS="schema",UNKNOWN_COLLECTION="schema",
    MIGRATION="migration",VERIFY="migration"}
function M.describe(err,ctx)
    local code=type(err)=="string" and err:match("PERSIST%.([A-Z_]+)$")
    local category=categories[code] or "other"
    local reason=ctx.cause and ctx.cause:match("PERSIST%.([A-Z_]+)$") or code
    local cause=categories[reason]
    local certainty=ctx.certainty
    if certainty=="unknown" or code=="OUTCOME_UNKNOWN" then
        certainty,category="unknown","unknown"
    end
    return {category=category,cause=cause or false,code=categories[reason] and reason or false,phase=ctx.phase,certainty=certainty,
        reconcile=certainty=="unknown" or certainty=="committed" or category=="unknown",
        stats=category~="denied" and ctx.stats or false}
end
function M.attempt(db,fn)
    if db.capture or db.writer or db.reading or db.dispatching then
        return false,M.describe("PERSIST.BUSY",{phase="begin",certainty="none"})
    end
    local ctx={phase="read",certainty="none"}
    db.capture=ctx
    local ok,v=pcall(db.atomic,fn,db)
    db.capture=nil
    if not ok then
        if ctx.certainty=="unknown" or ctx.certainty=="committed" then
            -- Reconciliation survives cleanup and every retirement retry.
            db.reconcileRequired=true
        end
        return false,M.describe(v,ctx)
    end
    return true,v
end
return M
