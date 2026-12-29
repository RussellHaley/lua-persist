/* Shared by ordered windows and a single exact secondary-index lookup.
 * Mode flags describe the index value layout and chosen query plan. */
static int window(lua_State *L) {
    Store *s=handle(L);
    unsigned generation=s->generation;
    size_t len;
    const char *prefix=luaL_checklstring(L,2,&len);
    int packed=lua_toboolean(L,7),covered=lua_toboolean(L,8),single=lua_toboolean(L,9);
    luaL_argcheck(L,(single?(len>4 && len<=256):len==4) && (prefix[0]=='x' || prefix[0]=='X') && (unsigned char)prefix[3]!=255,2,"index");
    int reverse=lua_toboolean(L,3);
    lua_Integer count=luaL_checkinteger(L,4);
    luaL_argcheck(L,count>=0 && count<=INT32_MAX,4,"window size");
    luaL_argcheck(L,lua_tocfunction(L,5)==compact_decode,5,"compact decoder");
    luaL_argcheck(L,!single || (!reverse && count==1),4,"lookup");
    luaL_argcheck(L,!covered || packed,8,"cover");
    lua_settop(L,6);
    if(!single) lua_createtable(L,count<=128?(int)count:128,0);
    Item r;
    TreeCursor c={0};
    memcpy(r.key,prefix,len); r.n=(int)len;
    if(reverse) r.key[3]++;
    for(int i=1;i<=count;i++){
        if(!s->tree || s->active!=1 || s->generation!=generation) return luaL_error(L,"PERSIST.EXPIRED");
        int rc=tree_next(s->tree,&c,&r,reverse);
        if(rc<0) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.READ"));
        if(!rc || (size_t)r.n<len || memcmp(r.key,prefix,len)) break;
        size_t offset=0,ref=r.m;
        if(packed){
            if(r.m<2) return luaL_error(L,"PERSIST.STALE_INDEX");
            ref=load_be(r.value,2);offset=2;
            if(ref+offset+9>(size_t)r.m) return luaL_error(L,"PERSIST.STALE_INDEX");
        }
        if(ref<3 || ref>sizeof r.key-3 || ref+len>(size_t)r.n ||
            memcmp(r.key+r.n-ref,r.value+offset,ref))
            return luaL_error(L,"PERSIST.STALE_INDEX");
        r.key[0]='r'; memcpy(r.key+1,prefix+1,2);
        memcpy(r.key+3,r.value+offset,ref); r.n=3+ref;
        if(!covered){
            rc=tree_find(s->tree,&r,0,0);
            if(rc!=1) return luaL_error(L,"%s",rc?tree_cause(s->tree,"PERSIST.READ"):"PERSIST.STALE_INDEX");
            offset=0;
        } else offset+=ref;
        lua_pushvalue(L,5);
        lua_pushlstring(L,(const char *)r.value+offset,r.m-offset);
        if(r.key[3]=='i' && r.n==8){
            lua_pushinteger(L,(int32_t)(load_be(r.key+4,4)^0x80000000u));
        } else if(r.key[3]=='s' && !r.key[r.n-1] && !r.key[r.n-2]){
            int n=0;
            for(int j=4;j<r.n-2;j++){
                unsigned char b=r.key[j];
                if(!b && (++j>=r.n-2 || r.key[j]!=255)) return luaL_error(L,"PERSIST.KEY");
                r.key[n++]=b;
            }
            lua_pushlstring(L,(const char *)r.key,n);
        } else return luaL_error(L,"PERSIST.KEY");
        lua_pushvalue(L,6);
        lua_call(L,3,1);
        if(lua_isnil(L,-1)) return luaL_error(L,"PERSIST.NIL_RESULT");
        if(single) return 1;
        lua_rawseti(L,7,i);
    }
    return single?0:1;
}
