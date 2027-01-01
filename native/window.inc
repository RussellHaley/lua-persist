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
        lua_pushvalue(L,5);
        lua_pushlstring(L,(const char *)r.value+offset,r.m-offset);
        push_primary_id(L,&r);
        lua_pushvalue(L,6);
        lua_call(L,3,1);
        if(lua_isnil(L,-1)) return luaL_error(L,"PERSIST.NIL_RESULT");
        if(single) return 1;
        lua_rawseti(L,7,i+1);
    }
    return single?0:1;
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
    lua_settop(L,11);
    lua_createtable(L,(int)count,0);
    for(int i=1;i<=3;i++)
        if(!lua_getupvalue(L,6,i)) return luaL_error(L,"PERSIST.FIELDS");
    CompactLayout layout=compact_layout(L,13,14,15);
    Item r;
    TreeCursor cursor={0};
    memcpy(r.key,reverse?high:low,reverse?highlen:lowlen);
    r.n=(int)(reverse?highlen:lowlen);
    lua_Unsigned visited=0,decoded=0;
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
        rc=tree_find(s->tree,&r,0,0);
        if(rc!=1) return luaL_error(L,"%s",rc?tree_cause(s->tree,"PERSIST.READ"):"PERSIST.STALE_INDEX");
        decoded+=(lua_Unsigned)r.m;
        push_primary_id(L,&r);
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
    return 3;
}

/* Decode one compact primary row for get_many. `id` holds the item's integer id,
 * `names` the field-name array, and `strslots` a 64-slot stack anchor block for
 * per-call long-string value deduplication (Lua strings compare by content). */
