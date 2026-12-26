        local collection=kind=="contacts" and contacts or kind=="messages" and messages or jobs
        collection:insertMany(25,function(i,row)
            local id=(batch-1)*25+i
            row.id=id
            if kind=="contacts" then row.phone=1000000+id row.name="Person "..id
            elseif kind=="messages" then
                row.stamp=id row.peer=id%nc row.body=bodies[id%64] row.read=false
            else row.source=id row.kind="refresh" end
        end)
