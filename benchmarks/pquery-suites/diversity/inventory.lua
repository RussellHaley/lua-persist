-- Inventory suite. The caller supplies a fresh copy for each write trial.
return function(c, op, n, stats, db, phase)
    local stock, products, transfers = c.stock, c.products, c.transfers
    local function discontinued()
        return stock:where("productId", products:where("discontinued", true))
    end
    if phase == "write" then
        if op == "delete20_autocommit" then
            for i = 1, 20 do stock:delete(i) end
        elseif op == "delete20_transaction" then
            db:transaction(function()
                for i = 1, 20 do stock:delete(i) end
            end)
        elseif op == "delete_many_query_first" then
            local q = stock:where("quantity", 0)
            assert(stock:deleteMany(q) == 20)
        elseif op == "delete_many_write_first" then
            assert(stock:deleteMany():where("quantity", 0):execute() == 20)
        elseif op == "update_many_related" then
            assert(stock:updateMany(discontinued(), {quantity=50}) == 20)
        elseif op == "update_many_related_rollback" then
            local ok, err = pcall(function()
                db:transaction(function()
                    assert(stock:updateMany(discontinued(), {quantity=50}) == 20)
                    error("INVENTORY_ROLLBACK")
                end)
            end)
            assert(not ok and tostring(err):find("INVENTORY_ROLLBACK", 1, true))
        elseif op=="update_many_write_first" then
            assert(stock:updateMany({quantity=50}):where("productId", products:where("discontinued",true)):execute()==20)
        elseif op=="transfer_rollback" or op=="transfer_commit" then
            local function move()
                stock:update(21, {quantity=stock:get(21).quantity-1})
                transfers:update(1, {units=transfers:get(1).units+1})
                if op=="transfer_rollback" then error("ROLLBACK_TEST") end
            end
            if op=="transfer_commit" then db:transaction(move)
            else
                local ok,err=pcall(function() db:transaction(move) end)
                assert(not ok and tostring(err):find("ROLLBACK_TEST",1,true))
            end
        elseif op=="restock_insert_query" or op=="restock_insert_write_first" then
            local function restock(row)
                return {id=n+row.id, productId=row.productId, warehouseId=row.warehouseId,
                        units=25, restock=true}
            end
            if op=="restock_insert_query" then
                assert(transfers:insertMany(stock:where("quantity",0),restock)==20)
            else
                assert(transfers:insertMany(restock):from(stock:where("quantity", 0)):execute()==20)
            end
        else
            error("unknown inventory write: " .. op)
        end
        return
    end

    local function collect(q, fields)
        if stats then q = stats(q) end
        local out = {}
        local _, work = q:each(function(row)
            for _, field in ipairs(fields) do out[#out+1] = row[field] end
        end)
        return out, work
    end
    if op == "stock_by_product" then
        return collect(stock:where("productId", 10):orderBy("id"), {"id","quantity"})
    elseif op == "stock_by_warehouse" then
        return collect(stock:where("warehouseId", 2):between("id", 1, 80):orderBy("id"), {"id"})
    elseif op == "stock_compound" then
        return collect(stock:where("productId", 10):where("warehouseId", 2):orderBy("id"), {"id"})
    elseif op == "discontinued_stock" then
        return collect(discontinued():orderBy("id"), {"id"})
    elseif op:find("^delete") then
        local q = stock:between("id", 1, 20)
        if stats then q = stats(q) end
        local count, sum = 0, 0
        local _, work = q:each(function(row)
            count, sum = count+1, sum+row.quantity
        end)
        return {count,sum}, work
    elseif op:find("^update") then
        return collect(discontinued():orderBy("id"), {"id","quantity"})
    elseif op=="stock_primary" then return {stock:get(40).quantity}
    elseif op=="transfer_rollback" or op=="transfer_commit" then
        return {stock:get(21).quantity, transfers:get(1).units}
    elseif op=="restock_insert_query" or op=="restock_insert_write_first" then
        return collect(transfers:where("restock", true):orderBy("id"),
                       {"id","productId","warehouseId","units"})
    end
    error("unknown inventory read: " .. op)
end
