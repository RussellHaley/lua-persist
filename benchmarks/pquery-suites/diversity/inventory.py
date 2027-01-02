"""Deterministic inventory workload and independent SQLite result oracle."""
import sqlite3


def build(n):
    assert n >= 40 and n % 4 == 0
    p = n // 4
    products = [(i, f"SKU-{i:06d}", 6 <= i <= 10) for i in range(1, p + 1)]
    warehouses = [(i, f"WH-{i}") for i in range(1, 5)]
    stock = [(i, (i-1)//4+1, (i-1)%4+1, 0 if i <= 20 else 1+i%97)
             for i in range(1, n+1)]
    transfers = [(i, i, (i-1)%4+1, 1+i%11, False) for i in range(1, p+1)]
    tables = {
        "products": ({"sku":"bytes", "discontinued":"boolean"}, ["discontinued"], products),
        "warehouses": ({"name":"bytes"}, [], warehouses),
        "stock": ({"productId":"integer", "warehouseId":"integer", "quantity":"integer"},
                  ["productId", "warehouseId", "quantity", ("productWarehouse","productId","warehouseId")], stock),
        "transfers": ({"productId":"integer", "warehouseId":"integer", "units":"integer",
                       "restock":"boolean"}, ["productId", "restock"], transfers),
    }
    cases = {}
    def add(name, sql, expected, statements=None):
        cases[name] = (sql, expected) if statements is None else (sql, expected, statements)

    add("stock_by_product", "SELECT id,quantity FROM stock WHERE productId=10 ORDER BY id",
        [v for r in stock if r[1]==10 for v in (r[0],r[3])])
    add("stock_by_warehouse", "SELECT id FROM stock WHERE warehouseId=2 AND id<=80 ORDER BY id",
        [r[0] for r in stock if r[2]==2 and r[0]<=80])
    add("stock_compound", "SELECT id FROM stock WHERE productId=10 AND warehouseId=2 ORDER BY id",
        [r[0] for r in stock if r[1]==10 and r[2]==2])
    add("discontinued_stock", "SELECT id FROM stock WHERE productId IN (SELECT id FROM products WHERE discontinued=1) ORDER BY id",
        [r[0] for r in stock if 6<=r[1]<=10])
    delete_check = "SELECT count(*),coalesce(sum(quantity),0) FROM stock WHERE id<=20"
    deletes = [f"DELETE FROM stock WHERE id={i}" for i in range(1,21)]
    for name in ("delete20_autocommit", "delete20_transaction"):
        add(name, delete_check, [0,0], deletes)
    for name in ("delete_many_query_first", "delete_many_write_first"):
        add(name, delete_check, [0,0], ["DELETE FROM stock WHERE quantity=0"])
    update_sql = "UPDATE stock SET quantity=50 WHERE productId IN (SELECT id FROM products WHERE discontinued=1)"
    update_check = "SELECT id,quantity FROM stock WHERE productId BETWEEN 6 AND 10 ORDER BY id"
    changed = [v for r in stock if 6<=r[1]<=10 for v in (r[0],50)]
    original = [v for r in stock if 6<=r[1]<=10 for v in (r[0],r[3])]
    add("update_many_related", update_check, changed, [update_sql])
    add("update_many_related_rollback", update_check, original, [update_sql])
    restock_sql = (f"INSERT INTO transfers(id,productId,warehouseId,units,restock) "
                   f"SELECT {n}+id,productId,warehouseId,25,1 FROM stock WHERE quantity=0")
    add("restock_insert_query", f"SELECT id,productId,warehouseId,units FROM transfers WHERE id>{n} ORDER BY id",
        [v for r in stock if r[3]==0 for v in (n+r[0],r[1],r[2],25)], [restock_sql])
    cases["restock_insert_write_first"]=cases["restock_insert_query"]
    cases["update_many_write_first"]=cases["update_many_related"]
    cases["stock_primary"]=("SELECT quantity FROM stock WHERE id=40",[stock[39][3]])
    check = "SELECT (SELECT quantity FROM stock WHERE id=21),(SELECT units FROM transfers WHERE id=1)"
    moves = ["UPDATE stock SET quantity=quantity-1 WHERE id=21", "UPDATE transfers SET units=units+1 WHERE id=1"]
    add("transfer_rollback",check,[stock[20][3],transfers[0][3]],moves)
    add("transfer_commit",check,[stock[20][3]-1,transfers[0][3]+1],moves)
    return tables, cases


def validate(n):
    tables, cases = build(n)
    schema = sqlite3.connect(":memory:")
    kinds = {"integer":"INTEGER","boolean":"INTEGER","bytes":"TEXT"}
    for name,(fields,indexes,rows) in tables.items():
        columns = ",".join(f"{field} {kinds[kind]} NOT NULL" for field,kind in fields.items())
        schema.execute(f"CREATE TABLE {name}(id INTEGER PRIMARY KEY,{columns})")
        schema.executemany(f"INSERT INTO {name} VALUES({','.join('?' for _ in range(len(fields)+1))})", rows)
        for idx in indexes:
            cols = (idx,) if isinstance(idx,str) else idx[1:]
            schema.execute(f"CREATE INDEX {name}_{cols[0]} ON {name}({','.join(cols)})") if isinstance(idx,str) else schema.execute(f"CREATE INDEX {name}_{idx[0]} ON {name}({','.join(cols)})")
    schema.commit()
    for name,case in cases.items():
        sql,expected,*writes = case
        if writes:
            schema.execute("BEGIN")
            for statement in writes[0]:
                schema.execute(statement)
            if "rollback" in name:
                schema.rollback()
            else:
                schema.commit()
        actual = [v for row in schema.execute(sql) for v in row]
        assert actual==expected, (name,actual,expected)
        # Restore the seed after each write for independent trials.
        if writes and "rollback" not in name:
            for table in reversed(tables):
                schema.execute(f"DELETE FROM {table}")
            for table,(fields,_,rows) in tables.items():
                schema.executemany(f"INSERT INTO {table} VALUES({','.join('?' for _ in range(len(fields)+1))})", rows)
            schema.commit()
    schema.close()


if __name__ == "__main__":
    for size in (1000,10000,100000):
        validate(size)
        print(size, "verified")
