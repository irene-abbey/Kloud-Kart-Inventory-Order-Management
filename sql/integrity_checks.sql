-- integrity_checks.sql
-- Counts each data problem in the Kloud Kart database: one row per check.
-- Run: docker exec -w /lab -i kloudkart psql -U postgres -d kloudkart_lab -f sql/integrity_checks.sql

-- check 1: order totals that don't match the sum of their lines
-- table and column: orders.total_amount against order_items
--   (quantity times unit_price)
-- what could go wrong: revenue overstated or understated, depending on which
--   figure a report uses

WITH order_check AS (
    -- one row per order: its stored total, and what its lines add up to
    SELECT o.order_id,
           o.total_amount,
           sum(oi.quantity * oi.unit_price) AS sum_of_lines,
           COUNT(*) AS lines,
           COUNT(oi.quantity * oi.unit_price) AS complete_lines
    FROM orders AS o
    JOIN order_items AS oi ON oi.order_id = o.order_id
    GROUP BY o.order_id, o.total_amount
)

-- 1a | result: 2279
SELECT 'order totals that differ from their lines' AS check_name,
       COUNT(*) AS rows_affected
FROM order_check
WHERE total_amount <> sum_of_lines
  AND lines = complete_lines

UNION ALL

-- 1b: orders with no stored total
-- result: 0
SELECT 'orders with no stored total', COUNT(*)
FROM order_check
WHERE total_amount IS NULL

UNION ALL

-- 1c: orders with a line missing its quantity or price
-- result: 147 (28 with no usable line at all)
SELECT 'orders with a line missing quantity or price', COUNT(*)
FROM order_check
WHERE lines > complete_lines

UNION ALL

-- check 2: order statuses written in different ways
-- table and column: orders.status
-- what could go wrong: the same status spelled several ways, so a report that
--   filters on one spelling misses the rest and understates spending
-- result: 116394
SELECT 'orders whose status is not a standard spelling', COUNT(*)
FROM orders
WHERE status IS NULL
   OR status NOT IN ('completed', 'pending', 'shipped', 'refunded',
                     'cancelled')

UNION ALL

-- check 3: order lines whose order doesn't exist
-- table and column: order_items.order_id
-- what could go wrong: revenue counted for an order nobody placed
-- result: 692
SELECT 'order lines whose order does not exist', COUNT(*)
FROM order_items AS oi
LEFT JOIN orders AS o ON o.order_id = oi.order_id
WHERE oi.order_id IS NOT NULL
  AND o.order_id IS NULL

UNION ALL

-- check 4: orders with no order lines
-- table and column: orders.order_id against order_items.order_id
-- what could go wrong: an order carries a total but nothing was sold, so
--   revenue by order won't match revenue by product
-- result: 0
SELECT 'orders with no order lines', COUNT(*)
FROM orders AS o
LEFT JOIN order_items AS oi ON oi.order_id = o.order_id
WHERE oi.order_id IS NULL

UNION ALL

-- check 5: orders pointing at a missing customer
-- table and column: orders.customer_id
-- what could go wrong: spending that belongs to no customer, so it drops out
--   of the Monday report and per-customer totals don't add up to revenue
-- result:
SELECT 'orders pointing at a missing customer', COUNT(*)
FROM orders AS o
LEFT JOIN customers AS c ON c.customer_id = o.customer_id
WHERE o.customer_id IS NOT NULL
  AND c.customer_id IS NULL

UNION ALL

-- check 6: order lines whose product doesn't exist
-- table and column: order_items.product_id
-- what could go wrong: sales of a product that isn't in the catalogue, so they
--   can't be placed in a category, and that stock was never reduced
-- result:
SELECT 'order lines pointing at a missing product', COUNT(*)
FROM order_items AS oi
LEFT JOIN products AS p ON p.product_id = oi.product_id
WHERE oi.product_id IS NOT NULL
  AND p.product_id IS NULL

UNION ALL

-- check 7: missing values in columns Nana's numbers depend on

-- 7a | result:
SELECT 'products with no price', COUNT(*)
FROM products WHERE price IS NULL

UNION ALL

-- 7b | result:
SELECT 'products with no stock quantity', COUNT(*)
FROM products WHERE stock_quantity IS NULL

UNION ALL

-- 7c | result:
SELECT 'products with no category', COUNT(*)
FROM products WHERE category_id IS NULL

UNION ALL

-- 7d | result:
SELECT 'orders with no customer', COUNT(*)
FROM orders WHERE customer_id IS NULL

UNION ALL

-- 7e | result:
SELECT 'orders with no order date', COUNT(*)
FROM orders WHERE order_date IS NULL

UNION ALL

-- 7f | result:
SELECT 'order lines with no order', COUNT(*)
FROM order_items WHERE order_id IS NULL

UNION ALL

-- 7g | result:
SELECT 'order lines with no product', COUNT(*)
FROM order_items WHERE product_id IS NULL

UNION ALL

-- 7h | result:
SELECT 'order lines with no quantity', COUNT(*)
FROM order_items WHERE quantity IS NULL

