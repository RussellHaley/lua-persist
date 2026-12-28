#include "sensitive.h"

#include <assert.h>
#include <limits.h>
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>
#include <string.h>

#include "sensitive_arena.inc"

typedef struct {
    lp_sensitive_session *session;
    int64_t grant;
    uint32_t operation;
    lp_sensitive_value argument, value;
    lp_sensitive_outcome outcome;
    lp_sensitive_code code;
} Call;

size_t lp_sensitive_alignment(void) { return ALIGNMENT; }

const char *lp_sensitive_gc_mode(lua_State *L) {
    void *context = NULL;
    if (!L || lua_getallocf(L, &context) != arena_alloc) return NULL;
    lp_sensitive_session *s = context;
    /* lua_newstate creates the only authorized root. A child coroutine uses
     * the same allocator and is admitted to the same isolated arena. */
    if (!s || !s->state || !s->memory || s->retiring) return NULL;
    return s->options.gc == LP_SENSITIVE_GENERATIONAL ? "generational" : "incremental";
}

lp_sensitive_usage lp_sensitive_get_usage(const lp_sensitive_session *s) {
    if (!s) return (lp_sensitive_usage){0};
    if (!s->memory) return s->usage;
    return arena_usage(&s->allocator);
}

/* Only collect at a protected boundary. Lua may run finalizers here, so
 * keep the session busy and check retirement before publishing a result.
 * The watermarks leave room for stack growth, where Lua cannot collect. */
static void pace(lua_State *L, Arena *a, int opened) {
    size_t free_bytes=arena_available(a);
    if (opened || free_bytes < 44u*1024u) {
        lua_gc(L,LUA_GCCOLLECT);
        ++a->full_collections;
    } else if (free_bytes < 256u*1024u) {
#if LUA_VERSION_NUM >= 505
        lua_gc(L,LUA_GCSTEP,(size_t)0);
#else
        lua_gc(L,LUA_GCSTEP,0);
#endif
        ++a->gc_steps;
    }
}

static int bootstrap(lua_State *L) {
    lp_sensitive_session *s = lua_touserdata(L, 1);
    static const luaL_Reg libs[] = {
        {"_G", luaopen_base}, {"table", luaopen_table}, {"math", luaopen_math},
        {"string", luaopen_string}, {"utf8", luaopen_utf8}, {"coroutine", luaopen_coroutine},
        {NULL, NULL}
    };
    for (const luaL_Reg *lib = libs; lib->name; lib++) {
        luaL_requiref(L, lib->name, lib->func, 1);
        lua_pop(L, 1);
    }
    static const char *const blocked[] = {"load", "loadfile", "dofile", "print",
        "warn", "collectgarbage", NULL};
    for (const char *const *p = blocked; *p; p++) {
        lua_pushnil(L);
        lua_setglobal(L, *p);
    }
    if (s->options.gc == LP_SENSITIVE_GENERATIONAL) lua_gc(L, LUA_GCGEN, 0, 0);
    else lua_gc(L, LUA_GCINC, 0, 0, 0);

    lua_pushcfunction(L, s->options.bootstrap);
    lua_pushlightuserdata(L, s->options.context);
    lua_call(L, 1, 2);
    luaL_checktype(L, 2, LUA_TTABLE);
    luaL_checktype(L, 3, LUA_TFUNCTION);
    lua_getfield(L, 2, "capabilities");
    lua_pushvalue(L, 2);
    lua_call(L, 1, 1);
    luaL_checktype(L, -1, LUA_TTABLE);
    lua_getfield(L, -1, "securityProfile");
    if (lua_type(L, -1) != LUA_TSTRING || strcmp(lua_tostring(L, -1), "sensitive"))
        return luaL_error(L, "sensitive provider required");
    lua_pop(L, 1);
    lua_getfield(L, -1, "gcMode");
    const char *mode = lp_sensitive_gc_mode(L);
    if (!mode || lua_type(L, -1) != LUA_TSTRING || strcmp(lua_tostring(L, -1), mode))
        return luaL_error(L, "sensitive collector mismatch");
    lua_pop(L, 2);
    lua_getfield(L, 2, "retire");
    luaL_checktype(L, -1, LUA_TFUNCTION);
    lua_pop(L, 1);
    lua_getfield(L, 2, "request");
    luaL_checktype(L, -1, LUA_TFUNCTION);
    lua_pop(L, 1);
    pace(L, &s->allocator, 1);
    return 2;
}

