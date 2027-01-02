static void push_primary_id(lua_State *L,Item *r) {
    if(r->key[3]=='i' && r->n==8){
        lua_pushinteger(L,(int32_t)(load_be(r->key+4,4)^0x80000000u));
    } else if(r->key[3]=='s' && r->n>=6 && !r->key[r->n-1] && !r->key[r->n-2]){
        int n=0;
        for(int j=4;j<r->n-2;j++){
            unsigned char b=r->key[j];
            if(!b && (++j>=r->n-2 || r->key[j]!=255)) luaL_error(L,"PERSIST.KEY");
            r->key[n++]=b;
        }
        lua_pushlstring(L,(const char *)r->key,n);
    } else luaL_error(L,"PERSIST.KEY");
}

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
    /* Keep the compact schema rooted on the Lua stack for the batch.
     * Decode directly from the current Item, as compound_window does.
     * Only the detached result survives the next tree access. */
    int first=lua_gettop(L)+1;
    for(int i=1;i<=3;i++)
        if(!lua_getupvalue(L,5,i)) return luaL_error(L,"PERSIST.FIELDS");
    CompactLayout layout=compact_layout(L,first,first+1,first+2);
    Item r;
    TreeCursor c={0};
    memcpy(r.key,prefix,len); r.n=(int)len;
    if(reverse) r.key[3]++;
    for(lua_Integer i=0;i<count;i++){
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
        push_primary_id(L,&r);
        decode_row(L,r.value+offset,r.m-offset,NULL,&layout,first+3,6,0);
        if(lua_isnil(L,-1)) return luaL_error(L,"PERSIST.NIL_RESULT");
        if(single) return 1;
        lua_rawseti(L,7,i+1);
        lua_pop(L,1); /* primary ID */
    }
    if(single) return 0;
    lua_settop(L,7);
    return 1;
}

/* Skip one ordered component to locate the original primary ID. In a
 * compact compound key only the indexed components are squeezed. */
static const unsigned char *component_end(const unsigned char *p,
        const unsigned char *end,int dense) {
    if(p==end) return NULL;
    unsigned tag=*p++;
    if(tag=='s') {
        while(p<end) {
            if(*p++) continue;
            if(p==end) break;
            if(!*p) return p+1;
            if(*p++!=255) break;
        }
        return NULL;
    }
    if(dense) {
        if(tag==1 || tag==255 || (tag>=17 && tag<=80)) return p;
        if(tag>=81 && tag<=96) return p<end?p+1:NULL;
        if(tag!=16 && tag!='a') return NULL;
    } else {
        if(tag=='f' || tag=='t') return p;
        if(tag!='i') return NULL;
    }
    return end-p>=4?p+4:NULL;
}

/* A compact (integer, boolean) index has one run per distinct flag.
 * Return just its encoded components, independent of the number of IDs.
 * The Lua caller chooses whether to skip a whole group and which runs
 * need an exact count. No cursor or record survives the call. */
static int next_flag(lua_State *L) {
    Store *s=handle(L);
    if(!s->tree || s->active!=1) return luaL_error(L,"PERSIST.EXPIRED");
    size_t len;
    const char *prefix=luaL_checklstring(L,2,&len);
    luaL_argcheck(L,len==4 && (*prefix=='z' || *prefix=='Z'),2,"index");
    lua_Integer target=luaL_optinteger(L,5,0);
    luaL_argcheck(L,target==0 || target==1 || target==255,5,"flag");
    Item row;
    TreeCursor c={0};
    memcpy(row.key,prefix,4);
    row.n=4;
    if(!lua_isnoneornil(L,3)){
        size_t n;
        const char *after=luaL_checklstring(L,3,&n);
        luaL_argcheck(L,n>=2 && n<=6,3,"run");
        if(lua_toboolean(L,4)) n--;
        memcpy(row.key+4,after,n);
        row.n+=n;
        while(row.n>4 && row.key[row.n-1]==255) row.n--;
        if(row.n==4) return 0;
        row.key[row.n-1]++;
    }
    int rc=tree_next(s->tree,&c,&row,0);
    if(rc<0) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.READ"));
    if(!rc || row.n<4 || memcmp(row.key,prefix,4)) return 0;
    if(row.n<7) return luaL_error(L,"PERSIST.STALE_INDEX");
    unsigned char first=row.key[4];
    const unsigned char *end=row.key+row.n;
    const unsigned char *flag=component_end(row.key+4,end,1);
    if(first<16 || first>97 || !flag || end-flag<2 ||
            (*flag!=1 && *flag!=255)) return luaL_error(L,"PERSIST.STALE_INDEX");
    size_t length=(size_t)(flag-row.key)+1;
    unsigned char run[10];
    memcpy(run,row.key,length);
    lua_Integer count=0;
    if(*flag==target){
        do {
            if(count==LUA_MAXINTEGER) return luaL_error(L,"PERSIST.OVERFLOW");
            count++;
            rc=tree_next(s->tree,&c,&row,0);
            if(rc<0) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.READ"));
        } while(rc && (size_t)row.n>length && !memcmp(row.key,run,length));
    }
    lua_pushlstring(L,(const char *)run+4,length-4);
    lua_pushinteger(L,count);
    return 2;
}

