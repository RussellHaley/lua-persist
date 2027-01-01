local function checkCache(n)
    assert(math.type(n)=="integer" and n>=16 and n<=2048 and n%16==0,"PERSIST.CACHE_LIMIT")
end
local codec=require("persist.codec")
local DB={}
DB.__index=DB
require("persist.observe")(DB)
-- Always check the durable marker, even for a non-journal connection.
-- Only an enabled journal needs to load rule and recovery code.
function DB:_openJournal(t)
    self.manifest=t:get("J")
    if self.manifest then
        assert(self.journal,"PERSIST.JOURNAL_REQUIRED")
        self.blocked,self.journalOpening=true,true
    end
end
function DB:resumeReactions()
    -- A saved method reference can outlive the first journal open.
    assert(self.journal and DB._journalBatch,"PERSIST.JOURNAL_STATE")
    return DB.resumeReactions(self)
end
local C={}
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
function P.tryOpen(path,opts)
    local ok,v=pcall(P.open,path,opts)
    if ok then return true,v end
    return false,require("persist.failure").describe(v,{phase="open",certainty="none"})
end
function DB:attempt(fn) return require("persist.failure").attempt(self,fn) end
local function privateCollections(opts)
    local key=opts.encryption
    local gate=opts.policy
    assert(opts.provider=="tree" and type(key)=="table" and type(key.keyRef)=="userdata"
        and key.keyFile==nil and type(gate)=="table" and type(gate.valid)=="function"
        and type(gate.authority)=="function" and type(gate.authorize)=="function"
        and opts.legacySource==nil and not opts.journal and not opts.compactJournal
        and opts.acceleration==nil,"PERSIST.SECURITY_UNAVAILABLE")
    local ok,collections=pcall(codec.copy,opts.privateCollections)
    assert(ok and type(collections)=="table" and next(collections),"PERSIST.SECURITY_PROFILE")
    local names=codec.names
    local function fieldSet(fields)
        local set={}
        for _,field in ipairs(fields) do set[field]=true end
        return set
    end
    for name,config in pairs(collections) do
        assert(type(name)=="string" and #name>0 and type(config)=="table"
            and type(config.schema)=="table","PERSIST.SECURITY_PROFILE")
        for option in pairs(config) do
            assert(option=="schema" or option=="fields" or option=="order" or option=="writes",
                "PERSIST.SECURITY_PROFILE")
        end
        config.fields=names(config.fields,1,"PERSIST.SECURITY_PROFILE")
        if config.order~=nil then
            local visible=fieldSet(config.fields)
            local indexes={id=true}
            assert(config.schema.indexes==nil or type(config.schema.indexes)=="table",
                "PERSIST.SECURITY_PROFILE")
            for _,index in ipairs(config.schema.indexes or {}) do
                if type(index)=="string" then indexes[index]=true end
            end
            local order=names(config.order,1,"PERSIST.SECURITY_PROFILE")
            for _,field in ipairs(order) do
                assert(visible[field] and indexes[field],"PERSIST.SECURITY_PROFILE")
            end
            config.order=fieldSet(order)
        end
        if config.writes~=nil then
            assert(type(config.writes)=="table" and next(config.writes),"PERSIST.SECURITY_PROFILE")
            for operation,fields in pairs(config.writes) do
                if operation=="delete" then
                    assert(fields==true,"PERSIST.SECURITY_PROFILE")
                else
                    assert(operation=="insert" or operation=="update","PERSIST.SECURITY_PROFILE")
                    local approved=fieldSet(names(fields,1,"PERSIST.SECURITY_PROFILE"))
                    assert(not approved.id,"PERSIST.SECURITY_PROFILE")
                    config.writes[operation]=approved
                end
            end
        end
    end
    return collections
