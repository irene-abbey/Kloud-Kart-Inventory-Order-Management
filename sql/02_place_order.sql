-- 02_place_order.sql
-- place_order: sells p_quantity units of one product to one customer, or
-- refuses with a reason. One call is one transaction: the stock decrement,
-- the order, its line and the stock movement are written together or not at all.
-- This file also creates missed_sales, where place_order records every buyer
-- it turns away for lack of stock (docs/improvement.md). The table comes first
-- because PL/pgSQL doesn't check that a table exists when the function is
-- created: a missing table would only fail at the first refusal.
-- Run after 01_schema_changes.sql: the inserts rely on its sequences for the ids.
-- Safe to run again.
-- Reasoning: docs/decisions/ADR-001-overselling.md


-- Missed sales: one row per out-of-stock refusal. Only out-of-stock refusals
-- are recorded; a bad quantity, an unknown customer or an unknown product is
-- an input error, not demand.
-- No foreign keys, on purpose: race_test.py deletes its test products during
-- cleanup, and a foreign key to products would make that delete fail, and the
-- race test with it. The test's rows stay behind, pointing at deleted
-- products; the planning view in 06 joins to products, so it leaves them out.

CREATE TABLE IF NOT EXISTS missed_sales (
    missed_id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    product_id         integer NOT NULL,
    customer_id        integer NOT NULL,
    quantity_requested integer NOT NULL,
    stock_at_time      integer,           -- stock when refused: 0, or less
                                          -- than was asked for
    unit_price         numeric(12,2),     -- the price then, so missed units
                                          -- can be valued at what they'd have sold for
    missed_at          timestamptz NOT NULL DEFAULT now()
);


CREATE OR REPLACE FUNCTION place_order(
    p_customer_id bigint,
    p_product_id  bigint,
    p_quantity    integer
)
RETURNS TABLE (success boolean, order_id bigint, message text)
LANGUAGE plpgsql
AS $$
DECLARE
    v_price    products.price%TYPE;
    v_stock    products.stock_quantity%TYPE;
    v_order_id bigint;
BEGIN
    -- checks before the lock
    IF p_quantity IS NULL OR p_quantity < 1 THEN
        RETURN QUERY SELECT false, NULL::bigint, 'Quantity must be at least 1'::text;
        RETURN;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM customers AS c
                   WHERE c.customer_id = p_customer_id) THEN
        RETURN QUERY SELECT false, NULL::bigint, 'Customer not found'::text;
        RETURN;
    END IF;

    -- take the stock only if there is enough; a buyer who waits for the lock
    -- is re-checked against the stock the previous buyer left
    UPDATE products AS p
    SET stock_quantity = p.stock_quantity - p_quantity
    WHERE p.product_id = p_product_id
      AND p.stock_quantity >= p_quantity
    RETURNING p.price INTO v_price;

    IF NOT FOUND THEN
        -- one read tells "no such product" from "not enough stock", and gives
        -- the stock and price to record. It sees the latest committed stock,
        -- which is for information only: the decision was made by the UPDATE.
        SELECT p.stock_quantity, p.price
        INTO v_stock, v_price
        FROM products AS p
        WHERE p.product_id = p_product_id;

        IF NOT FOUND THEN
            RETURN QUERY SELECT false, NULL::bigint, 'Product not found'::text;
        ELSE
            INSERT INTO missed_sales (product_id, customer_id, quantity_requested,
                                      stock_at_time, unit_price)
            VALUES (p_product_id, p_customer_id, p_quantity, v_stock, v_price);

            RETURN QUERY SELECT false, NULL::bigint, 'Product is out of stock'::text;
        END IF;
        RETURN;
    END IF;

    -- the order, its line and the stock movement
    INSERT INTO orders AS o (customer_id, order_date, status, total_amount)
    VALUES (p_customer_id, now(), 'pending', p_quantity * v_price)
    RETURNING o.order_id INTO v_order_id;

    INSERT INTO order_items (order_id, product_id, quantity, unit_price)
    VALUES (v_order_id, p_product_id, p_quantity, v_price);

    INSERT INTO inventory_log (product_id, change_qty, reason, created_at, note)
    VALUES (p_product_id, -p_quantity, 'sale', now(), 'order ' || v_order_id);

    RETURN QUERY SELECT true, v_order_id, 'Order placed'::text;
END;
$$;
