local root=(os.getenv("PHONE_ROOT") or os.getenv("HOME").."/feature-phone/software").."/services/platform/"
package.path="./?.lua;./?/init.lua;"..root.."?.lua"
package.cpath="build/rc3/?.so;build/?.so"
records=require("fixture")(arg[1])
-- Synthetic test VM only. Supply the lease explicitly to the new adapter.
local adapter=require("protected_provider")
testProtected={open=function(path,opts) return adapter.open(path,opts,records) end}
local report=usage
usage=function(...)
    if meter then
        local bytes,live,peak=meter()
        print("NATIVE",bytes,live,peak)
    end
    report(...)
end
return root
