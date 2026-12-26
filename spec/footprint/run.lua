local root=arg[6].."/"
package.path=root.."?.lua;"..root.."?/init.lua"
collectgarbage("generational")
dofile(arg[7])
