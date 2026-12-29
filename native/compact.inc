/* Wire-compatible with persist.packed. Capture a private copy of the validated
 * field names and a byte per type. A high bit marks an optional field. */
#include <float.h>
#include <math.h>
#include <stdint.h>
_Static_assert(sizeof(double)==8 && DBL_MANT_DIG==53 && DBL_MAX_EXP==1024,
    "compact float fields require IEEE binary64 doubles");
static void store_float64(unsigned char *p,double value) {
    uint64_t bits;
    memcpy(&bits,&value,sizeof bits);
    for(int i=7;i>=0;i--) {p[i]=(unsigned char)bits;bits>>=8;}
}
static double load_float64(const unsigned char *p) {
    uint64_t bits=0;
    for(int i=0;i<8;i++) bits=(bits<<8)|p[i];
    double value;
    memcpy(&value,&bits,sizeof value);
    return value;
}
static void store_be(unsigned char *p,uint32_t n,int len) {
    while(len){p[--len]=(unsigned char)n;n>>=8;}
}
static uint32_t load_be(const unsigned char *p,int len) {
    uint32_t n=0;
    while(len--) n=(n<<8)|*p++;
    return n;
}
static int32_t integer32(lua_State *L,int idx) {
    lua_Integer v=lua_tointeger(L,idx);
    if(!lua_isinteger(L,idx)||v<INT32_MIN||v>INT32_MAX) luaL_error(L,"PERSIST.INTEGER");
    return (int32_t)v;
}
static int store_compact(lua_State *L,const unsigned char *raw,size_t n);
static int compact_encode(lua_State *L) {
    int staging=lua_type(L,2)==LUA_TUSERDATA;
    unsigned char raw[1728];
    size_t n=9,count;
    const unsigned char *types=(const unsigned char *)lua_tolstring(L,lua_upvalueindex(1),&count);
    unsigned present=0,bits=0;
    lua_getfield(L,1,"rev");
    store_be(raw+1,(uint32_t)integer32(L,-1),4);
    lua_pop(L,1);
    lua_getfield(L,1,"data");
    if(!lua_istable(L,-1)||lua_getmetatable(L,-1)) return luaL_error(L,"PERSIST.TREE");
    int row=lua_gettop(L);
    lua_pushnil(L);
    while(lua_next(L,row)) {
        lua_pop(L,1);
        lua_pushvalue(L,-1);
        lua_rawget(L,lua_upvalueindex(4));
        if(!lua_toboolean(L,-1)) return luaL_error(L,"PERSIST.UNKNOWN_FIELD");
        lua_pop(L,1);
    }
    for(size_t i=0;i<count;i++){
        lua_rawgeti(L,lua_upvalueindex(2),i+1);
        lua_rawget(L,row);
        int kind=types[i]&127;
        if(lua_isnil(L,-1)){
            if(!(types[i]&128)) return luaL_error(L,"PERSIST.REQUIRED");
        } else {
            present|=1u<<i;
            if(kind=='b'){
                if(!lua_isboolean(L,-1)) return luaL_error(L,"PERSIST.BOOLEAN");
                if(lua_toboolean(L,-1)) bits|=1u<<i;
            } else if(kind=='i'){
                if(n+4>sizeof raw) return luaL_error(L,"PERSIST.VALUE_LIMIT");
                store_be(raw+n,(uint32_t)integer32(L,-1),4);n+=4;
            } else if(kind=='d'){
                if(lua_type(L,-1)!=LUA_TNUMBER || lua_isinteger(L,-1))
                    return luaL_error(L,"PERSIST.FLOAT");
                if(n+8>sizeof raw) return luaL_error(L,"PERSIST.VALUE_LIMIT");
                store_float64(raw+n,(double)lua_tonumber(L,-1));n+=8;
            } else {
                if(lua_type(L,-1)!=LUA_TSTRING) return luaL_error(L,"PERSIST.BYTES");
                size_t len;
                const char *s=lua_tolstring(L,-1,&len);
                if(n+2>sizeof raw || len>sizeof raw-n-2) return luaL_error(L,"PERSIST.VALUE_LIMIT");
                store_be(raw+n,len,2);memcpy(raw+n+2,s,len);n+=len+2;
            }
        }
        lua_pop(L,1);
    }
    raw[0]=(unsigned char)lua_tointeger(L,lua_upvalueindex(3));
    store_be(raw+5,present,2);store_be(raw+7,bits,2);
    if(staging) return store_compact(L,raw,n);
    lua_pushlstring(L,(const char *)raw,n);
    return 1;
}
typedef struct {
    const unsigned char *types;
    size_t count;
    lua_Integer version;
    int names;
} CompactLayout;

