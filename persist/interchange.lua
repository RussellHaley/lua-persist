-- Interoperable restricted profiles for record comparisons. Byte string keys
-- and values, integers, booleans and definite maps. No extension types.
local pack,unpack=string.pack,string.unpack
local M={}
function M.new(kind)
    assert(kind=="cbor" or kind=="msgpack","PERSIST.CODEC")
    local cbor=kind=="cbor"
    local function head(major,n)
        if n<24 then return string.char(major+n) end
        if n<256 then return pack(">BB",major+24,n) end
        if n<65536 then return pack(">BI2",major+25,n) end
        return pack(">BI4",major+26,n)
    end
    local function encode(v,seen,d)
        assert(d<=32,"PERSIST.DEPTH")
        if type(v)=="boolean" then
            if cbor then return v and "\245" or "\244" end
            return v and "\195" or "\194"
        elseif type(v)=="number" then
            assert(math.type(v)=="integer" and v>=-2147483647-1 and v<=2147483647,"PERSIST.INTEGER")
            if cbor then
                if v<0 then return head(32,-1-v) end
                return head(0,v)
            end
            if v>=-32 and v<128 then return string.char(v & 255) end
            if v>=0 and v<256 then return pack(">BB",204,v) end
            if v>=0 and v<65536 then return pack(">BI2",205,v) end
            if v>=-128 and v<0 then return pack(">Bb",208,v) end
            if v>=-32768 and v<0 then return pack(">Bi2",209,v) end
            return pack(">Bi4",210,v)
        elseif type(v)=="string" then
            assert(#v<=65535,"PERSIST.BYTES")
            if cbor then return head(64,#v)..v end
            return (#v<256 and pack(">BB",196,#v) or pack(">BI2",197,#v))..v
        end
        assert(type(v)=="table" and not getmetatable(v) and not seen[v],"PERSIST.TREE")
        seen[v]=true
        local parts={}
        for k,x in pairs(v) do
            assert(type(k)=="string" or type(k)=="number","PERSIST.KEY")
            parts[#parts+1]=encode(k,seen,d+1)..encode(x,seen,d+1)
        end
        table.sort(parts)
        local n=#parts
        return (cbor and head(160,n) or (n<16 and string.char(128+n) or pack(">BI2",222,n)))..table.concat(parts)
    end
    local codes={[204]="B",[205]="I2",[208]="b",[209]="i2",[210]="i4"}
    local function read(s,pos,d)
        assert(d<=32 and pos<=#s,"PERSIST.FORMAT")
        local b=s:byte(pos)
        pos=pos+1
        local count
        if cbor then
            if b==244 or b==245 then return b==245,pos end
            local major,n=b & 224,b & 31
            if n>=24 then
                assert(n<=26,"PERSIST.FORMAT")
                n,pos=unpack(n==24 and ">B" or n==25 and ">I2" or ">I4",s,pos)
                assert(n>=0 and n<=2147483647,"PERSIST.INTEGER")
            end
            if major==0 then return n,pos end
            if major==32 then return -1-n,pos end
            if major==64 then
                assert(n<=#s-pos+1,"PERSIST.FORMAT")
                return s:sub(pos,pos+n-1),pos+n
            end
            assert(major==160,"PERSIST.FORMAT")
            count=n
        else
            if b<128 then return b,pos end
            if b>=224 then return b-256,pos end
            if b==194 or b==195 then return b==195,pos end
            if codes[b] then return unpack(">"..codes[b],s,pos) end
            if b==196 or b==197 then return unpack(b==196 and ">s1" or ">s2",s,pos) end
            if b==222 then count,pos=unpack(">I2",s,pos)
            else assert(b<144,"PERSIST.FORMAT") count=b-128 end
        end
        assert(count<=(#s-pos+1)//2,"PERSIST.FORMAT")
        local out,k={}
        for _=1,count do
            k,pos=read(s,pos,d+1)
            assert((type(k)=="string" or type(k)=="number") and out[k]==nil,"PERSIST.KEY")
            out[k],pos=read(s,pos,d+1)
        end
        return out,pos
    end
    return function(v) return encode(v,{},0) end,function(raw)
        local v,pos=read(raw,1,0)
        assert(pos==#raw+1,"PERSIST.FORMAT")
        return v
    end
end
return M