UNION ALL

-- 7i | result:
SELECT 'order lines with no unit price', COUNT(*)
FROM order_items WHERE unit_price IS NULL

UNION ALL

-- 7j | result:
SELECT 'stock movements with no product', COUNT(*)
FROM inventory_log WHERE product_id IS NULL

UNION ALL

-- 7k | result:
SELECT 'stock movements with no change quantity', COUNT(*)
FROM inventory_log WHERE change_qty IS NULL

UNION ALL

-- check 8: impossible values

-- 8a | result:
SELECT 'products with a negative price', COUNT(*)
FROM products WHERE price < 0

UNION ALL

-- 8b
-- result:
SELECT 'products with a zero price', COUNT(*)
FROM products WHERE price = 0

UNION ALL

-- 8c | result:
SELECT 'products with negative stock', COUNT(*)
FROM products WHERE stock_quantity < 0

UNION ALL

-- 8d | result:
SELECT 'order lines with a negative quantity', COUNT(*)
FROM order_items WHERE quantity < 0

UNION ALL

-- 8e | result:
SELECT 'order lines with a zero quantity', COUNT(*)
FROM order_items WHERE quantity = 0

UNION ALL

-- 8f | result:
SELECT 'order lines with a negative unit price', COUNT(*)
FROM order_items WHERE unit_price < 0

UNION ALL

-- 8g
-- result:
SELECT 'order lines with a zero unit price', COUNT(*)
FROM order_items WHERE unit_price = 0

UNION ALL

-- 8h | result:
SELECT 'orders with a negative or zero total', COUNT(*)
FROM orders WHERE total_amount <= 0

UNION ALL

-- 8i
-- result:
SELECT 'orders dated in the future', COUNT(*)
FROM orders WHERE order_date > now()

UNION ALL

-- 8j | result:
SELECT 'stock movements with a change of 0', COUNT(*)
FROM inventory_log WHERE change_qty = 0

UNION ALL

-- check 9: categories pointing at a missing parent
-- table and column: categories.parent_id
-- what could go wrong: that branch is cut off from the tree, so every level
--   above it undercounts low-stock products in the rollup
-- result:
SELECT 'categories pointing at a missing parent', COUNT(*)
FROM categories AS child
LEFT JOIN categories AS parent ON parent.category_id = child.parent_id
WHERE child.parent_id IS NOT NULL
  AND parent.category_id IS NULL

UNION ALL

-- check 10: categories that are their own parent
-- table and column: categories.parent_id
-- what could go wrong: a category becomes its own ancestor, so the recursive
--   rollup never ends or double-counts
-- result:
SELECT 'categories that are their own parent', COUNT(*)
FROM categories
WHERE category_id = parent_id

UNION ALL

-- check 11: products pointing at a missing category
-- table and column: products.category_id
-- what could go wrong: the product sits outside the category tree, so the
--   low-stock rollup never counts it, and Nana never sees it running low
-- result:
SELECT 'products pointing at a missing category', COUNT(*)
FROM products AS p
LEFT JOIN categories AS c ON c.category_id = p.category_id
WHERE p.category_id IS NOT NULL
  AND c.category_id IS NULL

UNION ALL

-- check 12: stock movements for a product that doesn't exist
-- table and column: inventory_log.product_id
-- what could go wrong: movements the audit trail can't tie to any product,
--   so stock can't be explained from the log
-- result:
SELECT 'stock movements for a missing product', COUNT(*)
FROM inventory_log AS il
LEFT JOIN products AS p ON p.product_id = il.product_id
WHERE il.product_id IS NOT NULL
  AND p.product_id IS NULL

UNION ALL

-- check 13: stock-movement reasons spelled different ways
-- table and column: inventory_log.reason
-- what could go wrong: the sign check, and any report filtering on one
--   spelling, misses the rest
-- result:
SELECT 'stock movements whose reason is not a standard spelling', COUNT(*)
FROM inventory_log
WHERE reason IS NULL
   OR reason NOT IN ('sale', 'restock', 'return', 'correction', 'damage',
                     'stock_take')

UNION ALL

-- check 14: stock movements whose sign doesn't match the reason
-- table and column: inventory_log.change_qty and inventory_log.reason
-- what could go wrong: a sale recorded as stock coming in, so the log can't
--   explain the stock figure
-- correction and stock_take can go either way, so they are left out
-- result:
SELECT 'stock movements whose sign does not match the reason', COUNT(*)
FROM inventory_log
WHERE (reason IN ('sale', 'damage')     AND change_qty > 0)
   OR (reason IN ('restock', 'return')  AND change_qty < 0)

UNION ALL

-- check 15: stock on hand that the log can't explain
-- table and column: products.stock_quantity against the sum of
--   inventory_log.change_qty
-- what could go wrong: the rollup reads stock_quantity; if it has drifted
--   from the log, Nana is warned about the wrong products
-- result:
SELECT 'products whose stock does not match the log', COUNT(*)
FROM products AS p
LEFT JOIN (
    SELECT product_id, sum(change_qty) AS logged_stock
    FROM inventory_log
    GROUP BY product_id
) AS l ON l.product_id = p.product_id
WHERE p.stock_quantity IS NOT NULL
  AND p.stock_quantity <> coalesce(l.logged_stock, 0)