static CompactLayout compact_layout(lua_State *L,int types,int names,int version) {
    CompactLayout layout;
    layout.types=(const unsigned char *)lua_tolstring(L,types,&layout.count);
    layout.names=names;
    layout.version=lua_tointeger(L,version);
    return layout;
}

static int decode_row(lua_State *L,const unsigned char *raw,size_t len,uint16_t *offset,
        const CompactLayout *layout,int id,int projection,int revision) {
    size_t count=layout->count,pos=9;
    const unsigned char *types=layout->types;
    int single=projection && !lua_isnoneornil(L,projection);
    if(len<9 || raw[0]!=layout->version) goto bad;
    uint32_t rev=load_be(raw+1,4),present=load_be(raw+5,2),bits=load_be(raw+7,2);
    if(!rev || rev>INT32_MAX || (present>>count) || (bits&~present)) goto bad;
    if(single){
        if(lua_type(L,projection)==LUA_TSTRING && lua_rawlen(L,projection)==2 &&
            !memcmp(lua_tostring(L,projection),"id",2))
            lua_pushvalue(L,id);
        else lua_pushnil(L);
    } else {
        lua_createtable(L,0,count+1);
        lua_pushvalue(L,id);lua_setfield(L,-2,"id");
    }
    int result=lua_gettop(L);
    for(size_t i=0;i<count;i++){
        unsigned bit=1u<<i;
        int kind=types[i]&127;
        if(offset) offset[i]=(present&bit)?(uint16_t)pos:0;
        if(!(present&bit)){if(!(types[i]&128)) goto bad;continue;}
        if(kind!='b' && (bits&bit)) goto bad;
        lua_rawgeti(L,layout->names,i+1);
        int take=!single || lua_rawequal(L,-1,projection);
        if(single) lua_pop(L,1);
        if(kind=='b'){
            if(take) lua_pushboolean(L,(bits&bit)!=0);
        } else if(kind=='i'){
            if(len-pos<4) goto bad;
            if(take) lua_pushinteger(L,(int32_t)load_be(raw+pos,4));
            pos+=4;
        } else if(kind=='d'){
            if(len-pos<8) goto bad;
            double encoded=load_float64(raw+pos);
            if(sizeof(lua_Number)==sizeof(float) && isfinite(encoded) &&
                (encoded>FLT_MAX || encoded< -FLT_MAX))
                return luaL_error(L,"PERSIST.FLOAT_RANGE");
            lua_Number value=(lua_Number)encoded;
            if(sizeof(lua_Number)<sizeof(double) && encoded==encoded && (double)value!=encoded)
                return luaL_error(L,"PERSIST.FLOAT_RANGE");
            if(take) lua_pushnumber(L,value);
            pos+=8;
        } else {
            if(len-pos<2) goto bad;
            size_t n=load_be(raw+pos,2);pos+=2;
            if(n>len-pos) goto bad;
            if(take) lua_pushlstring(L,(const char *)raw+pos,n);
            pos+=n;
        }
        if(!single) lua_rawset(L,result);
        else if(take) lua_replace(L,result);
    }
    if(pos!=len) goto bad;
    if(!single && revision) {
        lua_pushinteger(L,rev);
        return 2;
    }
    return 1;
bad:
    return luaL_error(L,"PERSIST.FORMAT");
}
static int decode_fields(lua_State *L,const unsigned char *raw,size_t len,uint16_t *offset) {
    CompactLayout layout=compact_layout(L,lua_upvalueindex(1),lua_upvalueindex(2),lua_upvalueindex(3));
    return decode_row(L,raw,len,offset,&layout,2,3,1);
}
static int compact_decode(lua_State *L) {
    size_t len;
    const unsigned char *raw=(const unsigned char *)luaL_checklstring(L,1,&len);
    return decode_fields(L,raw,len,NULL);
}
static int compact_factory(lua_State *L) {
    size_t count;
    luaL_checklstring(L,1,&count);
    luaL_argcheck(L,count>0 && count<=16,1,"PERSIST.FIELDS");
    luaL_checktype(L,2,LUA_TTABLE);
    luaL_checkinteger(L,3);
    luaL_checktype(L,4,LUA_TTABLE);
    lua_settop(L,4);
    for(int i=1;i<=4;i++) lua_pushvalue(L,i);
    lua_pushcclosure(L,compact_encode,4);
    for(int i=1;i<=4;i++) lua_pushvalue(L,i);
    lua_pushcclosure(L,compact_decode,4);
    return 2;
}