static int decode_many_row(lua_State *L,const unsigned char *raw,size_t len,
        const CompactLayout *layout,int id,int idkey,int names,int strbase,
        const char **up,uint32_t *ul,uint8_t *ub,int *nunique) {
    size_t count=layout->count,pos=9;
    const unsigned char *types=layout->types;
    if(len<9 || raw[0]!=layout->version) return luaL_error(L,"PERSIST.FORMAT");
    uint32_t rev=load_be(raw+1,4),present=load_be(raw+5,2),bits=load_be(raw+7,2);
    if(!rev || rev>INT32_MAX || (present>>count) || (bits&~present)) return luaL_error(L,"PERSIST.FORMAT");
    lua_createtable(L,0,(int)(1+__builtin_popcount(present)));
    int result=lua_gettop(L);
    lua_pushvalue(L,idkey); lua_pushvalue(L,id); lua_rawset(L,result);
    for(size_t i=0;i<count;i++){
        unsigned bit=1u<<i;
        int kind=types[i]&127;
        if(!(present&bit)){if(!(types[i]&128)) return luaL_error(L,"PERSIST.FORMAT");continue;}
        if(kind!='b' && (bits&bit)) return luaL_error(L,"PERSIST.FORMAT");
        lua_rawgeti(L,names,(lua_Integer)i+1);
        if(kind=='b'){
            lua_pushboolean(L,(bits&bit)!=0);
        } else if(kind=='i'){
            if(len-pos<4) return luaL_error(L,"PERSIST.FORMAT");
            lua_pushinteger(L,(int32_t)load_be(raw+pos,4));
            pos+=4;
        } else if(kind=='d'){
            if(len-pos<8) return luaL_error(L,"PERSIST.FORMAT");
            double encoded=load_float64(raw+pos);
            if(sizeof(lua_Number)==sizeof(float) && isfinite(encoded) &&
                (encoded>FLT_MAX || encoded< -FLT_MAX))
                return luaL_error(L,"PERSIST.FLOAT_RANGE");
            lua_Number value=(lua_Number)encoded;
            if(sizeof(lua_Number)<sizeof(double) && encoded==encoded && (double)value!=encoded)
                return luaL_error(L,"PERSIST.FLOAT_RANGE");
            lua_pushnumber(L,value);
            pos+=8;
        } else {
            if(len-pos<2) return luaL_error(L,"PERSIST.FORMAT");
            size_t n=load_be(raw+pos,2);pos+=2;
            if(n>len-pos) return luaL_error(L,"PERSIST.FORMAT");
            const char *data=(const char *)raw+pos;
            int slot=-1;
            uint32_t b=0;
            if(n>40){
                uint32_t h1,h2;
                memcpy(&h1,data,4); memcpy(&h2,data+n-4,4);
                b=(h1*2654435761u)^(h2*2246822519u)^(uint32_t)n;
                b&=63u;
                int u=ub[b];
                if(u && ul[u-1]==n && !memcmp(up[u-1],data,n)) slot=strbase+u-1;
            }
            if(slot>=0) lua_pushvalue(L,slot);
            else {
                lua_pushlstring(L,data,n);
                if(n>40 && *nunique<64){
                    int u=++(*nunique);
                    up[u-1]=lua_tostring(L,-1);
                    ul[u-1]=(uint32_t)n;
                    ub[b]=(uint8_t)u;
                    lua_copy(L,-1,strbase+u-1);
                }
            }
            pos+=n;
        }
        lua_rawset(L,result);
    }
    if(pos!=len) return luaL_error(L,"PERSIST.FORMAT");
    return 1;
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
    int32_t ids[256];
    for(lua_Integer i=1;i<=count;i++){
        lua_rawgeti(L,3,i);
        lua_Integer id=lua_tointeger(L,-1);
        if(!lua_isinteger(L,-1) || id<INT32_MIN || id>INT32_MAX) { lua_pop(L,1); return 0; }
        ids[i-1]=(int32_t)id;
        lua_pop(L,1);
    }
    lua_settop(L,5);
    for(int i=1;i<=3;i++)
        if(!lua_getupvalue(L,5,i)) return luaL_error(L,"PERSIST.FIELDS");
    CompactLayout layout=compact_layout(L,6,7,8);
    /* Pre-intern field names once: lua_setfield would re-hash each name per row. */
    lua_pushliteral(L,"id");        /* stack 9 */
    lua_pushliteral(L,"found");     /* stack 10 */
    lua_pushliteral(L,"value");     /* stack 11 */
    lua_createtable(L,(int)count,0);/* stack 12: result array */
    luaL_checkstack(L,160,"getMany batch");
    lua_settop(L,77);               /* reserve 14..77 for up to 64 unique strings */
    const char *up[64];
    uint32_t ul[64];
    uint8_t ub[64]={0};
    int nunique=0;
    int found=0,bytes=0;
    Item r;
    memcpy(r.key,prefix,3);
    r.key[3]='i';
    r.n=8;
    for(lua_Integer i=1;i<=count;i++) {
        if(!s->tree || s->active!=1 || s->generation!=generation) return luaL_error(L,"PERSIST.EXPIRED");
        lua_settop(L,77);
        lua_pushinteger(L,ids[i-1]);/* stack 78: id value */
        store_be(r.key+4,(uint32_t)ids[i-1]^0x80000000u,4);
        int rc=tree_find(s->tree,&r,0,0);
        if(rc<0) return luaL_error(L,"%s",tree_cause(s->tree,"PERSIST.READ"));
        lua_createtable(L,0,rc?3:2);/* stack 79: item result */
        lua_pushvalue(L,9); lua_pushvalue(L,78); lua_rawset(L,79);
        lua_pushvalue(L,10); lua_pushboolean(L,rc); lua_rawset(L,79);
        if(rc){
            found++;
            bytes+=r.m;
            lua_pushvalue(L,11);    /* stack 80: "value" key */
            decode_many_row(L,r.value,r.m,&layout,78,9,7,14,up,ul,ub,&nunique);
            lua_rawset(L,79);
        }
        lua_rawseti(L,12,i);
    }
    lua_pushvalue(L,12);
    lua_pushinteger(L,found);
    lua_pushinteger(L,bytes);
    return 3;
}