static int close_owner(lua_State *L) {
    lp_sensitive_session *s = lua_touserdata(L, 1);
    lua_getfield(L, 2, "retire");
    lua_pushvalue(L, 2);
    lua_call(L, 1, 2);
    if (lua_type(L, 3) != LUA_TBOOLEAN || lua_type(L, 4) != LUA_TTABLE)
        return luaL_error(L, "invalid retirement reply");
    lp_sensitive_retirement status = {0};
    lua_getfield(L, 4, "closed");
    luaL_checktype(L, -1, LUA_TBOOLEAN);
    status.owner_closed = lua_toboolean(L, -1);
    lua_pop(L, 1);
    lua_getfield(L, 4, "checked");
    luaL_checktype(L, -1, LUA_TBOOLEAN);
    status.checked = lua_toboolean(L, -1);
    lua_pop(L, 1);
    lua_getfield(L, 4, "flags");
    lua_Integer flags = luaL_checkinteger(L, -1);
    if (flags < 0 || flags > INT_MAX) return luaL_error(L, "invalid close flags");
    status.flags = (int)flags;
    lua_pop(L, 1);
    lua_getfield(L, 4, "reconcile");
    luaL_checktype(L, -1, LUA_TBOOLEAN);
    status.reconcile = s->retirement.reconcile || lua_toboolean(L, -1) ||
        !status.owner_closed || status.flags != 0;
    lua_pop(L, 1);
    s->retirement = status;
    s->retirement_code = lua_toboolean(L, 3) && status.owner_closed &&
        status.checked && !status.flags && !status.reconcile ? LP_SENSITIVE_OK : LP_SENSITIVE_FAILED;
    return 0;
}

static void finish(lp_sensitive_session *s) {
    lua_State *L = s->state;
    if (s->ready) {
        assert(L);
        int checked = lua_checkstack(L, 3);
        if (checked) {
            lua_pushcfunction(L, close_owner);
            lua_pushlightuserdata(L, s);
            lua_pushvalue(L, 1);
            checked = lua_pcall(L, 2, 0, 0) == LUA_OK;
        }
        if (!checked) {
            s->retirement_code = LP_SENSITIVE_FAILED;
            s->retirement.reconcile = 1;
        }
    }
    if (L) lua_close(L);
    s->usage = lp_sensitive_get_usage(s);
    s->retirement.state_closed = 1;
    if (s->usage.live) {
        s->retirement_code = LP_SENSITIVE_FAILED;
        s->retirement.reconcile = 1;
    }
    wipe(s->memory, s->memory_bytes);
    s->memory = NULL;
    s->allocator = (Arena){0};
    s->state = NULL;
    s->ready = 0;
    s->terminal = 1;
}

lp_sensitive_code lp_sensitive_retire(lp_sensitive_session *s, lp_sensitive_retirement *status) {
    if (status) *status = (lp_sensitive_retirement){0};
    if (!s || (!s->memory && !s->terminal)) return LP_SENSITIVE_INVALID;
    s->retiring = 1;
    if (s->running) return LP_SENSITIVE_BUSY;
    if (!s->terminal) {
        s->running = 1;
        finish(s);
        s->running = 0;
    }
    if (status) *status = s->retirement;
    return s->retirement_code;
}

static int valid_options(const lp_sensitive_session *s, const void *memory, size_t bytes,
    const lp_sensitive_options *options) {
    uintptr_t at = (uintptr_t)memory, descriptor = (uintptr_t)s;
    return s && !s->state && !s->memory && !s->terminal && !s->running &&
        options && options->authorize && options->bootstrap &&
        (options->gc == LP_SENSITIVE_INCREMENTAL || options->gc == LP_SENSITIVE_GENERATIONAL) &&
        options->opening_grant > 0 && (uint64_t)options->opening_grant <= (uint64_t)LUA_MAXINTEGER &&
        memory && bytes >= LP_SENSITIVE_MIN_ARENA && bytes <= UINT_MAX &&
        at % ALIGNMENT == 0 && bytes % ALIGNMENT == 0 && at <= UINTPTR_MAX - bytes &&
        (at + bytes <= descriptor || descriptor + sizeof(*s) <= at);
}

