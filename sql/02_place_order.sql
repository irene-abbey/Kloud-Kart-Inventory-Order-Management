-- 02_place_order.sql
-- place_order: sells p_quantity units of one product to one customer, or
-- refuses with a reason. One call is one transaction: the stock decrement,
-- the order, its line and the stock movement are written together or not at all.
-- Run after 01_schema_changes.sql: the inserts rely on its sequences for the ids.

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
        IF NOT EXISTS (SELECT 1 FROM products AS p
                       WHERE p.product_id = p_product_id) THEN
            RETURN QUERY SELECT false, NULL::bigint, 'Product not found'::text;
        ELSE
            RETURN QUERY SELECT false, NULL::bigint, 'Product is out of stock'::text;
        END IF;
        RETURN;
    END IF;

    -- the order, its line and the stock movement
    INSERT INTO orders AS o (customer_id, order_date, status, total_amount)
    VALUES (p_customer_id, now(), 'completed', p_quantity * v_price)
    RETURNING o.order_id INTO v_order_id;

    INSERT INTO order_items (order_id, product_id, quantity, unit_price)
    VALUES (v_order_id, p_product_id, p_quantity, v_price);

    INSERT INTO inventory_log (product_id, change_qty, reason, created_at, note)
    VALUES (p_product_id, -p_quantity, 'sale', now(), 'order ' || v_order_id);

    RETURN QUERY SELECT true, v_order_id, 'Order placed'::text;
END;
$$;