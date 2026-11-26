-- 01_schema_changes.sql
-- Run once, after load.sql and before 02_place_order.sql. Safe to run again.
--
-- Why: the original schema gives orders, order lines and stock movements an
--   integer primary key but no way to generate one. Without this, place_order
--   cannot insert a row. max(id) + 1 is not safe: two buyers at the same moment
--   read the same max and collide. A sequence hands every caller a different
--   number, even under 400 concurrent orders.
--
-- Pattern, per table:
--   1. create the sequence (IF NOT EXISTS, so a second run doesn't fail)
--   2. setval: start it at the highest id already used, so the next is max + 1
--   3. make the column take its next value by default, so inserts can leave it out


-- Orders

CREATE SEQUENCE IF NOT EXISTS orders_order_id_seq;

-- Starts above every order id in use, including the orphan order lines
--   (up to 999,862, far above the highest real order, 659,384). Otherwise a
--   new order could take an orphan's id, and those lines would attach to it.
SELECT setval('orders_order_id_seq',
              greatest((SELECT max(order_id) FROM orders),
                       (SELECT max(order_id) FROM order_items)));

ALTER TABLE orders
    ALTER COLUMN order_id SET DEFAULT nextval('orders_order_id_seq');


-- Order lines

CREATE SEQUENCE IF NOT EXISTS order_items_order_item_id_seq;

-- No other table refers to order_item_id, so its own max is enough.
SELECT setval('order_items_order_item_id_seq',
              (SELECT max(order_item_id) FROM order_items));

ALTER TABLE order_items
    ALTER COLUMN order_item_id SET DEFAULT nextval('order_items_order_item_id_seq');


-- Stock movements

CREATE SEQUENCE IF NOT EXISTS inventory_log_log_id_seq;

-- No other table refers to log_id, so its own max is enough.
SELECT setval('inventory_log_log_id_seq',
              (SELECT max(log_id) FROM inventory_log));

ALTER TABLE inventory_log
    ALTER COLUMN log_id SET DEFAULT nextval('inventory_log_log_id_seq');


-- negative stock: reset the products below zero to 0, log each reset as a
-- correction, then add the rule that stock can't go below zero
BEGIN;

INSERT INTO inventory_log (product_id, change_qty, reason, created_at, note)
SELECT product_id,
       -stock_quantity,
       'correction',
       now(),
       'reset from ' || stock_quantity
           || ' to 0 before adding the no-negative-stock rule'
FROM products
WHERE stock_quantity < 0;

UPDATE products
SET stock_quantity = 0
WHERE stock_quantity < 0;

ALTER TABLE products DROP CONSTRAINT IF EXISTS products_stock_not_negative;
ALTER TABLE products
    ADD CONSTRAINT products_stock_not_negative CHECK (stock_quantity >= 0);

COMMIT;
