local out=assert(io.open(arg[1],"wb"))
math.randomseed(17)
for i=1,32 do
    for j=1,384 do out:write(string.char(math.random(0,255))) end
    out:write(string.rep("xyz",80))
end
assert(out:close())