static int bound_compare(const Item *r,const char *bound,size_t len) {
    size_t n=(size_t)r->n;
    int cmp=memcmp(r->key,bound,n<len?n:len);
    return cmp?cmp:(n>len)-(n<len);
}

static int compound_window(lua_State *L) {
    Store *s=handle(L);
    unsigned generation=s->generation;
    size_t lowlen,highlen,prefixlen;
    const char *low=luaL_checklstring(L,2,&lowlen);
    const char *high=luaL_checklstring(L,3,&highlen);
    int reverse=lua_toboolean(L,4);
    lua_Integer count=luaL_checkinteger(L,5);
    luaL_argcheck(L,count>=0 && count<=128,5,"window size");
    luaL_argcheck(L,lua_tocfunction(L,6)==compact_decode,6,"compact decoder");
    luaL_argcheck(L,lua_isnoneornil(L,7) || lua_type(L,7)==LUA_TSTRING,7,"projection");
    if(!lua_isnoneornil(L,8)) luaL_checktype(L,8,LUA_TTABLE);
    lua_Integer budget=luaL_optinteger(L,9,0);
    const char *prefix=luaL_checklstring(L,10,&prefixlen);
    lua_Integer fields=luaL_checkinteger(L,11);
    int dense=prefixlen==4 && (prefix[0]=='z' || prefix[0]=='Z');
    luaL_argcheck(L,(dense || (prefixlen>3 && (prefix[0]=='y' || prefix[0]=='Y'))) &&
        prefixlen<=256,10,"compound index");
    luaL_argcheck(L,fields>=2 && fields<=32,11,"compound components");
    luaL_argcheck(L,lowlen<=256 && highlen<=256,2,"bounds");
    size_t filters=lua_isnil(L,8)?0:lua_rawlen(L,8);
    int scalar=lua_toboolean(L,12) && !lua_isnil(L,7) && filters>0 && filters<=2;
    /* The planner may trust a compact index for an ID-only covered read.
     * Structural index validation still runs below. Missing primary rows
     * cannot be detected without a separate integrity check. */
    int index_only=lua_toboolean(L,13) && dense && fields==3 &&
        lua_type(L,7)==LUA_TSTRING && lua_rawlen(L,7)==2 && !memcmp(lua_tostring(L,7),"id",2);
    lua_settop(L,11);
    lua_createtable(L,(int)count,0);
    for(int i=1;i<=3;i++)
        if(!lua_getupvalue(L,6,i)) return luaL_error(L,"PERSIST.FIELDS");
    CompactLayout layout=compact_layout(L,13,14,15);
    /* Bind the field/value pairs once. The scalar decoder still validates
     * the entire record, including skipped fields on rejected candidates. */
    if(scalar) {
        for(size_t i=1;i<=filters;i++) {
            lua_rawgeti(L,8,(lua_Integer)i);
            lua_getfield(L,-1,"field");
            luaL_checktype(L,-1,LUA_TSTRING);
            lua_getfield(L,-2,"value");
            lua_remove(L,-3);
        }
    }
    int id=lua_gettop(L)+1;
    Item r;
    TreeCursor cursor={0};
    memcpy(r.key,reverse?high:low,reverse?highlen:lowlen);
    r.n=(int)(reverse?highlen:lowlen);
    lua_Unsigned visited=0,decoded=0,primary=0;
    lua_Integer returned=0;
    while(returned<count) {
        if(budget && visited>=(lua_Unsigned)budget) return luaL_error(L,"PERSIST.BUDGET");
        if(!s->tree || s->active!=1 || s->generation!=generation) return luaL_error(L,"PERSIST.EXPIRED");
        int rc=tree_next(s->tree,&cursor,&r,reverse);
        if(rc<0) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.READ"));
        if(!rc || (reverse?bound_compare(&r,low,lowlen)<0:bound_compare(&r,high,highlen)>=0)) break;
        if((size_t)r.n<prefixlen || memcmp(r.key,prefix,prefixlen)) return luaL_error(L,"PERSIST.STALE_INDEX");
        visited++;
        const unsigned char *end=r.key+r.n;
        const unsigned char *ref=r.key+prefixlen;
        for(int i=0;i<fields && ref;i++) ref=component_end(ref,end,dense);
        size_t len=ref?(size_t)(end-ref):0;
        if(len<3 || !(*ref=='i' || *ref=='s') || component_end(ref,end,0)!=end ||
            (r.m==0?(!dense || *ref!='i'):(len!=(size_t)r.m || memcmp(ref,r.value,len))))
            return luaL_error(L,"PERSIST.STALE_INDEX");
        memmove(r.key+3,ref,len);
        r.key[0]='r'; memcpy(r.key+1,prefix+1,2); r.n=(int)(3+len);
        if(index_only) {
            push_primary_id(L,&r);
            lua_rawseti(L,12,++returned);
            continue;
        }
        primary++;
        rc=tree_find(s->tree,&r,0,0);
        if(rc!=1) return luaL_error(L,"%s",rc?tree_cause(s->tree,"PERSIST.READ"):"PERSIST.STALE_INDEX");
        decoded+=(lua_Unsigned)r.m;
        push_primary_id(L,&r);
        if(scalar) {
            int field=16;
            for(;field<id;field+=2) {
                decode_row(L,r.value,r.m,NULL,&layout,id,field,0);
                int match=lua_rawequal(L,-1,field+1);
                lua_pop(L,1);
                if(!match) break;
            }
            if(field==id) {
                decode_row(L,r.value,r.m,NULL,&layout,id,7,0);
                if(lua_isnil(L,-1)) return luaL_error(L,"PERSIST.NIL_RESULT");
                lua_rawseti(L,12,++returned);
            }
            lua_pop(L,1);
            continue;
        }
        decode_row(L,r.value,r.m,NULL,&layout,16,0,0);
        lua_remove(L,16);
        int match=1;
        for(size_t i=1;i<=filters;i++) {
            lua_rawgeti(L,8,(lua_Integer)i);
            lua_getfield(L,-1,"field");
            lua_rawget(L,16);
            lua_getfield(L,-2,"value");
            match=lua_rawequal(L,-1,-2);
            lua_pop(L,3);
            if(!match) break;
        }
        if(!match) { lua_pop(L,1); continue; }
        if(!lua_isnil(L,7)) {
            lua_pushvalue(L,7);
            lua_rawget(L,-2);
            lua_replace(L,-2);
            if(lua_isnil(L,-1)) return luaL_error(L,"PERSIST.NIL_RESULT");
        }
        lua_rawseti(L,12,++returned);
    }
    lua_settop(L,12);
    lua_pushinteger(L,(lua_Integer)visited);
    lua_pushinteger(L,(lua_Integer)decoded);
    lua_pushinteger(L,(lua_Integer)primary);
    return 4;
}

