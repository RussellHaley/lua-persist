-- Deliberately do not purge between phases. Observe recovery after a stream
-- of misses gives way to a small, frequently revisited inbox working set.
math.randomseed(73641)
local function recent() return n-math.random(0,255) end
phase("warm",4000,recent)
phase("skew",4000,function(i) return i%10==0 and math.random(n) or recent() end)
phase("spread",4000,function() return math.random(n) end)
phase("switch",4000,recent)
phase("steady",4000,recent)
assert(d:syncAndClose())
print("PASS")
