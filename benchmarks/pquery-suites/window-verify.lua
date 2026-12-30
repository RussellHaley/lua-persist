local persist=require("persist")
local path,key,source=table.unpack(arg)
local db=persist.open(path,{provider="tree",layout="binary",encryption={keyFile=key},
    compression="lz4",cachePages=32,dirtyPages=32})
for _,name in ipairs{"accounts","contacts","messages"} do
    local file <close> = assert(io.open(source.."/"..name..".tsv"))
    local c=db:collection(name)
    local n=c:orderBy("id"):each(function(r)
        local line
        if name=="accounts" then line={r.id,r.enabled and 1 or 0}
        elseif name=="contacts" then line={r.id,r.city}
        else line={r.id,r.contactId,r.accountId,r.timestamp,r.unread and 1 or 0,r.body} end
        assert(table.concat(line,"\t")==file:read("*l"))
    end)
    assert(not file:read("*l"))
    print(name,n)
end
db:close()
