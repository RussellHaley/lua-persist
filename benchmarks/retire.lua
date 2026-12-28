local crypto=os.getenv("LP_BENCH_CRYPTO") or "mbedtls"
assert(crypto=="mbedtls" or crypto=="openssl")
package.cpath=(crypto=="mbedtls" and "./build/host/pool-mbedtls/?.so;" or "./build/host/pool/?.so;")..package.cpath
-- Matched host lifecycle workload. The key and store are private trial files.
local mode, sdk, path, key = table.unpack(arg, 1, 4)
package.path = sdk .. "/?.lua;" .. sdk .. "/?/init.lua"
package.cpath = "./build/host/pool/?.so"

local persist = require("persist")
local rows, cycles = 1000, 100
local schema = {slot=1, fields={{"body", "bytes"}, {"seen", "boolean"}}, indexes={"seen"}}
local options = {provider="tree", compression="lz4", layout="binary", encryption={keyFile=key}}

local seed = persist.open(path, options)
assert(seed:cacheStats().cacheLimit == 32)
local items = seed:collection("items", schema)
for offset = 0, rows-1, 25 do
    items:insertMany(25, function(i, row)
        row.id = offset + i
        row.body = ("message " .. row.id .. " "):rep(12)
        row.seen = false
    end)
end
assert(seed:syncAndClose())

local guard = {live=true}
function guard:authority() return "session" end
function guard:valid(token) return token == 1 and self.live end
function guard:authorize() return true end
options.policy = guard

local peak, dirty = 0, 0
local read, update, cleanup = {}, {}, {}
for i = 1, cycles do
    guard.live = true
    local owner = persist.open(path, options)
    assert(owner:capabilities().limits.dirtyPages == 34)
    local id = (i * 31) % rows + 1
    local started = clock_ns()
    local got, row = owner:request(1, function(db)
        return db:collection("items", schema):get(id)
    end)
    read[i] = clock_ns() - started
    assert(got and row.id == id and row.body == ("message " .. id .. " "):rep(12) and not row.seen)
    started = clock_ns()
    local updated = owner:request(1, function(db)
        db:collection("items", schema):update(id, {seen=true})
    end)
    update[i] = clock_ns() - started
    assert(updated)
    local measured, stats = owner:request(1, function(db)
        return db:cacheStats()
    end)
    assert(measured and stats.cacheLimit == 32)
    peak = math.max(peak, stats.nativePeak)
    dirty = math.max(dirty, stats.peakPages)
    -- The host revokes the grant and dispatches cleanup. It never submits a client
    -- request to trigger release. The next cycle's open requires the same pool.
    guard.live = false
    started = clock_ns()
    if mode == "baseline" then
        assert(owner:syncAndClose())
    else
        local ok, status = owner:retire()
        assert(ok and status.closed and status.checked)
    end
    cleanup[i] = clock_ns() - started
end

options.policy = nil
local reopened = persist.open(path, options)
local final = reopened:collection("items", schema)
assert(final:count() == rows)
assert(final:where("seen", true):requireIndex():count() == cycles)
for i = 1, cycles do
    assert(final:get((i * 31) % rows + 1).seen)
end
assert(reopened:syncAndClose())

local function finish(name, durations)
    for i, ns in ipairs(durations) do record_time(i, ns) end
    finish_time(name, cycles)
end
finish("read", read)
finish("update", update)
finish("cleanup", cleanup)
usage(0, dirty)
print("NATIVE," .. peak)
print("PASS")
