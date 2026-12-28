/* Included after the generated trusted source arrays. */
#include <lauxlib.h>
#include <string.h>

static void sensitive_load_chunk(lua_State *L, int environment,
    const unsigned char *source, size_t size, const char *name) {
    if (luaL_loadbufferx(L, (const char *)source, size, name, "t") != LUA_OK)
        lua_error(L);
    lua_pushvalue(L, environment);
    if (!lua_setupvalue(L, -2, 1)) luaL_error(L, "missing trusted chunk environment");
}

static int sensitive_require(lua_State *L) {
    int environment = lua_upvalueindex(1);
    int cache = lua_upvalueindex(2);
    luaL_checktype(L, 1, LUA_TSTRING);
    lua_pushvalue(L, 1);
    lua_rawget(L, cache);
    if (!lua_isnil(L, -1)) return 1;
    lua_pop(L, 1);

    size_t length;
    const char *name = lua_tolstring(L, 1, &length);
    for (size_t i = 0; i < sizeof sensitive_modules / sizeof sensitive_modules[0]; i++) {
        const char *known = sensitive_modules[i].name;
        if (strlen(known) != length || memcmp(known, name, length)) continue;

        sensitive_load_chunk(L, environment, sensitive_modules[i].source,
            sensitive_modules[i].size, known);
        lua_call(L, 0, 1);
        /* Bound parser garbage while trusted modules initialize. Never
         * force a collection here during an active storage request. */
        if (lp_sensitive_gc_mode(L)) {
            void *context=NULL;
            lua_getallocf(L,&context);
            lp_sensitive_session *owner=context;
            if (!owner->ready && owner->allocator.free_bytes < 128u*1024u) {
                lua_gc(L,LUA_GCCOLLECT);
                owner->allocator.full_collections++;
            }
        }
        if (lua_isnil(L, -1)) return luaL_error(L, "missing trusted module value");
        lua_pushvalue(L, 1);
        lua_pushvalue(L, -2);
        lua_rawset(L, cache);
        return 1;
    }
    return luaL_error(L, "trusted Lua module unavailable");
}

/* Share a private environment and cache across only this fixture launch. */
static void sensitive_bundle_load(lua_State *L, int native) {
    native = lua_absindex(L, native);
    lua_createtable(L, 0, 1);
    int environment = lua_gettop(L);
    lua_createtable(L, 0, 1);
    lua_pushglobaltable(L);
    lua_setfield(L, -2, "__index");
    lua_setmetatable(L, environment);

    lua_pushvalue(L, environment);
    lua_createtable(L, 0, sizeof sensitive_modules / sizeof sensitive_modules[0] + 1);
    lua_pushvalue(L, native);
    lua_setfield(L, -2, "lp_native");
    lua_pushcclosure(L, sensitive_require, 2);
    lua_setfield(L, environment, "require");

    sensitive_load_chunk(L, environment, sensitive_entry, sizeof sensitive_entry, "trusted Sensitive fixture");
    lua_remove(L, environment);
}
