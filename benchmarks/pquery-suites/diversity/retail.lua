return function(c, op, n, stats)
    local q
    if op=="joined_cart" then
        q=c.items:orderBy("id"):join(c.orders,"orderId")
            :join(c.customers,"customerId"):join(c.products,"productId")
            :select(function(item,o,customer,product) return {o.id,customer.id,item.id,product.id} end):take(20)
    elseif op=="unpaid_orders" then
        q=c.orders:whereNot("id",c.payments:where("successful",true),"orderId"):select("id"):take(20)
    elseif op=="customer_revenue" then
        q=c.orders:orderBy("customerId"):join(c.payments:where("successful",true),"id","orderId")
            :select(function(o,p) return {o.customerId,p.amount} end)
    elseif op=="order_fanout" then
        q=c.items:orderBy("orderId")
    elseif op=="unpurchased_products" then
        q=c.products:whereNot("id",c.items,"productId"):select("id"):take(20)
    else error(op) end
    if stats then q=stats(q) end
    local out={}
    if op=="customer_revenue" then
        local totals={}
        local _,s=q:each(function(row)
            if not totals[row[1]] and #out==40 then return false end
            if not totals[row[1]] then out[#out+1],out[#out+2]=row[1],0 end
            totals[row[1]]=(totals[row[1]] or 0)+row[2]
        end)
        for i=1,#out,2 do out[i+1]=totals[out[i]] end
        return out,s
    elseif op=="order_fanout" then
        local _,s=q:eachCountBy("orderId",function(id,count)
            out[#out+1],out[#out+2]=id,count
            return #out<40
        end)
        return out,s
    elseif op=="joined_cart" then
        local _,s=q:each(function(row)
            for i=1,#row do out[#out+1]=row[i] end
        end)
        return out,s
    end
    return q:toTable()
end