lp_sensitive_code lp_sensitive_open(lp_sensitive_session *s, void *arena, size_t bytes,
    const lp_sensitive_options *options) {
    if (!valid_options(s, arena, bytes, options)) return LP_SENSITIVE_INVALID;

    s->options = *options;
    s->memory = arena;
    s->memory_bytes = bytes;
    s->running = 1;
    s->retirement_code = LP_SENSITIVE_FAILED;
    wipe(arena, bytes);
    arena_init(&s->allocator, arena, (unsigned)bytes);

    lp_sensitive_code code = LP_SENSITIVE_FAILED;
    lp_sensitive_value empty = {0};
    if (s->options.authorize(s->options.context, LP_SENSITIVE_OPEN,
            s->options.opening_grant, 0, &empty, NULL) != 1 || s->retiring) {
        code = LP_SENSITIVE_DENIED;
    } else {
#if LUA_VERSION_NUM >= 505
        s->state = lua_newstate(arena_alloc, s, s->options.lua_seed);
#else
        s->state = lua_newstate(arena_alloc, s);
#endif
        if (s->state) {
            lua_State *L = s->state;
            lua_pushcfunction(L, bootstrap);
            lua_pushlightuserdata(L, s);
            if (lua_pcall(L, 1, 2, 0) != LUA_OK)
                s->retirement.reconcile = 1;
            else {
                s->ready = 1;
                if (s->retiring || s->options.authorize(s->options.context,
                        LP_SENSITIVE_OPEN, s->options.opening_grant, 0, &empty, NULL) != 1 || s->retiring)
                    code = LP_SENSITIVE_DENIED;
                else code = LP_SENSITIVE_OK;
            }
        }
    }
    s->running = 0;
    if (code != LP_SENSITIVE_OK) lp_sensitive_retire(s, NULL);
    return code;
}

static int copy_argument(lp_sensitive_value *to, const lp_sensitive_value *from) {
    if (!from) return 1;
    switch (from->kind) {
    case LP_SENSITIVE_NIL: break;
    case LP_SENSITIVE_BOOLEAN: to->value.boolean = from->value.boolean != 0; break;
    case LP_SENSITIVE_INTEGER:
        if (from->value.integer < LUA_MININTEGER || from->value.integer > LUA_MAXINTEGER) return 0;
        to->value.integer = from->value.integer;
        break;
    case LP_SENSITIVE_BYTES:
        if (from->value.text.length > LP_SENSITIVE_VALUE_BYTES) return 0;
        to->value.text.length = from->value.text.length;
        memcpy(to->value.text.bytes, from->value.text.bytes, from->value.text.length);
        break;
    default: return 0;
    }
    to->kind = from->kind;
    return 1;
}

static void push_value(lua_State *L, const lp_sensitive_value *value) {
    switch (value->kind) {
    case LP_SENSITIVE_NIL: lua_pushnil(L); break;
    case LP_SENSITIVE_BOOLEAN: lua_pushboolean(L, value->value.boolean); break;
    case LP_SENSITIVE_INTEGER: lua_pushinteger(L, (lua_Integer)value->value.integer); break;
    case LP_SENSITIVE_BYTES:
        lua_pushlstring(L, (const char *)value->value.text.bytes, value->value.text.length);
        break;
    }
}

static int read_value(lua_State *L, int at, lp_sensitive_value *value) {
    switch (lua_type(L, at)) {
    case LUA_TNIL: value->kind = LP_SENSITIVE_NIL; return 1;
    case LUA_TBOOLEAN:
        value->kind = LP_SENSITIVE_BOOLEAN;
        value->value.boolean = lua_toboolean(L, at);
        return 1;
    case LUA_TNUMBER:
        if (!lua_isinteger(L, at)) return 0;
        value->kind = LP_SENSITIVE_INTEGER;
        value->value.integer = lua_tointeger(L, at);
        return 1;
    case LUA_TSTRING: {
        size_t bytes;
        const char *text = lua_tolstring(L, at, &bytes);
        if (bytes > LP_SENSITIVE_VALUE_BYTES) return 0;
        value->kind = LP_SENSITIVE_BYTES;
        value->value.text.length = bytes;
        memcpy(value->value.text.bytes, text, bytes);
        return 1;
    }
    default: return 0;
    }
}

static int invoke(lua_State *L) {
    Call *call = lua_touserdata(L, lua_upvalueindex(1));
    lua_pushvalue(L, lua_upvalueindex(2));
    lua_pushvalue(L, 1);
    lua_pushinteger(L, call->operation);
    push_value(L, &call->argument);
    lua_call(L, 3, 1);
    return 1;
}

