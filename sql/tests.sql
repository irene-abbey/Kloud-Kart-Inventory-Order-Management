-- tests.sql
-- Checks that 01_schema_changes.sql to 06_flash_sale_planning.sql do what they claim.
-- Run after M03_Resources/load.sql and the sql/ files in number order.
-- Each test states its expected result in a comment.
-- Safe to run again: tests that write are wrapped in BEGIN ... ROLLBACK, so no
-- data is left behind. Sequence values used inside a rolled-back test are not
-- given back, which only leaves gaps in the ids.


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
-- Expected: 1 row; status pending; quantity 1; unit_price = total_amount = price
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

-- C5b. The refusal was recorded as a missed sale: one row, for the test
-- product, with the quantity asked for, the stock after C1's sale, and the price.
-- Expected: 1 | 999999 | t | t
-- (missed_at defaults to now(), the start of this transaction, so it picks out
-- rows written by this test only)
SELECT count(*) AS rows_recorded,
       max(s.quantity_requested) AS quantity_requested,
       bool_and(s.stock_at_time = t.stock_quantity - 1) AS stock_is_after_c1,
       bool_and(s.unit_price = t.price) AS price_is_catalogue
FROM missed_sales AS s
JOIN test_product AS t ON t.product_id = s.product_id
WHERE s.missed_at = now();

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

-- C11. Only the out-of-stock refusal was recorded: C7 to C10 are input
-- errors, not demand.
-- Expected: 1
SELECT count(*) AS missed_rows_this_test
FROM missed_sales
WHERE missed_at = now();

ROLLBACK;


-- ============================================================
-- Part D: 03_monday_report.sql (the Monday report)
-- ============================================================

-- D1. Every status spelling is in the mapping table, so no order is left out
-- of the report because of a spelling the table doesn't know.
-- Expected: 0 rows
SELECT DISTINCT o.status
FROM orders AS o
LEFT JOIN order_status_map AS m ON m.raw_status = o.status
WHERE m.raw_status IS NULL;

-- D2. The per-customer totals add up to the spent orders, so no spending is
-- lost or counted twice between the two views.
-- Expected: from_orders = from_summary
SELECT (SELECT sum(total_amount) FROM monday_spent_orders) AS from_orders,
       (SELECT sum(total_spent) FROM monday_customer_summary) AS from_summary;

-- D3. The top 100.
-- Expected: 100 rows, max rank 100 (more rows only if there's a tie at 100)
SELECT count(*) AS customers, max(spend_rank) AS max_rank
FROM monday_top_100;

-- D4. The months cover the 12 before the report date.
-- Expected: first 2025-09-01, last 2026-08-01, 12 distinct months
SELECT min(month) AS first_month,
       max(month) AS last_month,
       count(DISTINCT month) AS months,
       count(*) AS customer_months
FROM monday_monthly_spend;

-- D5. Spent orders before the report date whose customer doesn't exist:
-- left out of the per-customer views, reported here instead.
-- Expected: 155 orders, 427668.87
SELECT count(*) AS orders,
       sum(o.total_amount) AS spent
FROM orders AS o
JOIN order_status_map AS m ON m.raw_status = o.status
CROSS JOIN report_period AS r
LEFT JOIN customers AS c ON c.customer_id = o.customer_id
WHERE m.is_spent
  AND o.order_date < r.report_date
  AND c.customer_id IS NULL;

-- D6. The report date: no real orders on or after 1 September 2026, so the
-- extract ends on 31 August 2026. Orders on or after it are the 24 with dates
-- after the extract ends, plus any test orders still in the database.
-- Expected on a fresh load: last_real_order 2026-08-31 23:58:07,
-- on_or_after 24, first_order 2025-08-02 05:00:54
SELECT max(order_date) FILTER (WHERE order_date < '2026-09-01') AS last_real_order,
       count(*)        FILTER (WHERE order_date >= '2026-09-01') AS on_or_after,
       min(order_date) AS first_order
FROM orders;


-- ============================================================
-- Part E: 04_low_stock_rollup.sql (the low-stock rollup)
-- ============================================================

-- E1. Every category has a row, plus one Uncategorised row.
-- Expected: 95 (94 categories + 1)
SELECT count(*) AS rows_in_view
FROM low_stock_by_category;

-- E2. The top-level rows (including Clearance, whose parent is missing) count
-- every low and out-of-stock product once, apart from the loop and Uncategorised.
-- Expected: oos 584, low 826. With the loop (2) and Uncategorised (12) from E3,
-- 1424 in all: every product with stock below 5. Out of stock alone: 584 + 1 + 6 = 591.
SELECT sum(out_of_stock_products) AS oos,
       sum(low_stock_products) AS low
FROM low_stock_by_category AS v
JOIN categories AS c ON c.category_id = v.category_id
WHERE c.parent_id IS NULL
   OR c.parent_id NOT IN (SELECT category_id FROM categories);

-- E3. The loop and Uncategorised rows.
-- Expected: 9001 and 9002 both with in_category_loop = true and the same
-- counts (each counts both); Uncategorised with 6 out of stock and 6 low
SELECT *
FROM low_stock_by_category
WHERE in_category_loop OR category_id IS NULL;


-- ============================================================
-- Part F: 05_audit_trail.sql (the audit trail)
-- ============================================================

-- F1. A stock change writes one audit row, and the audit table rejects edits.
BEGIN;

UPDATE products
SET stock_quantity = stock_quantity + 1
WHERE product_id = (SELECT min(product_id) FROM products);

-- Expected: 1 row; UPDATE; new_quantity = old_quantity + 1; change 1
SELECT action, old_quantity, new_quantity, change
FROM stock_audit
WHERE transaction_id = txid_current();

-- Expected: ERROR: stock_audit is append-only: UPDATE is not allowed
UPDATE stock_audit
SET change = 0
WHERE transaction_id = txid_current();

ROLLBACK;

-- F2. A change that doesn't touch stock writes no audit row.
BEGIN;

UPDATE products
SET price = price
WHERE product_id = (SELECT min(product_id) FROM products);

-- Expected: 0
SELECT count(*) AS audit_rows
FROM stock_audit
WHERE transaction_id = txid_current();

ROLLBACK;

-- F3. A sale through place_order writes one audit row, alongside its own
-- inventory_log row, at the same time.
BEGIN;

SELECT *
FROM place_order((SELECT min(customer_id) FROM customers),
                 (SELECT min(product_id) FROM products WHERE stock_quantity >= 1), 1);

-- Expected: 1 row; UPDATE; change -1; changed_at equal to the order's order_date
SELECT a.action, a.change, a.changed_at, o.order_date
FROM stock_audit AS a
JOIN orders AS o ON o.order_id = currval('orders_order_id_seq')
WHERE a.transaction_id = txid_current();

ROLLBACK;


-- ============================================================
-- Part G: 06_flash_sale_planning.sql (stock cover and missed sales)
-- ============================================================

-- G1. One row per product.
-- Expected: 4023 | 4023 | 4023
SELECT (SELECT count(*) FROM products) AS products,
       count(*) AS rows_in_view,
       count(DISTINCT product_id) AS distinct_products
FROM flash_sale_planning;

-- G2. Days left, checked by hand for product 5001. Stock 90; 28 units on
-- orders that aren't cancelled from 2 August to 31 August 2026 (the 30 days
-- before the report date of 1 September); 28 / 30 = 0.93 a day;
-- 90 / (28 / 30) = 96.4 days.
-- Expected: 90 | 28 | 0.93 | 96.4 | (null)
SELECT stock_quantity, units_ordered_30d, daily_rate, days_left, note
FROM flash_sale_planning
WHERE product_id = 5001;