/* One reusable Item and the caller's result table. Preflight ID types before
 * allocating any results so a mixed batch can use the ordinary key path. */
static int get_many(lua_State *L) {
    Store *s=handle(L);
    unsigned generation=s->generation;
    size_t len;
    const char *prefix=luaL_checklstring(L,2,&len);
    luaL_argcheck(L,len==3 && prefix[0]=='r',2,"primary key");
    luaL_checktype(L,3,LUA_TTABLE);
    lua_Integer count=luaL_checkinteger(L,4);
    luaL_argcheck(L,count>=0 && count<=256,4,"batch size");
    luaL_argcheck(L,lua_tocfunction(L,5)==compact_decode,5,"compact decoder");
    if(!s->tree || s->active!=1) return luaL_error(L,"PERSIST.EXPIRED");
    for(lua_Integer i=1;i<=count;i++){
        lua_rawgeti(L,3,i);
        lua_Integer id=lua_tointeger(L,-1);
        if(!lua_isinteger(L,-1) || id<INT32_MIN || id>INT32_MAX) return 0;
        lua_pop(L,1);
    }
    lua_settop(L,5);
    for(int i=1;i<=3;i++)
        if(!lua_getupvalue(L,5,i)) return luaL_error(L,"PERSIST.FIELDS");
    CompactLayout layout=compact_layout(L,6,7,8);
    lua_createtable(L,(int)count,0);
    int found=0,bytes=0;
    Item r;
    memcpy(r.key,prefix,3);
    r.key[3]='i';
    r.n=8;
    for(lua_Integer i=1;i<=count;i++) {
        if(!s->tree || s->active!=1 || s->generation!=generation) return luaL_error(L,"PERSIST.EXPIRED");
        lua_rawgeti(L,3,i);
        lua_Integer id=lua_tointeger(L,-1);
        if(!lua_isinteger(L,-1) || id<INT32_MIN || id>INT32_MAX) return 0;
        store_be(r.key+4,(uint32_t)id^0x80000000u,4);
        int rc=tree_find(s->tree,&r,0,0);
        if(rc<0) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.READ"));
        lua_createtable(L,0,rc?3:2);
        lua_pushvalue(L,-2); lua_setfield(L,-2,"id");
        lua_pushboolean(L,rc); lua_setfield(L,-2,"found");
        if(rc){
            found++;
            bytes+=r.m;
            decode_row(L,r.value,r.m,NULL,&layout,10,0,0);
            lua_setfield(L,-2,"value");
        }
        lua_remove(L,-2);
        lua_rawseti(L,9,i);
    }
    lua_pushinteger(L,found);
    lua_pushinteger(L,bytes);
    return 3;
}
