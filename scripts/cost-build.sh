#!/bin/bash
set -euo pipefail
mkdir -p build/cost
sed '/static int usage/i\
static int phase(lua_State *L) { lua_pushinteger(L,peak); peak=live; return 1; }
 /lua_register(L,"usage"/a\
    lua_register(L,"phase",phase);
' spec/five/runner.c >build/cost/runner.c
cc -O2 -Wall -Wextra -Werror -Ispec/five $(pkg-config --cflags lua) build/cost/runner.c $(pkg-config --libs lua) -o build/cost/runner
