-- Queries behind the figures in docs/data-diagnosis.md.
-- Each query runs on its own. Run on kloudkart_lab, in any order.

-- check 1: completed revenue missed by an exact filter on 'completed' -- table and column: orders.status, orders.total_amount
-- what could go wrong: a report that filters on status = 'completed' drops
--   completed orders spelled another way (complete, Completed, ' completed'),
--   so spending is understated

SELECT status,
       COUNT(*) AS orders
FROM orders
GROUP BY status
ORDER BY orders DESC;


SELECT COUNT(*) AS completed_orders,
       SUM(total_amount) AS completed_revenue
FROM orders
WHERE LOWER(TRIM(status)) IN ('completed',
                              'complete');


SELECT COUNT(*) AS missed_orders,
       SUM(total_amount) AS missed_revenue
FROM orders
WHERE LOWER(TRIM(status)) IN ('completed',
                              'complete')
    AND status <> 'completed';


-- check 2: total difference between stored order totals and their lines
-- table and column: orders.total_amount minus the sum of order_items
--   (quantity times unit_price), across the 2,279 orders that differ
-- what could go wrong: shows how many cedis revenue moves depending on which
--   figure a report uses, and whether stored totals run high or low
WITH order_check AS (
    -- one row per order: its stored total, and what its lines add up to
    SELECT o.order_id,
           o.total_amount,
           SUM(oi.quantity * oi.unit_price) AS sum_of_lines,
           COUNT(*) AS lines,
           COUNT(oi.quantity * oi.unit_price) AS complete_lines
    FROM orders AS o
    JOIN order_items AS oi ON oi.order_id = o.order_id
    GROUP BY o.order_id, o.total_amount
)
SELECT COUNT(*) AS orders_with_differences,
       SUM(total_amount - sum_of_lines) AS net_difference,
       SUM(ABS(total_amount - sum_of_lines)) AS absolute_difference
FROM order_check
WHERE total_amount <> sum_of_lines
  AND lines = complete_lines;


-- check 3: revenue on order lines whose order doesn't exist
-- table and column: order_items.quantity times order_items.unit_price,
--   across the 692 lines with no order
-- what could go wrong: revenue counted for orders nobody placed, so any figure
--   built from order lines is overstated by this amount
SELECT COUNT(*) AS lines_with_no_order,
       SUM(oi.quantity * oi.unit_price) AS revenue_on_lines_with_no_order
FROM order_items AS oi
WHERE oi.order_id IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM orders AS o
                  WHERE o.order_id = oi.order_id);


-- check 4: revenue on orders with no customer
-- table and column: orders.total_amount, across the 210 orders with no customer
-- what could go wrong: spending that belongs to no one, so per-customer totals
--   in the Monday report fall short of total revenue by this amount
SELECT COUNT(*) AS orders_with_no_customer,
       SUM(total_amount) AS revenue_on_orders_with_no_customer
FROM orders AS o
WHERE o.customer_id IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM customers AS c
                  WHERE c.customer_id = o.customer_id);


-- check 5: total units below zero on products with negative stock
-- table and column: products.stock_quantity, across the 14 products below zero
-- what could go wrong: shows how much was sold or moved out that the stock
--   figure never had
SELECT COUNT(*) AS products_below_zero,
       -SUM(stock_quantity) AS total_units_below_zero
FROM products
WHERE stock_quantity < 0;


-- check 6: groups of customers sharing an email after lower and trim
-- table and column: customers.email
-- what could go wrong: counts the people behind the shared accounts, so it
--   shows how many places in the top-100 ranking could be split
SELECT COUNT(*) AS email_groups,
       SUM(customers) AS customers_in_groups
FROM (
    SELECT LOWER(TRIM(email)) AS email,
           COUNT(*) AS customers
    FROM customers
    WHERE email IS NOT NULL
    GROUP BY LOWER(TRIM(email))
    HAVING COUNT(*) > 1
) AS shared;

-- check 8g and 21: are the zero-price lines the same as the far-priced lines?
SELECT COUNT(*) FILTER (WHERE oi.unit_price = 0) AS zero_price_lines,
       COUNT(*) FILTER (WHERE ABS(oi.unit_price - p.price) / p.price > 0.5)
           AS far_priced_lines,
       COUNT(*) FILTER (WHERE oi.unit_price = 0
                          AND ABS(oi.unit_price - p.price) / p.price > 0.5)
           AS in_both
FROM order_items AS oi
JOIN products AS p ON p.product_id = oi.product_id
WHERE p.price > 0;

-- check 19: entered twice, or split lines?
SELECT COUNT(*) AS repeated_pairs,
       COUNT(DISTINCT order_id) AS orders,
       COUNT(*) FILTER (WHERE prices = 1 AND quantities = 1) AS exact_copies,
       COUNT(*) FILTER (WHERE prices > 1) AS different_prices,
       COUNT(*) FILTER (WHERE prices = 1 AND quantities > 1)
           AS same_price_different_quantity
FROM (
    SELECT order_id,
           product_id,
           COUNT(DISTINCT unit_price) AS prices,
           COUNT(DISTINCT quantity) AS quantities
    FROM order_items
    GROUP BY order_id, product_id
    HAVING COUNT(*) > 1
) AS pairs;


-- check 18: double entries, or real repeats?
SELECT reason,
       COUNT(*) AS groups,
       COUNT(*) FILTER (WHERE last_id - first_id + 1 = copies)
           AS consecutive_log_ids,
       COUNT(*) FILTER (WHERE notes > 1) AS notes_differ
FROM (
    SELECT reason,
           COUNT(*) AS copies,
           MIN(log_id) AS first_id,
           MAX(log_id) AS last_id,
           COUNT(DISTINCT note) AS notes
    FROM inventory_log
    GROUP BY product_id, change_qty, reason, created_at
    HAVING COUNT(*) > 1
) AS repeats
GROUP BY reason
ORDER BY groups DESC;

-- how stock is spread, to choose the threshold
SELECT count(*) FILTER (WHERE stock_quantity = 0)  AS zero,
       count(*) FILTER (WHERE stock_quantity < 5)  AS under_5,
       count(*) FILTER (WHERE stock_quantity < 10) AS under_10,
       count(*) FILTER (WHERE stock_quantity < 20) AS under_20,
       count(*) AS all_products
FROM products;

-- the tree: top-level categories and the one with a missing parent
SELECT count(*) FILTER (WHERE parent_id IS NULL) AS top_level,
       count(*) FILTER (WHERE parent_id IS NOT NULL
                        AND parent_id NOT IN (SELECT category_id FROM categories)) AS missing_parent,
       count(*) AS all_categories
FROM categories;

SELECT count(*) FILTER (WHERE parent_id IS NULL) AS top_level,
       count(*) FILTER (WHERE parent_id IS NOT NULL
                        AND parent_id NOT IN (SELECT category_id FROM categories)) AS missing_parent,
       count(*) AS all_categories
FROM categories;


-- ============================================================
-- Follow-up on checks needing review
-- ============================================================

-- Check 8j: which reasons have a change of 0?
-- result: stock_take 90, nothing else. A stock take that found nothing to
-- change records 0, so this is not a fault.
SELECT reason, count(*) FROM inventory_log WHERE change_qty = 0 GROUP BY reason;

-- Check 16 with the corrected rule: the log records a sale once an order is
-- shipped or completed (not at pending, and not for refunded or cancelled).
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
-- needs order_status_map, so run after sql/03_monday_report.sql