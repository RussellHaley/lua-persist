local codec=require("persist.codec")
local query=require("persist.query")
local DB={}
DB.__index=DB
require("persist.observe")(DB)
require("persist.journal")(DB)
local C=setmetatable({},{__index=query})
C.__index=C
local P={}
function P.save(...) return require("persist.record").save(...) end
function P.revert(...) return require("persist.record").revert(...) end
function P.isDirty(...) return require("persist.record").dirty(...) end

-- Resume once. A yielded body cannot strand the writer or keep a live handle.
local function atomic(fn,...)
    local co=coroutine.create(fn)
    local ok,value=coroutine.resume(co,...)
    if coroutine.status(co)~="dead" then
        coroutine.close(co)
        error("PERSIST.YIELD")
    end
    if not ok then error(value,0) end
    return value
end
function P.open(path,opts)
    opts=opts or {}
    local provider=opts.provider or (path and "file" or "memory")
    if opts.encryption~=nil or opts.compression~=nil then
        assert(provider=="tree","PERSIST.TRANSFORM_PROVIDER")
        if opts.encryption~=nil then
            assert(type(opts.encryption)=="table" and type(opts.encryption.keyFile)=="string"
                and opts.encryption.keyFile~="" and not opts.encryption.keyFile:find("%z"),
                "PERSIST.KEY_HANDLE")
        end
        if opts.compression~=nil then
            assert(({pack=true,prefix=true,lz4=true,zstd=true})[opts.compression],"PERSIST.COMPRESSION")
        end
    end
    if opts.maxBytes~=nil or opts.trimBytes~=nil or opts.mergeLeaves~=nil then
        assert(opts.mergeLeaves==nil or type(opts.mergeLeaves)=="boolean","PERSIST.MERGE_OPTION")
        assert(provider=="tree" or provider=="mapped","PERSIST.SPACE_PROVIDER")
        local unit=(opts.compression or opts.encryption) and (type(path)=="userdata" and 512 or 256) or 4096
        local cap=opts.maxBytes
        assert(cap==nil or (math.type(cap)=="integer" and cap>=5*unit and cap<=32768*unit
            and cap%unit==0),"PERSIST.SPACE_LIMIT")
        local threshold=opts.trimBytes
        assert(threshold==nil or (math.type(threshold)=="integer" and threshold>=0
            and threshold<=(cap or 32768*unit)),"PERSIST.SPACE_LIMIT")
    end
    local open
    if provider=="memory" then open=function() return require("persist.providers.memory").open() end
    elseif provider=="file" then
        assert(path,"PERSIST.PATH")
        open=require("persist.providers.memory").open
    elseif provider=="tree" or provider=="sqlite" or provider=="mapped" then
        open=require("persist.providers.native").open
    elseif provider=="lmdb" then open=require("persist.providers.lmdb").open
    else
        assert(type(provider)=="table" and provider.open,"PERSIST.PROVIDER")
        open=provider.open
    end
    local db=setmetatable({collections={},atomic=atomic},DB)
    assert(not opts.layout or opts.layout=="classic" or opts.layout=="binary","PERSIST.LAYOUT")
    db.binary=opts.layout=="binary"
    db.slots={}
    assert(opts.scope==nil or type(opts.scope)=="string","PERSIST.SCOPE")
    db.scope=opts.scope or ""
    db.provider=type(provider)=="string" and provider or "custom"
    db.format=db.binary and "LuaPersist/3" or "LuaPersist/2"
    db.journal=opts.journal==true
    db.compactJournal=opts.compactJournal==true
    assert(not db.compactJournal or db.journal,"PERSIST.JOURNAL_REQUIRED")
    assert(not db.journal or provider~="memory","PERSIST.VOLATILE_PROVIDER")
    db:_initEvents(opts)
    db.env=open(path,opts)
    local ok,revision=pcall(db._read,db,function(t)
        db.seek=type(t.seek)=="function" and (db.provider~="custom" or db.env.orderedSeek==true)
        db:_openJournal(t)
        local s=t:get("revision")
        if not s then
            assert(not t:cursor("",false)(),"PERSIST.FOREIGN_STORE")
            return 0
        end
        assert(t:get("format")==db.format,"PERSIST.FORMAT")
        local n=tonumber(s)
        assert(math.type(n)=="integer" and n>=0,"PERSIST.REVISION")
        return n
    end)
    if not ok then db.env:close() error(revision,0) end
    db.revision=revision
    return db