end
function P.open(path,opts)
    opts=opts or {}
    local profile=opts.security
    assert(profile==nil or profile=="standard" or profile=="private" or profile=="sensitive" or profile=="secret",
        "PERSIST.SECURITY_PROFILE")
    if opts.tuner~=nil then
        assert((profile==nil or profile=="standard") and opts.policy==nil and not opts.legacySource
            and type(opts.provider)~="table" and require("persist.tuner")._valid(opts.tuner),"PERSIST.TUNER")
    end
    if profile=="secret" then return require("persist.secret").open(path,opts,atomic) end
    local private=(profile=="private" or profile=="sensitive") and privateCollections(opts) or nil
    local sensitiveGC
    if profile=="sensitive" then
        local loaded,native=pcall(require,"lp_native")
        assert(loaded and type(native)=="table" and type(native.sensitiveGC)=="function",
            "PERSIST.SECURITY_UNAVAILABLE")
        sensitiveGC=native.sensitiveGC()
        assert(sensitiveGC=="incremental" or sensitiveGC=="generational","PERSIST.SECURITY_UNAVAILABLE")
        assert(opts.gc==nil or opts.gc==sensitiveGC,"PERSIST.SECURITY_PROFILE")
    end
    if opts.legacySource~=nil then
        assert(opts.legacySource==true and opts.encryption and opts.largeVolume==nil and not opts.trimBytes
            and not opts.mergeLeaves and not opts.policy and not opts.journal,"PERSIST.MIGRATION")
    end
    if opts.encryption and not opts.legacySource then
        assert(opts.largeVolume==nil or opts.largeVolume==true,"PERSIST.MIGRATION")
        local copy={}
        for k,v in pairs(opts) do copy[k]=v end
        copy.largeVolume=true
        opts=copy
    end
    local provider=opts.provider or (path and "file" or "memory")
    assert(opts.mapBytes==nil or provider=="lmdb" or type(provider)=="table","PERSIST.MAP_LIMIT")
    if opts.largeVolume~=nil then
        assert(type(opts.largeVolume)=="boolean","PERSIST.SPACE_LIMIT")
        assert(not opts.largeVolume or (provider=="tree" and opts.encryption),"PERSIST.KEY_HANDLE")
    end
    if opts.encryption~=nil or opts.compression~=nil then
        assert(provider=="tree","PERSIST.TRANSFORM_PROVIDER")
        if opts.encryption~=nil then
            local e=opts.encryption
            assert(type(e)=="table" and ((type(e.keyRef)=="userdata" and e.keyFile==nil)
                or (e.keyRef==nil and type(e.keyFile)=="string" and e.keyFile~=""
                and not e.keyFile:find("%z"))),"PERSIST.KEY_HANDLE")
        end
        if opts.compression~=nil then
            assert(({pack=true,prefix=true,lz4=true,zstd=true})[opts.compression],"PERSIST.COMPRESSION")
        end
    end
    if opts.memory~=nil then
        local m=opts.memory
        assert(type(m)=="table" and not opts.dirtyPages and not opts.policy and
            (provider=="tree" or provider=="mapped"),"PERSIST.MEMORY_POLICY")
        for k in pairs(m) do assert(k=="base" or k=="max","PERSIST.MEMORY_POLICY") end
        local base,maximum=m.base or 0,m.max
        assert(math.type(base)=="integer" and base>=0 and base%4096==0 and
            math.type(maximum)=="integer" and maximum>=65536 and maximum%4096==0
            and base<=maximum,"PERSIST.MEMORY_POLICY")
        local copy={}
        for k,v in pairs(opts) do copy[k]=v end
        copy.dirtyPages=maximum//4096
        opts=copy
    end
    if opts.dirtyPages~=nil then
        assert((provider=="tree" or provider=="mapped") and not opts.policy
            and math.type(opts.dirtyPages)=="integer" and (opts.dirtyPages==0 or opts.dirtyPages>=16),
            "PERSIST.DIRTY_LIMIT")
    end
    if opts.cachePages~=nil then
        assert(provider=="tree" or provider=="mapped","PERSIST.CACHE_PROVIDER")
        checkCache(opts.cachePages)
    end
    if opts.maxBytes~=nil or opts.trimBytes~=nil or opts.mergeLeaves~=nil then
        assert(opts.mergeLeaves==nil or type(opts.mergeLeaves)=="boolean","PERSIST.MERGE_OPTION")
        assert(provider=="tree" or provider=="mapped","PERSIST.SPACE_PROVIDER")
        local unit=opts.largeVolume and 512 or (opts.compression or opts.encryption) and (type(path)=="userdata" and 512 or 256) or 4096
        local ceiling=opts.largeVolume and 3221225472.0 or 32768*unit
        local cap=opts.maxBytes
        assert(cap==nil or (type(cap)=="number" and (opts.largeVolume or math.type(cap)=="integer") and cap>=(opts.largeVolume and 80 or 5)*unit and cap<=ceiling
            and cap%unit==0),"PERSIST.SPACE_LIMIT")
        local threshold=opts.trimBytes
        assert(threshold==nil or (math.type(threshold)=="integer" and threshold>=0
            and threshold<=(cap or ceiling)),"PERSIST.SPACE_LIMIT")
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
    -- A point-only restricted session never dispatches a query. Keep its
    -- trusted Lua arena available for policy checks and record decoding.
    if not getmetatable(C) then
        local queries=not private
        if private then
            for _,config in pairs(private) do
                if config.order then queries=true; break end
            end
        end
        if queries then setmetatable(C,{__index=require("persist.query")}) end
    end
    local db=setmetatable({collections={},atomic=atomic},DB)
    assert(not opts.layout or opts.layout=="classic" or opts.layout=="binary","PERSIST.LAYOUT")
    db.legacySource=opts.legacySource
    db.tuner=opts.tuner
    db.privateCollections=private
    db.sensitiveGC=sensitiveGC
    db.reconcileRequired=false
    db.binary=opts.layout=="binary"
    db.slots={}
    assert(opts.scope==nil or type(opts.scope)=="string","PERSIST.SCOPE")
    db.scope=opts.scope or ""
    db.provider=type(provider)=="string" and provider or "custom"
    db.indexEncrypted=opts.encryption~=nil
    db.format=db.binary and "LuaPersist/3" or "LuaPersist/2"
    db.journal=opts.journal==true
    db.compactJournal=opts.compactJournal==true
    assert(not db.compactJournal or db.journal,"PERSIST.JOURNAL_REQUIRED")
    assert(not db.journal or provider~="memory","PERSIST.VOLATILE_PROVIDER")
    if opts.policy~=nil then
        local g=opts.policy
        assert(type(g)=="table" and type(g.authority)=="function" and type(g.authorize)=="function"
            and (g.valid==nil or type(g.valid)=="function"),"PERSIST.DENIED")
        assert(not db.journal and opts.acceleration==nil,"PERSIST.PLAN")
    end
    if db.journal and not DB._journalBatch then require("persist.journal")(DB) end
    db:_initEvents(opts)
    db.env=open(path,opts)
    if private and (not db.env.checkKey or not db.env.syncAndClose) then
        db.env:close()
        error("PERSIST.SECURITY_UNAVAILABLE")
    end
    local ok,revision=pcall(db._read,db,function(t)
        if opts.policy then
            assert(db.env.authorize==nil,"PERSIST.PLAN")
            db.guard=opts.policy
            db.rowPolicy=true
            local active,epoch=pcall(db.guard.authority,db.guard)
            assert(active and type(epoch)=="string" and #epoch>0,"PERSIST.DENIED")
            db.authority=epoch
            db.policy=require("persist.policy")
        elseif db.provider=="custom" and db.env.authorize~=nil then
            assert(type(db.env.authorize)=="function" and type(db.env.authority)=="function","PERSIST.DENIED")
            db.guard=db.env
            db.rowPolicy=db.env.rowPolicy==true
            db.authority=db.guard:authority()
            assert(type(db.authority)=="string" and #db.authority>0,"PERSIST.DENIED")
            db.policy=require("persist.policy")
        end
        db.seek=type(t.seek)=="function" and (db.provider~="custom" or db.policy~=nil)
        db:_openJournal(t)
        local s=t:get("revision")
        if not s then
            assert(not t:cursor("",false)(),"PERSIST.FOREIGN_STORE")
            return 0
        end
        local format=t:get("format")
        assert(format==db.format or format==db.format.."+index1" or format==db.format.."+index2","PERSIST.FORMAT")
        if format~=db.format then
            db.indexCatalog=true
            db.indexRebuilding=t:get("!index-rebuild")~=nil or t:get("!index-workspace")~=nil
        end
        local n=tonumber(s)
        assert(math.type(n)=="integer" and n>=0,"PERSIST.REVISION")
        return n
    end)
    if not ok then db.env:close() error(revision,0) end
    db.revision=revision
    if opts.policy then return require("persist.access").connection(db) end
    return db
end

function DB:_read(fn,visitor,...)
    assert(not self.closed and not self.reading,"PERSIST.BUSY")
    local t=self.writer or self.env:begin(false)
    self.reading=true
    -- The main thread cannot suspend. Keep the coroutine boundary for
    -- application visitors and for execution from any yieldable caller.
    local ok,r
    if visitor or coroutine.isyieldable() then ok,r=pcall(atomic,fn,t,...)
    else ok,r=pcall(fn,t,...) end
    self.reading=false
    if not self.writer then t:abort() end
    if not ok then error(r,0) end
    if self.policy and self.revision then self.policy.live(self,"read") end
    return r
end

local function configureCollection(db,name,opts)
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
            assert(db.seek,"PERSIST.PLAN")
            compounds=require("persist.query.planner").indexes(opts,db.binary)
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
    local counts
    if opts.counts~=nil then
        assert(db.provider~="custom","PERSIST.PLAN")
        counts=require("persist.counts").configure(opts)
    end
    local cfg
    if db.binary then
        cfg=require("persist.packed").configure(db,name,opts,indexes,compounds,counts)
    else
        assert(opts.cover==nil and not (opts.fields or opts.codec or opts.slot),"PERSIST.LAYOUT")
        local tag=codec.key(name)
        local schema=codec.encode((counts or compounds) and {indexes=indexes,compoundV1=compounds,countsV1=counts} or indexes)
        cfg={tag=tag,schema=schema,key=codec.key,encode=codec.encode,decode=codec.decode}
    end
    local c=setmetatable(cfg,C)
    c.db,c.name,c.indexes,c.compounds=db,name,indexes,compounds
    if db.tuner and opts.fields and #opts.fields>0 then
        c.tunerFields={}
        for _,def in ipairs(opts.fields) do
            if not def[3] and def[2]~="float" then c.tunerFields[def[1]]=true end
        end
    end
    if counts then require("persist.counts").bind(c,counts) end
    c.prefix,c.indexPrefix="r"..c.tag,"x"..c.tag
    if compounds then
        for i,spec in ipairs(compounds) do
            if spec.compact then
                spec.prefix="z"..c.tag..string.char(i)
                spec.squeeze=require("persist.query.planner").squeeze
            else spec.prefix="y"..c.tag..codec.key(spec.name) end
            spec.originalPrefix=spec.prefix
        end
    end
    if db.policy then db.policy.indexes(c,"declare") end
    if not db.policy and c.read and not c.cover and db.env.compoundStage and
        compounds and #compounds==1 and compounds[1].compact and
        #compounds[1].fields==2 and not next(indexes) then
        c.directPair=compounds[1]
    end
    if not db.policy and c.read and not c.cover and not compounds then
        local field=next(indexes)
        if not field or not next(indexes,field) then
            c.direct=true
            c.directField=field
        end
    end
    return c
end

function DB:_configureIndexCollection(name,options)
    return configureCollection(self,name,options)
end

local function catalogTag(db,t,name)
    if db.binary then
        local tag=t:get("N"..name)
        assert(not tag or #tag==2,"PERSIST.SCHEMA")
        return tag
    end
    return codec.key(name)
end

local function catalogSchema(db,t,name)
    local tag=catalogTag(db,t,name)
    if not tag then return end
    local raw=t:get("s"..tag)
    local storedName=t:get("n"..tag)
    if raw or storedName or db.binary then
        assert(raw and storedName==name,"PERSIST.SCHEMA")
        return tag,raw
    end
end

local function bindCollection(db,c)
    if db.indexCatalog then c:_loadIndexRoutes() end
    db.collections[c.name]=c
    if c.slot then db.slots[c.slot]=c.name end
    return c
end

local function checkCollectionName(db,name)
    assert(not db.closed,"PERSIST.BUSY")
    assert(type(name)=="string" and name~="","PERSIST.COLLECTION")
end

function DB:collection(name,...)
    assert(select("#",...)==0,"PERSIST.COLLECTION_OPTIONS")
    checkCollectionName(self,name)
    local cached=self.collections[name]
    if cached then return cached end
    return require("persist.catalog").lookup(self,name,catalogSchema,configureCollection,bindCollection)
end

-- Archived workloads keep first-write catalog timing. This internal helper
-- is never exposed by a restricted owner.
function DB:_declareLegacy(name,opts)
    checkCollectionName(self,name)
    if self.collections[name] and not opts then return self.collections[name] end
    assert(not self.writer and not self.dispatching and not self.reading,"PERSIST.BUSY")
    local c=configureCollection(self,name,opts or {})
    self:_read(function(t)
        local tag,raw=catalogSchema(self,t,name)
        if tag then
            assert(tag==c.tag,"PERSIST.SLOT")
            assert(raw==c.schema,"PERSIST.SCHEMA")
        end
        assert(not t:get("s"..c.tag) or raw,"PERSIST.SCHEMA")
    end)
    local old=self.collections[name]
    if old then
        assert(old.tag==c.tag and old.schema==c.schema,"PERSIST.SCHEMA")
        return old
    end
    return bindCollection(self,c)
end

function DB:_privateCollection(name)
    local config=assert(self.privateCollections and self.privateCollections[name],"PERSIST.DENIED")
    local cached=self.collections[name]
    if cached then return cached end
    -- The trusted declaration is copied at open. Verify the persisted bytes
    -- once, then reuse the compiled handle. Grants are checked on every use.
    local c=configureCollection(self,name,config.schema)
    self:_read(function(t)
        local tag,raw=catalogSchema(self,t,name)
        assert(tag,"PERSIST.DENIED")
        assert(tag==c.tag and raw==c.schema,"PERSIST.SCHEMA")
    end)
    return bindCollection(self,c)
end

function DB:create(name,opts)
    checkCollectionName(self,name)
    assert(not self.policy and not self.privateCollections and not self.sensitiveGC
        and not self.legacySource,"PERSIST.DENIED")
    return require("persist.catalog").create(self,name,opts,catalogSchema,configureCollection,bindCollection)
end

local packPrimary=string.pack
local function key(c,id)
    if c.binary and math.type(id)=="integer" and id>=-2147483647-1 and id<=2147483647 then
        return packPrimary(">c3Bi4",c.prefix,105,id~(-2147483647-1))
    end
    assert(type(id)=="number" or type(id)=="string","PERSIST.ID")
    return c.prefix..c.key(id)
end
function C:_originalIndex(field)
    return self.indexPrefix..(self.indexTags and self.indexTags[field] or codec.key(field))
end
function C:_secondary(field)
    return self.indexRoutes and self.indexRoutes[field] or self:_originalIndex(field)
end
function C:_routeIndex(field,spec,prefix)
    if spec then spec.prefix=prefix
    else
        self.indexRoutes=self.indexRoutes or {}
        local previous=self:_secondary(field)
        self.indexRoutes[field]=prefix
        if self.cover then
            if not self.coverRoutes then
                self.coverRoutes={}
                for name,cover in pairs(self.cover) do
                    local route=name==field and previous or self:_secondary(name)
                    self.coverRoutes[route]=cover
                end
            end
            if self.cover[field] then
                self.coverRoutes[previous]=nil
                self.coverRoutes[prefix]=self.cover[field]
            end
        end
        if self.directField==field then
            self.directIndexTag=nil
            if self.db.env.indexRoutes then
                self.directIndexTag=prefix:sub(1,1)=="X" and "X"..prefix:sub(4,4) or prefix:sub(4,4)
            elseif prefix~=self:_originalIndex(field) then self.direct=false end
        end
    end
end
local function route(t,c,original)
    local raw=t:get("!"..original)
    if not raw then return original end
    local family=original:sub(1,1)
    if raw=="1" then return family:upper()..original:sub(2) end
    assert(#raw==#original and raw:sub(2,1+#c.tag)==c.tag
        and raw:sub(1,1):lower()==family,"PERSIST.SCHEMA")
    if family=="z" or (family=="x" and c.binary) then
        assert(raw:byte(4)>0 and raw:byte(4)<255,"PERSIST.SCHEMA")
    else
        assert(raw:sub(2)==original:sub(2),"PERSIST.SCHEMA")
    end
    return raw
end
function C:_loadIndexRoutes()
    self.db:_read(function(t)
        for field in pairs(self.indexes) do
            local original=self:_originalIndex(field)
            local active=route(t,self,original)
            if active~=original then self:_routeIndex(field,nil,active) end
        end
        for _,spec in ipairs(self.compounds or {}) do
            spec.prefix=route(t,self,spec.originalPrefix)
        end
    end)
    if self.cover and self.indexRoutes then
        -- Compile from the final routes, since two fields can exchange tags.
        self.coverRoutes={}
        for field,cover in pairs(self.cover) do self.coverRoutes[self:_secondary(field)]=cover end
    end
end
local function indexKey(c,field,value,suffix)
    return c:_secondary(field)..c.key(value)..suffix
end
local function coverForKey(c,k)
    if c.coverRoutes then return c.coverRoutes[k:sub(1,4)] end
    local kind=k:byte()
    if c.coverTags and (kind==120 or kind==88) then return c.coverTags[k:sub(4,4)] end
end
local function compactReference(k,id)
    local kind=k:byte()
    return (kind==122 or kind==90) and type(id)=="number"
end
local function compoundKey(c,spec,row,suffix,prefix)
    local k=prefix or spec.prefix
    for _,f in ipairs(spec.fields) do
        local v=c.key(row[f])
        k=k..(spec.squeeze and spec.squeeze(v) or v)
    end
    k=k..suffix
    assert(#k<=256,"PERSIST.KEY_LIMIT")
    return k
end
function C:_buildIndexEntry(field,spec,prefix,row,primaryKey)
    local suffix=primaryKey:sub(#self.prefix+1)
    local ref=self.binary and suffix or primaryKey
    if spec then
        return compoundKey(self,spec,row,suffix,prefix),
            spec.compact and type(row.id)=="number" and "" or ref
    end
    local cover=self.cover and self.cover[field]
    return prefix..self.key(row[field])..suffix,cover and cover.value(row,ref) or ref
end

local function indexKeys(c,row)
    local keys,suffix={},c.key(row.id)
    for field in pairs(c.indexes) do
        keys[#keys+1]=indexKey(c,field,row[field],suffix)
    end
    if c.compounds then
        for _,spec in ipairs(c.compounds) do
            keys[#keys+1]=compoundKey(c,spec,row,suffix)
        end
    end
    return keys
end
-- Compact key fields have fixed scalar types. Compare decoded values before
-- allocating keys, and refresh a cover even when its key is unchanged.
local function updateIndexes(c,t,k,id,old,data)
    local suffix
    for field in pairs(c.indexes) do
        local a,b=old[field],data[field]
        local cover=c.cover and c.cover[field]
        if a~=b or (cover and cover.changed(old,data)) then
            suffix=suffix or k:sub(4)
            if a~=b then t:del(indexKey(c,field,a,suffix)) end
            t:put(indexKey(c,field,b,suffix),cover and cover.value(data,suffix) or suffix)
        end
    end
    if c.compounds then
        for _,spec in ipairs(c.compounds) do
            for _,field in ipairs(spec.fields) do
                if old[field]~=data[field] then
                    suffix=suffix or k:sub(4)
                    t:del(compoundKey(c,spec,old,suffix))
                    local ref=spec.compact and type(id)=="number" and "" or suffix
                    t:put(compoundKey(c,spec,data,suffix),ref)
                    break
                end
            end
        end
    end
end
function C:_verifyEntries(row)
    assert(self.db.provider~="custom","PERSIST.PLAN")
    local keys=indexKeys(self,row)
    local pk=key(self,row.id)
    return self.db:_read(function(t)
        for _,k in ipairs(keys) do
            local ref=self.binary and pk:sub(4) or pk
            local cover=coverForKey(self,k)
            if compactReference(k,row.id) then ref="" end
            assert(t:get(k)==(cover and cover.value(row,ref) or ref),"PERSIST.VERIFY")
        end
        return #keys
    end)
end
function C:_row(id)
    if self.db.policy then self.db.policy.point(self,id) end
    return self.db:_read(function(t)
        local raw=t:get(key(self,id))
        if raw then return self.decode(raw,id) end
    end)
end
function C:get(id)
    if self.read then
        if self.db.policy then self.db.policy.point(self,id) end
        return self.db:_read(function(t)
            local raw=t:get(key(self,id))
            if raw then return (self.read(raw,id)) end
        end)
    end
    local row=self:_row(id)
    if row then return row.data end
end
function DB:capacity()
    assert(not self.closed and not self.writer and not self.reading,"PERSIST.BUSY")
    assert(self.env.capacity,"PERSIST.PLAN")
    return self.env:capacity()
end
-- Measure a caller-supplied worst-case row with the registered codecs.
-- No transaction, writes or record callbacks. Return sizes, never values.
function C:preflight(row)
    local db=self.db
    assert(not db.closed and not db.writer and not db.reading,"PERSIST.BUSY")
    assert((db.provider=="tree" or db.provider=="mapped") and db.env.limits,"PERSIST.PLAN")
    if db.env.checkKey then db.env:checkKey() end
    assert(type(row)=="table" and not getmetatable(row),"PERSIST.TREE")
    local limits=db.env:limits()
    local result={keyBytes=0,valueBytes=0,entries=0,fits=true}
    local function measure(k,v)
        result.entries=result.entries+1
        result.keyBytes=math.max(result.keyBytes,#k)
        result.valueBytes=math.max(result.valueBytes,#v)
        if #k>limits.keyBytes then result.fits,result.code=false,"KEY_LIMIT"
        elseif #v>limits.valueBytes then result.fits,result.code=false,"VALUE_LIMIT" end
    end
    local function inspect()
        measure("s"..self.tag,self.schema)
        measure("n"..self.tag,self.name)
        if self.counts then measure(self.countKey,string.rep("\0",4*#self.counts)) end
        if self.binary then measure("N"..self.name,self.tag) end
        local k=key(self,row.id)
        local ref=self.binary and k:sub(4) or k
        measure(k,self.encode({data=row,rev=2147483647}))
        for _,ik in ipairs(indexKeys(self,row)) do
            local cover=coverForKey(self,ik)
            local value=compactReference(ik,row.id) and "" or ref
            measure(ik,cover and cover.value(row,ref) or value)
        end
    end
    local ok,err=pcall(inspect)
    if not ok then
        local code=type(err)=="string" and err:match("PERSIST%.([A-Z_]+)$")
        if code~="KEY_LIMIT" and code~="VALUE_LIMIT" then error(err,0) end
        result.fits,result.code,result.incomplete=false,code,true
    end
    return result
end
function DB:capabilities()
    return {version=1,securityProfile=self.sensitiveGC and "sensitive" or self.privateCollections and "private" or "standard",
        gcMode=self.sensitiveGC,
        securityWarning=self.sensitiveGC and "Bounded Lua allocation and wiping increase memory and execution costs" or nil,
        limits=self.env.limits and self.env:limits() or nil,scoped=self.policy~=nil,capacity=self.env.capacity~=nil,provider=self.provider,seek=self.seek,reverse=self.seek,
        compound=self.seek,layout=self.format,
        syncAndClose=(self.provider=="tree" or self.provider=="mapped") and self.env.syncAndClose~=nil,
        layouts=self.provider=="custom" and {self.format} or {"LuaPersist/2","LuaPersist/3"},
        pageProjection=self.seek and "portable" or false,projection=self.env.window and "native" or "portable",
        statistics=true,cursorProjection=true,space=self.env.space~=nil,maintenance=self.env.compactStep~=nil}
end
function C:getMany(ids,opts)
    local n=codec.array(ids,0,256,"PERSIST.BATCH")
    local db=self.db
    if db.policy then
        local copy={table.unpack(ids,1,n)}
        for i=1,n do db.policy.point(self,copy[i]) end
        ids=copy
    end
    local stats=opts and opts.stats and {lookups=0,found=0,decodedBytes=0,physicalBytes=false}
    -- Build the binary integer primary key in one allocation. Other IDs
    -- use the same validation and key construction as point reads.
    local prefix,pack=self.binary and self.prefix,string.pack
    local batch=prefix and self.read and not db.policy and not db.privateCollections and not db.writer and db.env.getMany
    local rows=db:_read(function(t)
        if batch then
            local entries,found,bytes=batch(db.env,prefix,ids,n,self.read)
            if entries then
                if stats then stats.lookups,stats.found,stats.decodedBytes=n,found,bytes end
                return entries
            end
        end
        local results={}
        for i=1,n do
            local id=ids[i]
            local primary=prefix and math.type(id)=="integer" and id>=-2147483647-1 and id<=2147483647
                and pack(">c3Bi4",prefix,105,id~(-2147483647-1)) or key(self,id)
            local raw=t:get(primary)
            if stats then
                stats.lookups=stats.lookups+1
                if raw then stats.found=stats.found+1 stats.decodedBytes=stats.decodedBytes+#raw end
            end
            results[i]={id=id,found=raw~=nil,value=raw and self.decode(raw,id).data}
        end
        return results
    end)
    if stats then return rows,stats end
    return rows
end
function C:getWithRevision(id)
    local row=self:_row(id)
    if row then return row.data,row.rev end
end
function C:updateIf(id,patch,revision)
    assert(math.type(revision)=="integer" and revision>0,"PERSIST.CONFLICT")
    if self.db.rowPolicy or not self.db.policy then return self:_stage(id,patch,"update",revision,nil,true) end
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

-- Compact records have only scalar fields. Preserve numeric subtypes
-- and signed zero when coalescing changes.
local function equal(c,a,b)
    if not c.flat then return codec.encode(a)==codec.encode(b) end
    if getmetatable(b) then return false end
    for k,v in pairs(b) do
        if not codec.sameScalar(a[k],v) then return false end
    end
    for k in pairs(a) do if b[k]==nil then return false end end
    return true
end

-- Stage changes directly in the provider transaction for read-your-writes.
-- Keep the first before-image for rollback-free change coalescing.
local function stage(self,id,data,mode,expected,scratch,patch,source)
    local db=self.db
    assert(not db.reading and (source or not db.inBulkCallback),"PERSIST.READ_ONLY")
    if not db.writer then
        assert(not db.dispatching,"PERSIST.READ_ONLY")
        return db:transaction(function() return self:_stage(id,data,mode,expected,nil,patch) end)
    end
    assert(not db.activeRule or db.activeRule.writes[self.name],"PERSIST.WRITE_SCOPE")
    if db.rowPolicy then
        db.policy.mutation(self,id,mode,data,nil,"intent")
        db.policy.check(self,"before",nil,nil,nil,nil,nil,id,mode)
    elseif db.policy then
        db.policy.check(self,"write")
        db.policy.indexes(self,"writeIndex",data or {})
    end
    local t=db.writer
    local k=source and source.before and source.key or key(self,id)
    local raw=source and source.raw or t:get(k)
    local old=source and source.before or (raw and self.decode(raw,id))
    -- RC5 performed this lookup before staging an ordinary patch. A caller
    -- may catch a miss and insert instead. Never exempt a failed write.
    if not old and patch and not source and not db.policy then
        return nil,expected and "PERSIST.CONFLICT" or "PERSIST.MISSING"
    end
    if expected then assert(old and old.rev==expected,"PERSIST.CONFLICT") end
    if mode=="insert" then assert(not old,"PERSIST.DUPLICATE")
    else assert(old,"PERSIST.MISSING") end
    local plainBulkPatch=source and self.flat and getmetatable(data)==nil
    -- The direct scan holds a private scalar snapshot and never revisits a
    -- key. If no index or count needs the old values, patch that snapshot.
    local inPlace=plainBulkPatch and db.directChanges and self.direct and
        not self.counts and (not self.directField or data[self.directField]==nil)
    if patch then
        if plainBulkPatch then
            local changed
            for field,value in pairs(data) do
                if not codec.sameScalar(old.data[field],value) then changed=true break end
            end
            if not changed then return false end
        end
        local merged=inPlace and old.data or source and source.merged or {}
        if not inPlace then
            if source then for k in pairs(merged) do merged[k]=nil end end
            for k,v in pairs(old.data) do merged[k]=v end
        end
        for k,v in pairs(data) do merged[k]=v end
        data=merged
    end
    if db.rowPolicy then
        db.policy.mutation(self,id,mode,data,old and old.data,"actual")
        db.policy.indexes(self,"writeIndex",data or {},id,mode)
    end
    if data then
        assert(data.id==id,"PERSIST.IMMUTABLE_ID")
        if old and not plainBulkPatch and equal(self,old.data,data) then
            if source then return false end
            return old.rev
        end
    end
    if self.counts then require("persist.counts").stage(self,old and old.data,data) end
    local store,pending
    if source and db.directChanges then
        assert(db.pendingCount<db.maxChanges,"PERSIST.CHANGE_LIMIT")
        db.pendingCount=db.pendingCount+1
    else
        store=db.changeStore
        pending=db.pendingRows[k]
        if store then pending=store.get(db,self,k,id) end
        if not pending then
            assert(db.pendingCount<db.maxChanges,"PERSIST.CHANGE_LIMIT")
            if not store and not db.directChanges and db.pendingCount>=db.residentChanges then
                store=require("persist.changes")
                store.promote(db)
            end
            db.pendingCount=db.pendingCount+1
            if db.directChanges then
                pending=scratch or {}
                pending.before=old
            elseif scratch and scratch.insertMarker then
                -- New unobserved rows have identical absent before-images.
                -- Keep the distinct keys for reentrant edits and deletions.
                pending=scratch.insertMarker
            elseif mode=="insert" and not store and not db.watched[self.name] then
                -- Share only the absent before-image, never the pending key.
                -- A delete/reinsert already has a pending entry above.
                pending=db.insertMarker
                if not pending or pending.name~=self.name then
                    pending={name=self.name}
                    db.insertMarker=pending
                end
            else pending={name=self.name,id=id,before=old} end
            if store then store.put(db,k,raw)
            elseif not db.directChanges then db.pendingRows[k]=pending end
        end
    end
    local before=pending and pending.before
    local same=before and before~=old and data and equal(self,before.data,data)
    local rev=same and before.rev or db.revision+1
    local workspace=scratch or source
    local nextRow=data and (workspace and workspace.row or {data=data,rev=rev})
    if workspace then nextRow.data,nextRow.rev=data,rev end
    -- The native encoder can also emit a single compact integer pair.
    -- Resolve its current prefix so offline route changes stay visible.
    if mode=="insert" and not before and (self.direct or self.directPair) and t.stage and math.type(id)=="integer" then
        local field,pair=self.directField,self.directPair
        local first,second
        if pair and scratch and not db.capture then
            first,second=rawget(data,pair.fields[1]),rawget(data,pair.fields[2])
        end
        if (self.direct and (not field or math.type(data[field])=="integer")) or
            (pair and math.type(first)=="integer" and math.type(second)=="integer") then
            if not db.bound then db.bound={} end
            if not db.bound[self] then
                if not t:get("s"..self.tag) then
                    t:put("s"..self.tag,self.schema)
                    t:put("n"..self.tag,self.name)
                    t:put("N"..self.name,self.tag)
                end
                db.bound[self]=true
            end
            if pair then t:stage(self.encode,nextRow,k,pair.prefix,first,second)
            else t:stage(self.encode,nextRow,k,self.directIndexTag or self.indexTags[field],data[field]) end
            if pending.id~=nil then pending.after=true end
            return nextRow.rev
        end
    end
    -- Existing compact rows can compare fields without materializing
    -- unchanged secondary keys. Keep policy and custom staging intact.
    if self.flat and (source or (old and data and not db.policy and db.provider~="custom")) then
        if self.read and t.stage and math.type(id)=="integer" and not db.capture then
            t:stage(self.encode,nextRow,k)
        else
            local encoded=self.encode(nextRow)
            if db.capture then db.capture.phase="index" end
            t:put(k,encoded)
        end
        if not inPlace then updateIndexes(self,t,k,id,old.data,data) end
    else
        local encoded=nextRow and self.encode(nextRow)
        if db.capture then db.capture.phase="index" end
        local indexes=data and (not scratch or self.compounds) and indexKeys(self,data)
        if old then
            for i,ik in ipairs(indexKeys(self,old.data)) do
                if indexes and ik==indexes[i] then
                    local cover=coverForKey(self,ik)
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
                    local ik=indexKey(self,field,data[field],self.binary and ref or self.key(id))
                    local cover=self.cover and self.cover[field]
                    t:put(ik,cover and cover.value(data,ref) or ref)
                end
            else
                for _,ik in ipairs(indexes) do
                    if ik then
                        local cover=coverForKey(self,ik)
                        local ref=self.binary and k:sub(4) or k
                        if compactReference(ik,id) then ref="" end
                        t:put(ik,cover and cover.value(data,ref) or ref)
                    end
                end
            end
        else t:del(k) end
    end
    if db.capture then db.capture.phase="mutation" end
    -- Notification planning only needs the final presence bit. The provider
    -- has already copied the value. Never hold an application-owned table.
    if pending and pending.id~=nil then pending.after=nextRow~=nil end
    if same or (not data and not before) then
        if store then store.remove(db,k) else db.pendingRows[k]=nil end
        db.pendingCount=db.pendingCount-1
    end
    return nextRow and nextRow.rev or true
end
-- A caught write failure must not let a partially staged transaction commit.
function C:_stage(id,data,mode,expected,scratch,patch)
    local ok,r,miss=pcall(stage,self,id,data,mode,expected,scratch,patch)
    if not ok then
        if self.db.writer then self.db.failed=true end
        error(r,0)
    end
    if miss then error(miss,2) end
    return r
end
function C:insert(data) return self:_stage(data.id,data,"insert") end

-- Borrow a cleared row for one callback at a time. The storage provider
-- copies each value before the next iteration. The whole batch is atomic.
local function bulk(c,n,fill,offset,ownsWriter)
    local db=c.db
    assert(not db.inBulkCallback,"PERSIST.READ_ONLY")
    assert(math.type(n)=="integer" and n>=0 and n<=db.maxChanges,"PERSIST.CHANGE_LIMIT")
    assert(type(fill)=="function","PERSIST.FILL")
    -- RC5 callers could raise maxChanges and write from the fill callback.
    -- Keep full tracking for them, job chunks and enclosing transactions.
    if ownsWriter and n>256 and not db.explicitMaxChanges and not db.watched[c.name] and not db.policy then
        db.directChanges=c.name
    end
    local row,scratch={},{row={}}
    local base=offset or 0
    local isolated=db.directChanges~=nil
    -- Unwatched new IDs need distinct pending keys but have identical
    -- absent before-images. A reaction cannot register inside the writer.
    if n>1 and not isolated and not db.watched[c.name] and not db.changeStore then
        scratch.insertMarker={name=c.name}
    end
    for i=1,n do
        if isolated then db.inBulkCallback=true end
        fill(i+base,row)
        if isolated then db.inBulkCallback=nil end
        assert(not getmetatable(row),"PERSIST.TREE")
        stage(c,row.id,row,"insert",nil,scratch)
        -- The first row starts empty. Clear before borrowing it again,
        -- preserving the last row for callers that inspect it afterward.
        if i<n then
            for k in next,row do row[k]=nil end
        end
    end
    if c.directPair then db.writer:flushKeys() end
    return n
end
function DB:newJob() return require("persist.jobs").newJob(self) end
function DB:pending(limit,after) return require("persist.jobs").pending(self,limit or 32,after) end
function DB:jobStatus(id) return require("persist.jobs").status(self,id) end
function DB:abandon(id) return require("persist.jobs").abandon(self,id) end
local function writeMany(self,op,q,fn,opts)
    local ok,n,id=pcall(require("persist.bulk").write,self,op,q,fn,opts,stage)
    if not ok then
        if self.db.writer then self.db.failed=true end
        error(n,0)
    end
    return n,id
end
function C:updateMany(q,fn,opts)
    return writeMany(self,"updateMany",q,fn,opts)
end
function C:deleteMany(q,opts)
    return writeMany(self,"deleteMany",q,nil,opts)
end
function C:insertMany(n,fill,opts)
    if type(n)~="number" then
        return writeMany(self,"insertMany",n,fill,opts)
    end
    if opts~=nil then
        local ok,count,id=pcall(require("persist.bulk").insert,self,n,fill,opts,bulk)
        if not ok then
            if self.db.writer then self.db.failed=true end
            error(count,0)
        end
        return count,id
    end
    local db=self.db
    if not db.writer then
        return db:transaction(function() return bulk(self,n,fill,nil,true) end)
    end
    local ok,result=pcall(bulk,self,n,fill)
    if not ok then db.failed=true error(result,0) end
    return result
end
function C:update(id,patch)
    if self.db.rowPolicy or not self.db.policy then return self:_stage(id,patch,"update",nil,nil,true) end
    local row=assert(self:get(id),"PERSIST.MISSING")
    for k,v in pairs(patch) do row[k]=v end
    return self:_stage(id,row,"update")
end
function C:delete(id) return self:_stage(id,nil,"delete") end
function C:_save(data,rev)
    return self:_stage(data.id,data,"update",rev)
end

function DB:_write(fn,job,catalogOnly,indexMaintenance)
    assert(not self.legacySource,"PERSIST.DENIED")
    assert(not self.indexRebuilding or indexMaintenance,"PERSIST.INDEX_MAINTENANCE")
    assert(not self.closed and not self.writer and not self.reading,"PERSIST.BUSY")
    assert(not self.dispatching or job,"PERSIST.READ_ONLY")
    assert(not self.blocked,"PERSIST.RECOVERY_REQUIRED")
    assert(self.revision<2147483647,"PERSIST.REVISION_LIMIT")
    local capture=self.capture
    if capture then
        assert(capture.certainty=="none","PERSIST.BUSY")
        capture.phase="begin"
    end
    local tuner=not catalogOnly and not indexMaintenance and self.tuner
    local committing
    local t=self.env:begin(true)
    if capture then capture.phase,capture.certainty="mutation","aborted" end
    self.pendingCount=0
    self.writer,self.pendingRows,self.activeRule=t,{},job and job.rule
    local ok,result,batch=pcall(function()
        local scope=setmetatable({},{__index=function(_,name)
            assert(self.writer==t,"PERSIST.EXPIRED")
            return self:collection(name)
        end})
        local value=atomic(fn,scope)
        if self.env.checkKey then self.env:checkKey() end
        assert(not self.failed,"PERSIST.ABORTED")
        if self.pendingCount==0 and not self.internalWrite and not (job and self.journal) then t:abort() return value end
        if capture then capture.phase="prepare" end
        local events=self:_reserve(self.pendingRows,job)
        if self.tallies then require("persist.counts").flush(self) end
        if self.journal and not catalogOnly then self:_journalBatch(t,events,job) end
        if self.revision==0 then t:put("format",indexMaintenance and self.format.."+index2" or self.format) end
        t:put("revision",tostring(self.revision+1))
        if self.policy then self.policy.live(self,"commit") end
        if self.env.checkKey then self.env:checkKey() end
        if self.retiring then self.policy.live(self,"commit") end
        if capture then capture.phase,capture.certainty="commit","unknown" end
        committing=true
        t:commit()
        if capture then capture.phase,capture.certainty="publish","committed" end
        return value,events
    end)
    local drafts=self.stagedDrafts
    self.stagedDrafts,self.changeStore,self.internalWrite=nil,nil,nil
    self.directChanges,self.inBulkCallback=nil,nil
    self.bound,self.tallies,self.insertMarker=nil,nil,nil
    self.writer,self.pendingRows,self.activeRule,self.failed=nil,nil,nil,nil
    if not ok then
        -- Native capacity failures occur before root publication. The native
        -- binding reports a failed publication barrier as OUTCOME_UNKNOWN.
        if indexMaintenance and self.env.indexLimit and capture and capture.certainty=="unknown"
            and type(result)=="string" and result:match("PERSIST%.CAPACITY$") then
            capture.certainty="aborted"
        end
        if capture and capture.certainty=="unknown" then
            self.blocked=true
            if self.env.lastCause then capture.cause=self.env:lastCause() end
        end
        if tuner then pcall(tuner._transaction,tuner,committing and "unknown" or "aborted") end
        t:abort()
        error(result,0)
    end
    if drafts then
        for state,entry in pairs(drafts) do
            state.rev,state.original=entry.rev,entry.raw
        end
    end
    if tuner then pcall(tuner._transaction,tuner,batch and "committed" or "empty",batch and batch.tuning) end
    if batch then
        self.revision=self.revision+1
        if capture then
            local published,err=pcall(self._publish,self,batch)
            if not published then self.blocked=true error(err,0) end
        else self:_publish(batch) end
    end
    if self.binding then
        self.capture.phase="delivery"
        self.policy.live(self,"delivery")
    end
    return result
end
function DB:transaction(fn) return self:_write(fn) end
-- Called by the owner's idle scheduler. True means this pass is complete.
function DB:compactStep(budget)
    assert(not self.indexRebuilding,"PERSIST.INDEX_MAINTENANCE")
    assert(not self.closed and not self.writer and not self.reading and not self.dispatching,"PERSIST.BUSY")
    assert(self.env.compactStep,"PERSIST.SPACE_PROVIDER")
    assert(budget==nil or (math.type(budget)=="integer" and budget>=1 and budget<=32),"PERSIST.COMPACT_BUDGET")
    return self.env:compactStep(budget)
end
function DB:cacheLimit(pages,purge)
    assert(not self.closed and not self.writer and not self.reading and not self.dispatching,"PERSIST.BUSY")
    assert(self.env.cacheLimit,"PERSIST.CACHE_PROVIDER")
    checkCache(pages)
    assert(purge==nil or type(purge)=="boolean","PERSIST.CACHE_PURGE")
    self.env:cacheLimit(pages,purge)
end
function DB:cacheStats()
    assert(not self.closed and not self.writer and not self.reading,"PERSIST.BUSY")
    assert(self.env.cacheLimit,"PERSIST.CACHE_PROVIDER")
    return self.env:metrics()
end
function DB:space()
    assert(not self.closed and not self.writer and not self.reading,"PERSIST.BUSY")
    assert(self.env.space,"PERSIST.SPACE_PROVIDER")
    return self.env:space()
end
-- Rejections leave ownership intact. A returned result always consumes it.
function DB:syncAndClose()
    assert(not self.closed and not self.writer and not self.dispatching and not self.reading
        and not self.binding and not self.capture,"PERSIST.BUSY")
    assert(not self.blocked,"PERSIST.RECOVERY_REQUIRED")
    assert(self.journal or #self.queue==0,"PERSIST.PENDING")
    assert((self.provider=="tree" or self.provider=="mapped") and self.env.syncAndClose,"PERSIST.CLOSE_PROVIDER")
    local ok,failures=self.env:syncAndClose()
    self.closed=true
    self:_shutdown()
    return ok,failures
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
