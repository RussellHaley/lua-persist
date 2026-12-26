const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict')
const html=fs.readFileSync('explorer.html','utf8')
const elements={}
const context={document:{getElementById:id=>elements[id]??={selectedOptions:[{text:'metric'}]}}}
let count=0
for (const [,name,body] of html.matchAll(/<select id=(\w+)>(.*?)<\/select>/gs)){
 const el=context.document.getElementById(name)
 el.options=Array.from(body.matchAll(/option value=(\w+)/g),m=>m[1])
 el.value=el.options[0]
}
vm.runInNewContext(html.split('<script>')[1].split('</script>')[0],context)
for(const size of elements.size.options)for(const op of elements.op.options)for(const stat of elements.stat.options){
 elements.size.value=size;elements.op.value=op;elements.stat.value=stat
 elements.op.onchange()
 assert.equal((elements.rows.innerHTML.match(/<div>/g)||[]).length,7)
 assert.equal((elements.trials.innerHTML.match(/<td>/g)||[]).length,56)
 assert(!/undefined|NaN/.test(elements.rows.innerHTML+elements.trials.innerHTML+elements.note.textContent))
 count++
}
assert.equal(count,84)
console.log('PASS',count,'selector states')