static void dispatch_request(lua_State *L, Call *call) {
    lua_getfield(L, 2, "request");
    lua_pushvalue(L, 2);
    lua_pushinteger(L, call->grant);
    lua_pushlightuserdata(L, call);
    lua_pushvalue(L, 3);
    lua_pushcclosure(L, invoke, 2);
    lua_call(L, 3, 2);
    if (lua_type(L, 4) != LUA_TBOOLEAN) luaL_error(L, "invalid request reply");
    if (lua_toboolean(L, 4)) {
        if (!read_value(L, 5, &call->value)) luaL_error(L, "invalid result scalar");
        call->code = LP_SENSITIVE_OK;
        return;
    }
    luaL_checktype(L, 5, LUA_TTABLE);
    lua_getfield(L, 5, "certainty");
    const char *certainty = lua_type(L, -1) == LUA_TSTRING ? lua_tostring(L, -1) : "";
    if (!strcmp(certainty, "aborted")) call->outcome.certainty = LP_SENSITIVE_ABORTED;
    else if (!strcmp(certainty, "committed")) call->outcome.certainty = LP_SENSITIVE_COMMITTED;
    else if (!strcmp(certainty, "unknown")) call->outcome.certainty = LP_SENSITIVE_UNKNOWN;
    lua_pop(L, 1);
    lua_getfield(L, 5, "reconcile");
    call->outcome.reconcile = lua_toboolean(L, -1);
    lua_pop(L, 1);
    lua_getfield(L, 5, "code");
    const char *code = lua_type(L, -1) == LUA_TSTRING ? lua_tostring(L, -1) : "";
    call->code = !strcmp(code, "DENIED") ? LP_SENSITIVE_DENIED : LP_SENSITIVE_FAILED;
}

static int dispatch(lua_State *L) {
    Call *call = lua_touserdata(L, 1);
    dispatch_request(L, call);
    /* The scalar is already copied. Drop transient arguments and replies. */
    lua_settop(L, 0);
    lp_sensitive_session *s = call->session;
    if (!s->retiring) pace(L, &s->allocator, 0);
    return 0;
}

lp_sensitive_code lp_sensitive_request(lp_sensitive_session *s, int64_t grant, uint32_t operation,
    const lp_sensitive_value *argument, lp_sensitive_value *result, lp_sensitive_outcome *outcome) {
    Call call = {.session=s, .grant=grant, .operation=operation, .code=LP_SENSITIVE_INVALID};
    int valid = copy_argument(&call.argument, argument);
    if (result) wipe(result, sizeof *result);
    if (outcome) *outcome = (lp_sensitive_outcome){0};
    /* lua_Integer can be narrower than an operation identifier. */
    uint64_t integer_limit = (uint64_t)LUA_MAXINTEGER;
    if (!s || !result || !valid || grant <= 0 || (uint64_t)grant > integer_limit ||
        !operation || (uint64_t)operation > integer_limit) goto done;
    if (s->running) { call.code=LP_SENSITIVE_BUSY; goto done; }
    if (!s->ready || s->retiring) { call.code=LP_SENSITIVE_DENIED; goto done; }

    s->running = 1;
    int admitted = s->options.authorize(s->options.context, LP_SENSITIVE_ADMIT,
        grant, operation, &call.argument, NULL);
    if (admitted != 1 || s->retiring) {
        call.code=LP_SENSITIVE_DENIED;
        if (admitted < 0) s->retiring=1;
    } else if (!lua_checkstack(s->state, 4)) {
        /* No request ran. Do not push anything into an exhausted root. */
        call.code=LP_SENSITIVE_FAILED;
        s->retiring=1;
    } else {
        lua_State *L=s->state;
        lua_pushcfunction(L, dispatch);
        lua_pushlightuserdata(L, &call);
        lua_pushvalue(L, 1);
        lua_pushvalue(L, 2);
        if (lua_pcall(L, 3, 0, 0) != LUA_OK) {
            lua_pop(L, 1);
            call.code=LP_SENSITIVE_FAILED;
            call.outcome=(lp_sensitive_outcome){LP_SENSITIVE_UNKNOWN,1};
            s->retiring=1;
        } else if (call.code == LP_SENSITIVE_OK && (s->retiring ||
                   s->options.authorize(s->options.context, LP_SENSITIVE_DELIVER,
                       grant, operation, &call.argument, &call.value) != 1 || s->retiring)) {
            call.code=LP_SENSITIVE_DENIED;
            /* The SDK may have committed before the host's final check. */
            call.outcome=(lp_sensitive_outcome){LP_SENSITIVE_UNKNOWN,1};
            s->retiring=1;
        }
    }
    s->running=0;
    if (call.outcome.reconcile) s->retirement.reconcile=1;
    if (s->retiring) lp_sensitive_retire(s, NULL);

done:
    if (call.code==LP_SENSITIVE_OK) *result=call.value;
    if (outcome) *outcome=call.outcome;
    lp_sensitive_code code=call.code;
    wipe(&call, sizeof call);
    return code;
}
