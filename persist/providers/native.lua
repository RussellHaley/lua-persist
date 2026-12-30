local native=require("lp_native")
local M={clock=native.clock}
function M.open(path,opts)
    if opts.compression or opts.encryption then
        assert(native.frames==1,"PERSIST.TRANSFORM_UNAVAILABLE")
    end
    if opts.largeVolume then assert(native.largeVolume,"PERSIST.TRANSFORM_UNAVAILABLE") end
    if opts.provider~="sqlite" and native.internalCacheLimit then
        assert(not opts.cachePages or opts.cachePages<=native.internalCacheLimit,"PERSIST.CACHE_LIMIT")
    end
    local mode,compression=opts.provider,opts.compression
    local key=opts.encryption and (opts.encryption.keyRef or opts.encryption.keyFile)
    local cap,trim,merge,wide,legacy=opts.maxBytes,opts.trimBytes,opts.mergeLeaves,opts.largeVolume,opts.legacySource
    local dirty,base,cache=opts.dirtyPages,opts.memory and (opts.memory.base or 0)//4096 or 0,opts.cachePages
    local function openHandle()
        local handle=native.open(path,mode,compression,key,cap,trim,merge,wide,legacy)
        if dirty~=nil then
            local ok,err=pcall(handle.dirtyLimit,handle,dirty,base)
            if not ok then handle:close() error(err,0) end
        end
        if cache then
            if not handle.cacheLimit then handle:close() error("PERSIST.CACHE_PROVIDER") end
            handle:cacheLimit(cache)
        end
        return handle
    end
    local h=openHandle()
    local guarded=opts.encryption and opts.encryption.keyRef
    local active
    local env={compact=native.compact,compactFloat=native.compactFloat,
        largeWindows=native.largeWindows,indexRoutes=native.indexRoutes}
    if guarded then
        function env:checkKey() h:authorize() end
    end
    if opts.provider~="sqlite" and h.window then
        function env:window(...) if guarded then h:authorize() end return h:window(...) end
        if native.lookup then
            function env:lookup(prefix,read,projection,packed,covered)
                if guarded then h:authorize() end
                return h:window(prefix,false,1,read,projection,packed,covered,true)
            end
        end
    end
    if opts.provider~="sqlite" then
        if h.compoundWindow then
            function env:compoundWindow(...) if guarded then h:authorize() end return h:compoundWindow(...) end
            env.indexOnlyWindow=native.indexOnlyWindow
        end
        if h.getMany then
            function env:getMany(...) if guarded then h:authorize() end return h:getMany(...) end
        end
        if h.limits then function env:limits() return h:limits() end end
        if h.cause then function env:lastCause() return h:cause() end end
        if not opts.legacySource then
            if h.syncAndClose then
                function env:syncAndClose()
                    assert(not active,"PERSIST.BUSY")
                    return h:syncAndClose()
                end
            end
            function env:compactStep(budget) return h:compactStep(budget) end
        end
        if h.cacheLimit then
            function env:cacheLimit(pages,purge)
                h:cacheLimit(pages,purge)
                cache=pages
            end
        end
        function env:space() return h:space() end
        if h.indexLimit then
            function env:indexLimit(bytes) h:indexLimit(bytes,trim or 0) end
            if h.indexFree then function env:indexFree() return h:indexFree() end end
            -- A maintenance workspace can borrow the one native RAM32 pool.
            -- Lua collection codecs survive while the native owner is closed.
            function env:indexYield(fn)
                assert(h and not active,"PERSIST.BUSY")
                local closed=h:syncAndClose()
                h=nil
                if not closed then error("PERSIST.CLOSE",0) end
                local ok,result=pcall(fn)
                local reopened,handle=pcall(openHandle)
                if not reopened then error(handle,0) end
                h=handle
                if not ok then error(result,0) end
                return result
            end
            function env:indexHandleOpen() return h~=nil end
        end
    end
    function env:metrics() return h:metrics() end
    function env:close() assert(not active) if h then h:close() end end
    -- One method set per open handle. Never recycle an expired transaction.
    local methods={}
    local mt={__index=methods}
    local write
    if native.staging and opts.provider~="sqlite" then
        env.compoundStage=native.compoundStage
        function methods:flushKeys()
            assert(active==self and write)
            h:flushKeys()
        end
        function methods:stage(encode,row,k,tag,value,second)
            assert(active==self and write)
            encode(row,h,k,tag,value,second)
        end
    end
    if not guarded and opts.provider~="sqlite" and h.nextFlag then
        function methods:nextFlag(prefix,after,skip,count)
            assert(active==self and not write,"PERSIST.EXPIRED")
            return h:nextFlag(prefix,after,skip,count)
        end
    end
    if opts.provider~="sqlite" and h.updates then
        function methods:updates(...)
            assert(active==self and write,"PERSIST.EXPIRED")
            return h:updates(...)
        end
    end
    if opts.provider~="sqlite" and h.pressure then
        function methods:pressure()
            assert(active==self and write,"PERSIST.EXPIRED")
            return h:pressure()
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