end

function DB:_read(fn,visitor)
    assert(not self.closed and not self.reading,"PERSIST.BUSY")
    local t=self.writer or self.env:begin(false)
    self.reading=true
    -- The main thread cannot suspend. Keep the coroutine boundary for
    -- application visitors and for execution from any yieldable caller.
    local ok,r
    if visitor or coroutine.isyieldable() then ok,r=pcall(atomic,fn,t)
    else ok,r=pcall(fn,t) end
    self.reading=false
    if not self.writer then t:abort() end
    if not ok then error(r,0) end
    return r
end

function DB:collection(name,opts)
    assert(type(name)=="string" and name~="" and not self.closed)
    if self.collections[name] and not opts then return self.collections[name] end
    assert(not self.writer and not self.dispatching and not self.reading,"PERSIST.BUSY")
    opts=opts or {}
    local indexes,compounds={},nil
    if opts.indexes then
        local n=0
        for i in pairs(opts.indexes) do
            assert(math.type(i)=="integer" and i>0,"PERSIST.INDEX")
            n=n+1
        end
        for i=1,n do assert(opts.indexes[i]~=nil,"PERSIST.INDEX") end
    end
    for _,field in ipairs(opts.indexes or {}) do
        if type(field)=="table" then
            assert(self.seek,"PERSIST.PLAN")
            compounds=require("persist.ranges").indexes(opts,self.binary)
            break
        end
        assert(type(field)=="string" and field~="id","PERSIST.INDEX")
        indexes[field]=true
    end
    if compounds then
        for _,field in ipairs(opts.indexes) do
            if type(field)=="string" then indexes[field]=true end
        end
    end
    local cfg
    if self.binary then
        cfg=require("persist.packed").configure(self,name,opts,indexes,compounds)
    else
        assert(opts.cover==nil and not (opts.fields or opts.codec or opts.slot),"PERSIST.LAYOUT")
        local tag=codec.key(name)
        local schema=codec.encode(compounds and {indexes=indexes,compoundV1=compounds} or indexes)
        local existing=self:_read(function(t) return t:get("s"..tag) end)
        if existing then assert(schema==existing,"PERSIST.SCHEMA") end
        cfg={tag=tag,schema=schema,key=codec.key,encode=codec.encode,decode=codec.decode}
    end
    local cached=self.collections[name]
    if cached then
        assert(cached.schema==cfg.schema and cached.tag==cfg.tag,"PERSIST.SCHEMA")
        return cached
    end
    if cfg.slot then self.slots[cfg.slot]=name end
    local c=setmetatable(cfg,C)
    c.db,c.name,c.indexes,c.compounds=self,name,indexes,compounds
    c.prefix,c.indexPrefix="r"..c.tag,"x"..c.tag
    if compounds then
        for i,spec in ipairs(compounds) do
            if spec.compact then
                spec.prefix="z"..c.tag..string.char(i)
                spec.squeeze=require("persist.ranges").squeeze
            else spec.prefix="y"..c.tag..codec.key(spec.name) end
        end
    end
    if c.read and not c.cover and not compounds then
        local field=next(indexes)
        if not field or not next(indexes,field) then
            c.direct=true
            c.directField=field
        end
    end
    self.collections[name]=c
    return c
end

local function key(c,id)
    assert(type(id)=="number" or type(id)=="string","PERSIST.ID")
    return c.prefix..c.key(id)
