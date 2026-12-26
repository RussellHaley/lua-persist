local root=arg[6].."/"
package.path=root.."?.lua;"..root.."?/init.lua"
local mode=arg[7]
if mode=="gen" then collectgarbage("generational")
elseif mode=="inc" then collectgarbage("incremental")
elseif mode=="tight" then collectgarbage("incremental",140,200,13)
elseif mode=="low" then collectgarbage("incremental",110,200,12)
elseif mode=="lean" then collectgarbage("incremental",120,300,13)
elseif mode=="smallgen" then collectgarbage("generational",10,75)
else assert(mode=="default") end
dofile(arg[1]=="lz4" and "build/memory/workload.lua" or "spec/memory/observers.lua")