UNION ALL

-- check 16: units sold that never left stock
-- table and column: sum of order_items.quantity against sale movements
--   in inventory_log
-- what could go wrong: goods sold but stock never reduced, so the product
--   never shows as low
-- result:
SELECT 'products whose units sold do not match sale movements', COUNT(*)
FROM (
    SELECT oi.product_id, sum(oi.quantity) AS units_sold
    FROM order_items AS oi
    JOIN orders AS o ON o.order_id = oi.order_id
    WHERE lower(trim(o.status)) IN ('completed', 'complete', 'shipped',
                                    'refunded')
      AND oi.product_id IS NOT NULL
    GROUP BY oi.product_id
) AS s
LEFT JOIN (
    SELECT product_id, -sum(change_qty) AS units_logged_out
    FROM inventory_log
    WHERE reason = 'sale'
    GROUP BY product_id
) AS l ON l.product_id = s.product_id
WHERE s.units_sold <> coalesce(l.units_logged_out, 0)

UNION ALL

-- check 17: products with stock but no stock movement ever logged
-- table and column: products.product_id against inventory_log.product_id
-- what could go wrong: the stock figure has no history at all, so the
--   auditor can't explain it
-- result:
SELECT 'products with stock but no movement logged', COUNT(*)
FROM products AS p
WHERE p.stock_quantity <> 0
  AND NOT EXISTS (SELECT 1 FROM inventory_log AS il
                  WHERE il.product_id = p.product_id)

UNION ALL

-- check 18: the same stock movement logged twice
-- table and column: inventory_log.product_id, change_qty, reason, created_at
-- what could go wrong: stock moved once but counted twice
-- result:
SELECT 'stock movements recorded more than once (groups)', COUNT(*)
FROM (
    SELECT 1
    FROM inventory_log
    GROUP BY product_id, change_qty, reason, created_at
    HAVING COUNT(*) > 1
) AS d

UNION ALL

-- check 19: the same product twice in one order
-- table and column: order_items.order_id and order_items.product_id
-- what could go wrong: a line entered twice doubles that sale
-- result:
SELECT 'orders with the same product on more than one line', COUNT(*)
FROM (
    SELECT 1
    FROM order_items
    GROUP BY order_id, product_id
    HAVING COUNT(*) > 1
) AS d

UNION ALL

-- check 20: customers sharing an email
-- table and column: customers.email
-- what could go wrong: one person's spending split across two accounts, so
--   their total and their place in the top-100 ranking are wrong

-- 20a: exact | result:
SELECT 'customers sharing an email (exact)', COUNT(*)
FROM customers
WHERE email IN (SELECT email FROM customers
                GROUP BY email HAVING COUNT(*) > 1)

UNION ALL

-- 20b: after lower and trim | result:
SELECT 'customers sharing an email (after lower and trim)', COUNT(*)
FROM customers
WHERE lower(trim(email)) IN (SELECT lower(trim(email)) FROM customers
                             GROUP BY lower(trim(email))
                             HAVING COUNT(*) > 1)

UNION ALL

-- check 21: line prices far from the catalogue price
-- table and column: order_items.unit_price against products.price
-- what could go wrong: a mistyped price (1500 for 15.00) inflates revenue
-- result:
SELECT 'order lines priced far from the catalogue price', COUNT(*)
FROM order_items AS oi
JOIN products AS p ON p.product_id = oi.product_id
WHERE p.price > 0
  AND abs(oi.unit_price - p.price) / p.price > 0.5

UNION ALL

-- check 22: unusually large quantities and order totals
-- table and column: order_items.quantity, orders.total_amount
-- what could go wrong: one extra zero can push a customer into the top 100,
--   or double a month's revenue

-- 22a | result:
SELECT 'order lines with an unusually large quantity', COUNT(*)
FROM order_items AS oi
CROSS JOIN (
    SELECT percentile_cont(0.25) WITHIN GROUP (ORDER BY quantity) AS q1,
           percentile_cont(0.75) WITHIN GROUP (ORDER BY quantity) AS q3
    FROM order_items
    WHERE quantity > 0
) AS b
WHERE oi.quantity > b.q3 + 1.5 * (b.q3 - b.q1)

UNION ALL

-- 22b | result:
SELECT 'orders with an unusually large total', COUNT(*)
FROM orders AS o
CROSS JOIN (
    SELECT percentile_cont(0.25) WITHIN GROUP (ORDER BY total_amount) AS q1,
           percentile_cont(0.75) WITHIN GROUP (ORDER BY total_amount) AS q3
    FROM orders
    WHERE total_amount > 0
) AS b
WHERE o.total_amount > b.q3 + 1.5 * (b.q3 - b.q1);
