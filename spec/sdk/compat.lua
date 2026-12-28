-- Preserve first-write catalog timing for this historical fixture.
local function declare(db, ...)
    return (db._declareLegacy or db.collection)(db, ...)
end
local root,mode,path,layout,phase=table.unpack(arg)
package.path=root.."/?.lua;"..root.."/?/init.lua"
package.cpath="./build/five/?.so;./build/?.so"
local p=require("persist")
local opts={provider=mode,layout=layout}
local schema={indexes={"score"}}
if layout=="binary" then schema.slot=1 schema.fields={{"score","integer"}} end
local db=p.open(path,opts)
local c=declare(db,"old",schema)
if phase=="seed" then c:insert({id=1,score=10})
elseif phase=="update" then
    assert(c:where("score",10):first().id==1)
    assert(c:orderBy("score"):requireBounded(4):page(2).rows[1].score==10)
    c:update(1,{score=15})
else assert(c:where("score",15):first().id==1) end
db:close()
