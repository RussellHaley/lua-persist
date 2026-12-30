"""Deterministic retail fixtures and independent SQLite result definitions."""
from collections import Counter, defaultdict
from itertools import islice


def build(n):
    nc, np = max(20, n // 5), max(20, n // 4)
    customers = [(i, "region" + str(i % 5)) for i in range(1, nc + 1)]
    products = [(i, 100 + (i * 37) % 900) for i in range(1, np + 1)]
    orders = [(i, 1 + (i * 17) % nc, i % 7) for i in range(1, n + 1)]
    items = []
    for i in range(1, n + 1):
        for j in range(1 + (i % 3 == 0)):
            items.append((len(items) + 1, i, 1 + (i * 13 + j * 29) % nc, 1 + (i + j) % 4, orders[i - 1][1]))
    payments = [(i, i, i % 5 != 0, 100 + (i * 31) % 1000)
                for i in range(1, n + 1) if i % 4 != 0]
    tables = {
        "customers": ({"region": "bytes"}, ["region"], customers),
        "products": ({"price": "integer"}, [], products),
        "orders": ({"customerId": "integer", "statusCode": "integer"}, ["customerId"], orders),
        "items": ({"orderId": "integer", "productId": "integer", "quantity": "integer", "customerId": "integer"},
                  ["orderId", "productId"], items),
        "payments": ({"orderId": "integer", "successful": "boolean", "amount": "integer"},
                     ["orderId", "successful", ("orderSuccess","orderId","successful")], payments),
    }
    def flat(rows):
        return [x for row in rows for x in row]
    revenue = Counter()
    successful = set()
    for _, oid, ok, amount in payments:
        if ok:
            successful.add(oid)
            revenue[orders[oid - 1][1]] += amount
    fanout = Counter(row[1] for row in items)
    purchased = {row[2] for row in items}
    cases = {
        "joined_cart": (
            "SELECT o.id,c.id,i.id,p.id FROM items i JOIN customers c ON c.id=i.customerId "
            "JOIN orders o ON i.orderId=o.id JOIN products p ON p.id=i.productId ORDER BY i.id LIMIT 20",
            flat((oid, orders[oid - 1][1], iid, pid) for iid, oid, pid, _, _ in items[:20])),
        "unpaid_orders": (
            "SELECT id FROM orders WHERE NOT EXISTS (SELECT 1 FROM payments p WHERE p.orderId=orders.id AND p.successful=1) ORDER BY id LIMIT 20",
            list(islice((i for i in range(1, n + 1) if i not in successful), 20))),
        "customer_revenue": (
            "SELECT o.customerId,SUM(p.amount) FROM orders o JOIN payments p ON p.orderId=o.id WHERE p.successful=1 GROUP BY o.customerId ORDER BY o.customerId LIMIT 20",
            flat(sorted(revenue.items())[:20])),
        "order_fanout": (
            "SELECT orderId,COUNT(*) FROM items GROUP BY orderId ORDER BY orderId LIMIT 20",
            flat(sorted(fanout.items())[:20])),
        "unpurchased_products": (
            "SELECT id FROM products WHERE NOT EXISTS (SELECT 1 FROM items i WHERE i.productId=products.id) ORDER BY id LIMIT 20",
            list(islice((i for i in range(1, np + 1) if i not in purchased), 20))),
    }
    return tables, cases
