-- explore_diagnosis.sql
-- The queries behind the costs and evidence in docs/data-diagnosis.md.
-- Each query runs on its own, and its result is written in its comment.
-- Check numbers match sql/integrity_checks.sql.
-- Run on kloudkart_lab straight after M03_Resources/load.sql: the results are
-- from the data as loaded. The follow-up on check 16 at the end also needs
-- sql/03_monday_report.sql (order_status_map).


-- ============================================================
-- Costs of the ranked findings
-- ============================================================

-- check 2: completed revenue missed by an exact filter on 'completed'
-- table and column: orders.status, orders.total_amount
-- what could go wrong: a report that filters on status = 'completed' drops
--   completed orders spelled another way (complete, Completed, ' completed'),
--   so spending is understated

-- every spelling and how many orders use it
-- result: 15 spellings of five statuses
SELECT status,
       count(*) AS orders
FROM orders
GROUP BY status
ORDER BY orders DESC;

-- completed orders under every spelling
-- result: 111,351 orders, 339,609,366.03
SELECT count(*) AS completed_orders,
       sum(total_amount) AS completed_revenue
FROM orders
WHERE lower(trim(status)) IN ('completed',
                              'complete');

-- the part an exact filter on 'completed' misses
-- result: 89,260 orders, 273,128,670.24 (80% of completed revenue)
SELECT count(*) AS missed_orders,
       sum(total_amount) AS missed_revenue
FROM orders
WHERE lower(trim(status)) IN ('completed',
                              'complete')
    AND status <> 'completed';


-- check 1a: total difference between stored order totals and their lines
-- table and column: orders.total_amount minus the sum of order_items
--   (quantity times unit_price), across the orders that differ
-- what could go wrong: shows how much revenue moves depending on which figure
--   a report uses, and whether stored totals run high or low
-- result: 2,279 orders; net -2,670,101.54; absolute 3,760,997.98
WITH order_check AS (
    -- one row per order: its stored total, and what its lines add up to
    SELECT o.order_id,
           o.total_amount,
           sum(oi.quantity * oi.unit_price) AS sum_of_lines,
           count(*) AS lines,
           count(oi.quantity * oi.unit_price) AS complete_lines
    FROM orders AS o
    JOIN order_items AS oi ON oi.order_id = o.order_id
    GROUP BY o.order_id, o.total_amount
)
SELECT count(*) AS orders_with_differences,
       sum(total_amount - sum_of_lines) AS net_difference,
       sum(abs(total_amount - sum_of_lines)) AS absolute_difference
FROM order_check
WHERE total_amount <> sum_of_lines
  AND lines = complete_lines;


-- check 3: revenue on order lines whose order doesn't exist
-- table and column: order_items.quantity times order_items.unit_price,
--   across the lines with no order
-- what could go wrong: revenue counted for orders nobody placed, so any figure
--   built from order lines is overstated by this amount
-- result: 692 lines, 826,327.80
SELECT count(*) AS lines_with_no_order,
       sum(oi.quantity * oi.unit_price) AS revenue_on_lines_with_no_order
FROM order_items AS oi
WHERE oi.order_id IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM orders AS o
                  WHERE o.order_id = oi.order_id);


-- check 5: revenue on orders whose customer doesn't exist
-- table and column: orders.total_amount, across the orders with no customer
-- what could go wrong: spending that belongs to no one, so per-customer totals
--   in the Monday report fall short of total revenue by this amount
-- result: 210 orders, 665,180.61
SELECT count(*) AS orders_with_no_customer,
       sum(total_amount) AS revenue_on_orders_with_no_customer
FROM orders AS o
WHERE o.customer_id IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM customers AS c
                  WHERE c.customer_id = o.customer_id);


-- check 8c: total units below zero on products with negative stock
-- table and column: products.stock_quantity, across the products below zero
-- what could go wrong: shows how much was sold or moved out that the stock
--   figure never had
-- result: 14 products, 27 units
SELECT count(*) AS products_below_zero,
       -sum(stock_quantity) AS total_units_below_zero
FROM products
WHERE stock_quantity < 0;


-- check 20b: groups of customers sharing an email after lower and trim
-- table and column: customers.email
-- what could go wrong: counts the people behind the shared accounts, so it
--   shows how many places in the top-100 ranking could be split
-- result: 533 groups, 1,068 customers
SELECT count(*) AS email_groups,
       sum(customers) AS customers_in_groups
FROM (
    SELECT lower(trim(email)) AS email,
           count(*) AS customers
    FROM customers
    WHERE email IS NOT NULL
    GROUP BY lower(trim(email))
    HAVING count(*) > 1
) AS shared;


-- ============================================================
-- Evidence for the other findings
-- ============================================================

