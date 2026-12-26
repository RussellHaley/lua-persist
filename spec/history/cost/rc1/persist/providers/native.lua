local native=require("lp_native")
local M={clock=native.clock}
function M.open(path,opts)
    if opts.compression or opts.encryption then
        assert(native.frames==1,"PERSIST.TRANSFORM_UNAVAILABLE")
    end
    local h=native.open(path,opts.provider,opts.compression,opts.encryption and opts.encryption.keyFile,opts.maxBytes,opts.trimBytes,opts.mergeLeaves)
    local active
    local env={compact=native.compact,largeWindows=native.largeWindows}
    if opts.provider~="sqlite" and h.window then
        function env:window(...) return h:window(...) end
        if native.lookup then
            function env:lookup(prefix,read,projection,packed,covered)
                return h:window(prefix,false,1,read,projection,packed,covered,true)
            end
        end
    end
    if opts.provider~="sqlite" then
        function env:compactStep(budget) return h:compactStep(budget) end
        function env:space() return h:space() end
    end
    function env:metrics() return h:metrics() end
    function env:close() assert(not active) h:close() end
    -- One method set per open handle. Never recycle an expired transaction.
    local methods={}
    local mt={__index=methods}
    local write
    if native.staging and opts.provider~="sqlite" then
        function methods:stage(encode,row,k,tag,value)
            assert(active==self and write)
            encode(row,h,k,tag,value)
        end
    end
    function methods:seek(k,reverse,strict)
        assert(active==self,"PERSIST.EXPIRED")
        return h:seek(k,reverse and -1 or 1,strict)
    end
    function methods:get(k)
        assert(active==self)
        if not native.compact then local _,v=h:seek(k,0,false) return v end
        return h:seek(k,0,false,true)
    end
    function methods:put(k,v) assert(active==self and write) h:put(k,v) end
    function methods:del(k) assert(active==self and write) h:put(k,nil) end
    function methods:cursor(prefix,reverse)
        assert(active==self)
        if not write and opts.provider~="sqlite" and h.cursor then
            return h:cursor(prefix,reverse)
        end
        local last=reverse and prefix.."\255" or prefix
        local strict=false
        return function()
            assert(active==self)
            local k,v=h:seek(last,reverse and -1 or 1,strict)
            if not k or k:sub(1,#prefix)~=prefix then return end
            last,strict=k,true
            return k,v
        end
    end
    function methods:commit()
        assert(active==self and write)
        h:finish(true)
        active=nil
    end
    function methods:abort()
        if active==self then h:finish(false) active=nil end
    end
    function env:begin(w)
        assert(not active,"PERSIST.BUSY")
        local tx=setmetatable({},mt)
        h:begin(w)
        active,write=tx,w
        return tx
    end
    return env
end
return M
