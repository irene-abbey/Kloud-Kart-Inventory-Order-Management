-- tests.sql
-- Checks that 01_schema_changes.sql and 02_place_order.sql do what they claim.
-- Run after load.sql, 01_schema_changes.sql and 02_place_order.sql.
-- Each test states its expected result in a comment.
-- Safe to run again: tests that write are wrapped in BEGIN ... ROLLBACK, so no
-- data is left behind. Sequence values used inside a rolled-back test are not
-- given back, which only leaves gaps in the ids.
--
-- Run it and save the output (comments, queries and results, including errors):
--   docker exec -w /lab kloudkart sh -c "psql -U postgres -d kloudkart_scratch -a -f sql/tests.sql > docs/test-output.txt 2>&1"


-- ============================================================
-- Part A: 01_schema_changes.sql, task 1 (ids come from sequences)
-- ============================================================

-- A1. Each id column has a sequence default.
-- Expected: 3 rows, each column_default starting with nextval(
SELECT table_name, column_name, column_default
FROM information_schema.columns
WHERE (table_name, column_name) IN (('orders', 'order_id'),
                                    ('order_items', 'order_item_id'),
                                    ('inventory_log', 'log_id'))
ORDER BY table_name;

-- A2. Each sequence is at or past the largest id already used, so the next
-- insert can't reuse an id. The orders sequence also covers the order ids in
-- the 692 orphan order lines (up to 999,862).
-- Expected: 3 rows, ok = true on all.
-- On a fresh load, straight after 01: orders 999862 / 999862;
-- order_items 1236559 / 1236559; inventory_log 982501 / 982501
-- (982487 loaded, plus the 14 correction rows from task 2).
WITH sequence_check AS (
    SELECT 'orders' AS sequence_name,
           (SELECT last_value FROM orders_order_id_seq) AS last_value,
           greatest((SELECT max(order_id) FROM orders),
                    (SELECT max(order_id) FROM order_items)) AS max_id_used
    UNION ALL
    SELECT 'order_items',
           (SELECT last_value FROM order_items_order_item_id_seq),
           (SELECT max(order_item_id) FROM order_items)
    UNION ALL
    SELECT 'inventory_log',
           (SELECT last_value FROM inventory_log_log_id_seq),
           (SELECT max(log_id) FROM inventory_log)
)
SELECT sequence_name, last_value, max_id_used,
       last_value >= max_id_used AS ok
FROM sequence_check;


-- ============================================================
-- Part B: 01_schema_changes.sql, task 2 (no negative stock)
-- ============================================================

-- B1. No product is below zero.
-- Expected: 0 (was 14 before task 2)
SELECT count(*) AS products_below_zero
FROM products
WHERE stock_quantity < 0;

-- B2. Each reset was logged as a correction.
-- Expected: 14
SELECT count(*) AS reset_rows
FROM inventory_log
WHERE reason = 'correction'
  AND note LIKE 'reset from % to 0 before adding the no-negative-stock rule';

-- B3. The corrections add back the 27 units that were sold without existing.
-- Expected: 27
SELECT sum(change_qty) AS units_added_back
FROM inventory_log
WHERE reason = 'correction'
  AND note LIKE 'reset from % to 0 before adding the no-negative-stock rule';

-- B4. The constraint exists.
-- Expected: 1 row, products_stock_not_negative
SELECT conname
FROM pg_constraint
WHERE conname = 'products_stock_not_negative';

-- B5. The constraint rejects negative stock.
-- Expected: ERROR: new row for relation "products" violates check constraint
-- "products_stock_not_negative". The ROLLBACK undoes it if the constraint is missing.
BEGIN;
UPDATE products
SET stock_quantity = -1
WHERE product_id = (SELECT min(product_id) FROM products);
ROLLBACK;


-- ============================================================
-- Part C: 02_place_order.sql (place_order)
-- ============================================================

BEGIN;

-- The product used in this part, and its stock before any call.
CREATE TEMP TABLE test_product AS
SELECT product_id, price, stock_quantity
FROM products
WHERE stock_quantity >= 1
ORDER BY product_id
LIMIT 1;

-- C1. A sale that should go through.
-- Expected: t | <new order id> | Order placed
SELECT *
FROM place_order((SELECT min(customer_id) FROM customers),
                 (SELECT product_id FROM test_product), 1);

-- C2. One order with one line, at the catalogue price.
-- Expected: 1 row; status completed; quantity 1; unit_price = total_amount = price
SELECT o.order_id, o.status, o.total_amount, oi.quantity, oi.unit_price, t.price
FROM orders AS o
JOIN order_items AS oi ON oi.order_id = o.order_id
JOIN test_product AS t ON t.product_id = oi.product_id
WHERE o.order_id = currval('orders_order_id_seq');

-- C3. One stock movement for the sale.
-- Expected: 1 row; change_qty -1; reason sale
SELECT product_id, change_qty, reason, note
FROM inventory_log
WHERE note = 'order ' || currval('orders_order_id_seq');

-- C4. Stock dropped by 1.
-- Expected: after = before - 1
SELECT t.stock_quantity AS before, p.stock_quantity AS after
FROM test_product AS t
JOIN products AS p ON p.product_id = t.product_id;

-- C5. More than is in stock.
-- Expected: f | (null) | Product is out of stock
SELECT *
FROM place_order((SELECT min(customer_id) FROM customers),
                 (SELECT product_id FROM test_product), 999999);

-- C6. The refused sale left stock alone.
-- Expected: after is the same as in C4
SELECT t.stock_quantity AS before, p.stock_quantity AS after
FROM test_product AS t
JOIN products AS p ON p.product_id = t.product_id;

-- C7. A customer that doesn't exist.
-- Expected: f | (null) | Customer not found
SELECT *
FROM place_order(-1, (SELECT product_id FROM test_product), 1);

-- C8. A product that doesn't exist.
-- Expected: f | (null) | Product not found
SELECT *
FROM place_order((SELECT min(customer_id) FROM customers), -1, 1);

-- C9. A quantity of 0.
-- Expected: f | (null) | Quantity must be at least 1
SELECT *
FROM place_order((SELECT min(customer_id) FROM customers),
                 (SELECT product_id FROM test_product), 0);

-- C10. No quantity.
-- Expected: f | (null) | Quantity must be at least 1
SELECT *
FROM place_order((SELECT min(customer_id) FROM customers),
                 (SELECT product_id FROM test_product), NULL);

ROLLBACK;