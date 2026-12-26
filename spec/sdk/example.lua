local p=require("persist")
local db=p.open(nil,{scope="demo"})
local threads=db:collection("threads",{indexes={
    "peer",{name="inbox",fields={"account","archived","activity"}}
}})
threads:insertMany(36,function(i,r)
    r.id,r.peer,r.account=i,i*10,1
    r.archived,r.activity,r.unread=false,i//3,i%2==1
end)
local inbox=threads:where("account",1):where("archived",false)
    :orderByDescending("activity"):thenByDescending("id")
    :select({"id","peer","activity","unread"})
    :requireIndex():requireBounded(64):withStats()
local first=inbox:page(12)
local second=inbox:after(first.next):page(12)
local back=inbox:before(second.previous):page(12)
assert(first.rows[1].id==36 and second.rows[1].id==24)
assert(back.rows[1].id==36 and second.stats.visited==13)
local batch=threads:getMany({24,404,24})
assert(batch[1].value.peer==240 and not batch[2].found)
assert(batch[1].value~=batch[3].value)
db:close()
print("PASS inbox example")
