-- Standard catalog operations load on demand. A restricted session binds
-- its existing collections from the host's trusted declarations.
local codec=require("persist.codec")
local M={}

local function schemaOptions(db,tag,raw)
    local data=codec.decode(raw)
    assert(type(data)=="table","PERSIST.SCHEMA")
    local options,indexes={},data
    local structured=db.binary or type(data.indexes)=="table"
    if structured then
        indexes=data.indexes
        options.counts=data.countsV1
    end
    assert(type(indexes)=="table","PERSIST.SCHEMA")
    options.indexes={}
    for field in pairs(indexes) do options.indexes[#options.indexes+1]=field end
    table.sort(options.indexes)
    if structured then
        for _,spec in ipairs(data.compoundV1 or {}) do
            options.indexes[#options.indexes+1]=spec
        end
    end
    if db.binary then
        options.slot=string.unpack(">I2",tag)
        options.codec,options.fields=data.codec,data.fields
        options.version,options.cover=data.version,data.cover
        -- Legacy and interchange codecs can have counts without declared fields.
        if options.codec~="compact" and options.fields and #options.fields==0 then
            options.fields=nil
        end
    end
    return options
end

function M.lookup(self,name,catalogSchema,configureCollection,bindCollection)
    local c=self:_read(function(t)
        local tag,raw=catalogSchema(self,t,name)
        if not tag then return end
        local collection=configureCollection(self,name,schemaOptions(self,tag,raw))
        assert(collection.tag==tag and collection.schema==raw,"PERSIST.SCHEMA")
        return collection
    end)
    assert(c,self.policy and "PERSIST.DENIED" or "PERSIST.UNKNOWN_COLLECTION")
    return bindCollection(self,c)
end

function M.create(self,name,opts,catalogSchema,configureCollection,bindCollection)
    assert(not self.writer and not self.dispatching and not self.reading,"PERSIST.BUSY")
    assert(not self.collections[name],"PERSIST.COLLECTION_EXISTS")
    if opts==nil then opts={} end
    assert(type(opts)=="table" and not getmetatable(opts),"PERSIST.COLLECTION_OPTIONS")
    local c
    local own=not self.capture
    if own then self.capture={phase="begin",certainty="none"} end
    local ok,err=pcall(self._write,self,function()
        local t=self.writer
        assert(not catalogSchema(self,t,name),"PERSIST.COLLECTION_EXISTS")
        c=configureCollection(self,name,opts)
        assert(not t:get("s"..c.tag) and not t:get("n"..c.tag),"PERSIST.SLOT")
        t:put("s"..c.tag,c.schema)
        t:put("n"..c.tag,name)
        if c.binary then t:put("N"..name,c.tag) end
        if c.counts then t:put(c.countKey,string.rep("\0",4*#c.counts)) end
        self.internalWrite=true
    end,nil,true)
    if own then self.capture=nil end
    if not ok then error(err,0) end
    return bindCollection(self,c)
end

return M