end
local function indexKeys(c,row)
    local keys={}
    for field in pairs(c.indexes) do
        keys[#keys+1]=c.indexPrefix..(c.indexTags and c.indexTags[field] or codec.key(field))..c.key(row[field])..c.key(row.id)
    end
    if c.compounds then
        for _,spec in ipairs(c.compounds) do
            local k=spec.prefix
            for _,f in ipairs(spec.fields) do
                local v=c.key(row[f])
                k=k..(spec.squeeze and spec.squeeze(v) or v)
            end
            k=k..c.key(row.id)
            assert(#k<=256,"PERSIST.KEY_LIMIT")
            keys[#keys+1]=k
        end
    end
    return keys
end
function C:_row(id)
    return self.db:_read(function(t)
        local raw=t:get(key(self,id))
        if raw then return self.decode(raw,id) end
    end)
end
function C:get(id)
    if self.read then
        return self.db:_read(function(t)
            local raw=t:get(key(self,id))
            if raw then return (self.read(raw,id)) end
        end)
    end
    local row=self:_row(id)
    if row then return row.data end
end
function DB:capabilities()
    return {version=1,provider=self.provider,seek=self.seek,reverse=self.seek,
        compound=self.seek,layout=self.format,
        layouts=self.provider=="custom" and {self.format} or {"LuaPersist/2","LuaPersist/3"},
        pageProjection=self.seek and "portable" or false,projection=self.env.window and "native" or "portable",
        statistics=self.seek,space=self.env.space~=nil,maintenance=self.env.compactStep~=nil}
end
function C:getMany(ids)
    local n=require("persist.ranges").array(ids,0,256,"PERSIST.BATCH")
    return self.db:_read(function(t)
        local results={}
        for i=1,n do
            local id=ids[i]
            local raw=t:get(key(self,id))
            results[i]={id=id,found=raw~=nil,value=raw and self.decode(raw,id).data}
        end
        return results
    end)
end
function C:getWithRevision(id)
    local row=self:_row(id)
    if row then return row.data,row.rev end
end
function C:updateIf(id,patch,revision)
    assert(math.type(revision)=="integer" and revision>0,"PERSIST.CONFLICT")
    local row=assert(self:get(id),"PERSIST.CONFLICT")
    for k,v in pairs(patch) do row[k]=v end
    return self:_stage(id,row,"update",revision)
end
function C:deleteIf(id,revision)
    assert(math.type(revision)=="integer" and revision>0,"PERSIST.CONFLICT")
    return self:_stage(id,nil,"delete",revision)
end
function C:edit(id)
    assert(not self.db.writer,"PERSIST.EDIT_SCOPE")
    return require("persist.record").wrap(self,assert(self:_row(id),"PERSIST.MISSING"))
end

-- Compact records have only scalar fields. Distinguish float input from
-- integral storage even when Lua would compare the two as equal.
local function equal(c,a,b)
    if not c.flat then return codec.encode(a)==codec.encode(b) end
    if getmetatable(b) then return false end
    for k,v in pairs(b) do
        if v~=a[k] or (type(v)=="number" and math.type(v)~="integer") then return false end
    end
    for k in pairs(a) do if b[k]==nil then return false end end
    return true
end

-- Stage changes directly in the provider transaction for read-your-writes.
-- Keep the first before-image for rollback-free change coalescing.
local function stage(self,id,data,mode,expected,scratch)
    local db=self.db
    assert(not db.reading,"PERSIST.READ_ONLY")
    if not db.writer then
        assert(not db.dispatching,"PERSIST.READ_ONLY")
        return db:transaction(function() return self:_stage(id,data,mode,expected) end)
    end
    assert(not db.activeRule or db.activeRule.writes[self.name],"PERSIST.WRITE_SCOPE")
    local t=db.writer
    local k=key(self,id)
    local raw=t:get(k)
    local old=raw and self.decode(raw,id)
    if expected then assert(old and old.rev==expected,"PERSIST.CONFLICT") end
    if mode=="insert" then assert(not old,"PERSIST.DUPLICATE")
    else assert(old,"PERSIST.MISSING") end
    if data then
        assert(data.id==id,"PERSIST.IMMUTABLE_ID")
        if old and equal(self,old.data,data) then return old.rev end
    end
    local pending=db.pending[k]
    if not pending then
        assert(db.pendingCount<db.maxChanges,"PERSIST.CHANGE_LIMIT")
        db.pendingCount=db.pendingCount+1
        pending={name=self.name,id=id,before=old}
        db.pending[k]=pending
    end
    local before=pending.before
    local same=before and before~=old and data and equal(self,before.data,data)
    local rev=same and before.rev or db.revision+1
    local nextRow=data and (scratch and scratch.row or {data=data,rev=rev})
    if scratch then nextRow.data,nextRow.rev=data,rev end
    -- A new integer row with at most one integer index needs no temporary
    -- Lua payload or secondary key. Preserve the normal path on reversion.
    if mode=="insert" and not before and self.direct and t.stage and math.type(id)=="integer" then
        local field=self.directField
        if not field or math.type(data[field])=="integer" then
            if not db.bound then db.bound={} end
            if not db.bound[self] then
                if not t:get("s"..self.tag) then
                    t:put("s"..self.tag,self.schema)
                    t:put("n"..self.tag,self.name)
                    t:put("N"..self.name,self.tag)
                end
                db.bound[self]=true
            end
            t:stage(self.encode,nextRow,k,self.indexTags[field],data[field])
            pending.after=true
            return nextRow.rev
        end
    end
    local encoded=nextRow and self.encode(nextRow)
    local indexes=data and (not scratch or self.compounds) and indexKeys(self,data)
    if old then
        for i,ik in ipairs(indexKeys(self,old.data)) do
            if indexes and ik==indexes[i] then
                local cover=self.coverTags and ik:sub(1,1)=="x" and self.coverTags[ik:sub(4,4)]
                if not cover or not cover.changed(old.data,data) then
                    indexes[i]=false
                end
            else t:del(ik) end
        end
    end
    if data then
        if not old and not (scratch and scratch.bound) and not t:get("s"..self.tag) then
            t:put("s"..self.tag,self.schema)
            t:put("n"..self.tag,self.name)
            if self.binary then t:put("N"..self.name,self.tag) end
        end
        t:put(k,encoded)
        if scratch and not self.compounds then
            scratch.bound=true
            local ref=self.binary and k:sub(4) or k
            for field in pairs(self.indexes) do
                local tag=self.indexTags and self.indexTags[field] or codec.key(field)
                local ik=self.indexPrefix..tag..self.key(data[field])..(self.binary and ref or self.key(id))
                local cover=self.cover and self.cover[field]
                t:put(ik,cover and cover.value(data,ref) or ref)
            end
        else
            for _,ik in ipairs(indexes) do
                if ik then
                    local cover=self.coverTags and ik:sub(1,1)=="x" and self.coverTags[ik:sub(4,4)]
                    local ref=self.binary and k:sub(4) or k
                    if ik:byte()==122 and type(id)=="number" then ref="" end
                    t:put(ik,cover and cover.value(data,ref) or ref)
                end
            end
        end
    else t:del(k) end
    -- Notification planning only needs the final presence bit. The provider
    -- has already copied the value. Never hold an application-owned table.
    pending.after=nextRow~=nil
    if same or (not data and not before) then db.pending[k]=nil db.pendingCount=db.pendingCount-1 end
    return nextRow and nextRow.rev or true
end
-- A caught write failure must not let a partially staged transaction commit.
function C:_stage(...)
    local ok,r=pcall(stage,self,...)
    if not ok then
        if self.db.writer then self.db.failed=true end
        error(r,0)
    end
    return r
end
function C:insert(data) return self:_stage(data.id,data,"insert") end

-- Borrow a cleared row for one callback at a time. The storage provider
-- copies each value before the next iteration. The whole batch is atomic.
local function bulk(c,n,fill)
    local db=c.db
    assert(math.type(n)=="integer" and n>=0 and n<=db.maxChanges,"PERSIST.CHANGE_LIMIT")
    assert(type(fill)=="function","PERSIST.FILL")
    local row,scratch={},{row={}}
    for i=1,n do
        for k in pairs(row) do row[k]=nil end
        fill(i,row)
        assert(not getmetatable(row),"PERSIST.TREE")
        stage(c,row.id,row,"insert",nil,scratch)
    end
    return n
end
function C:insertMany(n,fill)
    local db=self.db
    if not db.writer then return db:transaction(function() return bulk(self,n,fill) end) end
    local ok,result=pcall(bulk,self,n,fill)
    if not ok then db.failed=true error(result,0) end
    return result
end
function C:update(id,patch)
    local row=assert(self:get(id),"PERSIST.MISSING")
    for k,v in pairs(patch) do row[k]=v end
    return self:_stage(id,row,"update")
end
function C:delete(id) return self:_stage(id,nil,"delete") end
function C:_save(data,rev)
    assert(not self.db.writer,"PERSIST.EDIT_SCOPE")
    return self:_stage(data.id,data,"update",rev)
end

function DB:_write(fn,job)
    assert(not self.closed and not self.writer and not self.reading,"PERSIST.BUSY")
    assert(not self.dispatching or job,"PERSIST.READ_ONLY")
    assert(not self.blocked,"PERSIST.RECOVERY_REQUIRED")
    assert(self.revision<2147483647,"PERSIST.REVISION_LIMIT")
    local t=self.env:begin(true)
    self.pendingCount=0
    self.writer,self.pending,self.activeRule=t,{},job and job.rule
    local ok,result,batch=pcall(function()
        local scope=setmetatable({},{__index=function(_,name)
            assert(self.writer==t,"PERSIST.EXPIRED")
            return assert(self.collections[name],"PERSIST.COLLECTION")
        end})
        local value=atomic(fn,scope)
        assert(not self.failed,"PERSIST.ABORTED")
        if not next(self.pending) and not (job and self.journal) then t:abort() return value end
        local events=self:_reserve(self.pending,job)
        self:_journalBatch(t,events,job)
        if self.revision==0 then t:put("format",self.format) end
        t:put("revision",tostring(self.revision+1))
        t:commit()
        return value,events
    end)
    self.bound=nil
    self.writer,self.pending,self.activeRule,self.failed=nil,nil,nil,nil
    if not ok then t:abort() error(result,0) end
    if batch then
        self.revision=self.revision+1
        self:_publish(batch)
    end
    return result
end
function DB:transaction(fn) return self:_write(fn) end
-- Called by the owner's idle scheduler. True means this pass is complete.
function DB:compactStep(budget)
    assert(not self.closed and not self.writer and not self.reading and not self.dispatching,"PERSIST.BUSY")
    assert(self.env.compactStep,"PERSIST.SPACE_PROVIDER")
    assert(budget==nil or (math.type(budget)=="integer" and budget>=1 and budget<=32),"PERSIST.COMPACT_BUDGET")
    return self.env:compactStep(budget)
end
function DB:space()
    assert(not self.closed and not self.writer and not self.reading,"PERSIST.BUSY")
    assert(self.env.space,"PERSIST.SPACE_PROVIDER")
    return self.env:space()
end
function DB:close()
    assert(not self.writer and not self.dispatching and not self.reading,"PERSIST.BUSY")
    assert(self.journal or #self.queue==0,"PERSIST.PENDING")
    self:_shutdown()
    self.env:close()
    self.closed=true
end
P.open_or_new=P.open
local function bridge(self,...)
    require("persist.compat")(P,DB)
    return DB.open_or_new_db(self,...)
end
DB.open_or_new_db,DB.open_database=bridge,bridge
function DB:list_dbs()
    require("persist.compat")(P,DB)
    return DB.list_dbs(self)
end
return P