-- checks 8g and 21: are the zero-price lines the same as the far-priced lines?
-- result: 152 zero-price, 152 far-priced, 152 in both: the same lines
SELECT count(*) FILTER (WHERE oi.unit_price = 0) AS zero_price_lines,
       count(*) FILTER (WHERE abs(oi.unit_price - p.price) / p.price > 0.5)
           AS far_priced_lines,
       count(*) FILTER (WHERE oi.unit_price = 0
                          AND abs(oi.unit_price - p.price) / p.price > 0.5)
           AS in_both
FROM order_items AS oi
JOIN products AS p ON p.product_id = oi.product_id
WHERE p.price > 0;


-- check 19: the same product twice in an order: entered twice, or split lines?
-- result: 616 pairs in 615 orders; 577 exact copies, 1 with different prices,
--   38 with the same price but a different quantity
SELECT count(*) AS repeated_pairs,
       count(DISTINCT order_id) AS orders,
       count(*) FILTER (WHERE prices = 1 AND quantities = 1) AS exact_copies,
       count(*) FILTER (WHERE prices > 1) AS different_prices,
       count(*) FILTER (WHERE prices = 1 AND quantities > 1)
           AS same_price_different_quantity
FROM (
    SELECT order_id,
           product_id,
           count(DISTINCT unit_price) AS prices,
           count(DISTINCT quantity) AS quantities
    FROM order_items
    GROUP BY order_id, product_id
    HAVING count(*) > 1
) AS pairs;


-- check 18: stock movements logged more than once: double entries, or real repeats?
-- result: sale 458 groups, restock 60; 20 groups in all written with
--   back-to-back ids; the notes never differ
SELECT reason,
       count(*) AS groups,
       count(*) FILTER (WHERE last_id - first_id + 1 = copies)
           AS consecutive_log_ids,
       count(*) FILTER (WHERE notes > 1) AS notes_differ
FROM (
    SELECT reason,
           count(*) AS copies,
           min(log_id) AS first_id,
           max(log_id) AS last_id,
           count(DISTINCT note) AS notes
    FROM inventory_log
    GROUP BY product_id, change_qty, reason, created_at
    HAVING count(*) > 1
) AS repeats
GROUP BY reason
ORDER BY groups DESC;


-- ============================================================
-- Facts behind the low-stock rollup decisions (ADR-004)
-- ============================================================

-- how stock is spread, to choose the threshold
-- result: 591 at 0; 1,424 below 5; 1,949 below 10; 2,225 below 20; 4,023 in all
SELECT count(*) FILTER (WHERE stock_quantity = 0)  AS zero,
       count(*) FILTER (WHERE stock_quantity < 5)  AS under_5,
       count(*) FILTER (WHERE stock_quantity < 10) AS under_10,
       count(*) FILTER (WHERE stock_quantity < 20) AS under_20,
       count(*) AS all_products
FROM products;

-- the tree: top-level categories and the one with a missing parent
-- (NOT IN is safe here: category_id is the primary key, so it is never null)
-- result: 7 top-level, 1 with a missing parent, 94 in all
SELECT count(*) FILTER (WHERE parent_id IS NULL) AS top_level,
       count(*) FILTER (WHERE parent_id IS NOT NULL
                        AND parent_id NOT IN (SELECT category_id FROM categories)) AS missing_parent,
       count(*) AS all_categories
FROM categories;


-- ============================================================
-- Follow-up on checks needing review
-- ============================================================

-- check 8j: which reasons have a change of 0?
-- result: stock_take 90, nothing else. A stock take that found nothing to
--   change records 0, so this is not a fault.
SELECT reason, count(*) FROM inventory_log WHERE change_qty = 0 GROUP BY reason;

-- check 16 with the corrected rule: the log records a sale once an order is
-- shipped or completed (not at pending, and not for refunded or cancelled).
-- Needs order_status_map, so run after sql/03_monday_report.sql.
-- result: 158 products differ (was 3,886 under the first rule)
WITH sold AS (
    SELECT oi.product_id, sum(oi.quantity) AS units
    FROM order_items AS oi
    JOIN orders AS o ON o.order_id = oi.order_id
    JOIN order_status_map AS m ON m.raw_status = o.status
    WHERE m.status IN ('shipped', 'completed')
    GROUP BY oi.product_id
), logged AS (
    SELECT product_id, -sum(change_qty) AS units
    FROM inventory_log
    WHERE reason = 'sale'
    GROUP BY product_id
)
SELECT count(*) AS products_that_differ
FROM sold AS s
FULL JOIN logged AS l ON l.product_id = s.product_id
WHERE s.units IS DISTINCT FROM l.units;