-- G3. A product with no orders in the window: days left is null, with a
-- label, and it sorts after every product that has a figure.
BEGIN;

-- products has no id sequence (the race test supplies its own ids), so this
-- test takes the next free one
CREATE TEMP TABLE new_product AS
SELECT max(product_id) + 1 AS product_id FROM products;

INSERT INTO products (product_id, product_name, category_id, price, stock_quantity, created_at)
SELECT product_id, 'Test product, no orders', NULL, 10.00, 7, now()
FROM new_product;

-- Expected: 7 | 0 | 0.00 | (null) | no orders in 30 days | t
SELECT v.stock_quantity, v.units_ordered_30d, v.daily_rate, v.days_left, v.note,
       NOT EXISTS (SELECT 1 FROM flash_sale_planning WHERE days_left IS NULL
                   AND product_id <> v.product_id) AS only_null_row
FROM flash_sale_planning AS v
WHERE v.product_id = (SELECT product_id FROM new_product);

-- Expected: Test product, no orders (the last row)
SELECT product_name
FROM flash_sale_planning
OFFSET (SELECT count(*) - 1 FROM flash_sale_planning);

ROLLBACK;

-- G4. Missed sales are counted in the window: attempts, units and distinct
-- customers. Two refusals from one customer count as 2 attempts but 1 customer.
-- The report date is moved to tomorrow inside the test, so today's refusals
-- fall in the window; the rollback puts it back.
BEGIN;

UPDATE report_period SET report_date = current_date + 1;

CREATE TEMP TABLE sold_out AS
SELECT min(product_id) AS product_id FROM products WHERE stock_quantity = 0;

SELECT * FROM place_order((SELECT min(customer_id) FROM customers),
                          (SELECT product_id FROM sold_out), 2);
SELECT * FROM place_order((SELECT min(customer_id) FROM customers),
                          (SELECT product_id FROM sold_out), 3);

-- Expected: 2 | 5 | 1
SELECT missed_attempts, missed_units, missed_customers
FROM flash_sale_planning
WHERE product_id = (SELECT product_id FROM sold_out);

ROLLBACK;


-- G5. A refusal recorded before a product was created doesn't count for it,
-- so a real product that takes an id the race test used doesn't inherit the
-- test's leftover rows.
BEGIN;

UPDATE report_period SET report_date = current_date + 1;

CREATE TEMP TABLE reused_id AS
SELECT max(product_id) + 1 AS product_id FROM products;

-- a leftover refusal from yesterday, for an id with no product yet
INSERT INTO missed_sales (product_id, customer_id, quantity_requested, stock_at_time, unit_price, missed_at)
SELECT product_id, (SELECT min(customer_id) FROM customers), 1, 0, 100.00, now() - interval '1 day'
FROM reused_id;

-- a real product created today on that id
INSERT INTO products (product_id, product_name, category_id, price, stock_quantity, created_at)
SELECT product_id, 'Test product, reused id', NULL, 10.00, 0, now()
FROM reused_id;

-- Expected: 1 | 0
SELECT (SELECT count(*) FROM missed_sales
        WHERE product_id = (SELECT product_id FROM reused_id)) AS rows_in_table,
       v.missed_attempts AS counted_in_view
FROM flash_sale_planning AS v
WHERE v.product_id = (SELECT product_id FROM reused_id);

ROLLBACK;