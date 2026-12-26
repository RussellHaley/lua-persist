-- Single-owner reference engine. File mode is for small simulator data sets.
local codec=require("persist.codec")
local M={}
local function checksum(s)
    local a,b=1,0
    for i=1,#s do
        a=(a+s:byte(i))%65521
        b=(b+a)%65521
    end
    return string.pack(">I2I2",a,b)
end

local function loadSlot(path)
    local f,err,errno=io.open(path,"rb")
    if not f then
        if errno==2 then return nil end
        error(err)
    end
    local raw=assert(f:read("a"))
    assert(f:close())
    local data=raw:sub(5)
    if raw:sub(1,4)~=checksum(data) then return false end
    local ok,x=pcall(codec.decode,data)
    if ok and type(x)=="table" and x.version==1 and type(x.rows)=="table"
        and math.type(x.seq)=="integer" then return x end
    return false
end

function M.open(path)
    local current={rows={},seq=0,version=1}
    if path then
        local a,b=loadSlot(path..".0"),loadSlot(path..".1")
        assert(a or b or (a==nil and b==nil),"PERSIST.CORRUPT")
        if a then current=a end
        if b and b.seq>current.seq then current=b end
    end
    local env,active,closed={}
    function env:begin(write)
        assert(not active and not closed,"PERSIST.BUSY")
        active=true
        local live=true
        local tx={}
        local rows=current.rows
        if write then
            rows={}
            for k,v in pairs(current.rows) do rows[k]=v end
        end
        function tx:get(k) assert(live) return rows[k] end
        function tx:put(k,v) assert(live and write and type(v)=="string") rows[k]=v end
        function tx:del(k) assert(live and write) rows[k]=nil end
        function tx:cursor(prefix,reverse)
            assert(live)
            local keys={}
            for k in pairs(rows) do
                if k:sub(1,#prefix)==prefix then keys[#keys+1]=k end
            end
            table.sort(keys)
            local i=reverse and #keys+1 or 0
            return function()
                assert(live)
                i=i+(reverse and -1 or 1)
                local k=keys[i]
                if k then return k,rows[k] end
            end
        end
        function tx:abort()
            if live then live,active=false,false end
        end
        function tx:commit()
            assert(live and write and current.seq<2147483647)
            local nextState={seq=current.seq+1,rows=rows,version=1}
            if path then
                local data=codec.encode(nextState)
                local f=assert(io.open(path.."."..(nextState.seq%2),"wb"))
                local written,e=f:write(checksum(data)..data)
                local closedOK,msg=f:close()
                assert(written,e)
                assert(closedOK,msg)
            end
            current=nextState
            self:abort()
        end
        return tx
    end
    function env:close() assert(not active) closed=true end
    return env
end
return M
