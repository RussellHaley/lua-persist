-- Offline migration. The caller owns both handles, activation and retirement.
-- Refuse partial catalogs even when omitted collections would have zero rows.
local copy=require("persist.generation")
return function(source,target,names,generation,batch,links)
    assert(source.legacySource and not target.legacySource and target.provider=="tree"
        and target:capabilities().limits.largeVolume,"PERSIST.MIGRATION")
    require("persist.ranges").array(names,1,64,"PERSIST.MIGRATION")
    local expected={}
    for _,name in ipairs(names) do expected[name]=true end
    for _,db in ipairs({source,target}) do
        db:_read(function(t)
            for _,name in t:cursor("n",false) do
                assert(expected[name],"PERSIST.MIGRATION")
            end
        end)
    end
    return copy(source,target,names,generation,batch,links)
end
