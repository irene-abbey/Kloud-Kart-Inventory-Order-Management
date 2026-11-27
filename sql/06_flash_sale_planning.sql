-- 06_flash_sale_planning.sql
-- How long each product's stock will last, and how much demand it turned
-- away: one row per product, over the 30 days before the report date.
-- Run after 02_place_order.sql (missed_sales) and 03_monday_report.sql
-- (order_status_map and report_period). Safe to run again.
-- Reasoning: docs/improvement.md
--
-- Two rules differ from the Monday report on purpose:
-- * Units ordered count every order except cancelled ones: pending, shipped,
--   completed and refunded. The report counts money spent; this counts stock
--   leaving the shelf. place_order creates orders as pending, so the spent
--   rule would ignore every new order until it shipped, and the newest demand
--   would be missing when it matters most.
-- * Orders from customers missing from customers still count: the stock left
--   either way.
-- The window uses the report date, so Adwoa's Monday setting moves both.
-- missed_at is a timestamptz; report_date is turned into a time at midnight
-- in the server's time zone (UTC, the same as Accra).

DROP VIEW IF EXISTS flash_sale_planning;

CREATE VIEW flash_sale_planning AS
WITH win AS (
    SELECT report_date - 30 AS window_start,
           report_date      AS window_end
    FROM report_period
), ordered AS (
    SELECT oi.product_id, sum(oi.quantity) AS units
    FROM order_items AS oi
    JOIN orders AS o           ON o.order_id = oi.order_id
    JOIN order_status_map AS m ON m.raw_status = o.status
    CROSS JOIN win AS w
    WHERE m.status <> 'cancelled'
      AND o.order_date >= w.window_start
      AND o.order_date <  w.window_end
    GROUP BY oi.product_id
), missed AS (
    -- A refusal recorded before the product was created can't be that
    -- product's demand. This matters because race_test.py reuses the same
    -- fixture ids on every run (the largest id + 1000 onwards) and leaves its
    -- missed_sales rows behind: without this, the first real product to take
    -- one of those ids would inherit hundreds of test refusals.
    SELECT s.product_id,
           count(*)                      AS attempts,
           sum(s.quantity_requested)     AS units,
           count(DISTINCT s.customer_id) AS customers
    FROM missed_sales AS s
    JOIN products AS p ON p.product_id = s.product_id
    CROSS JOIN win AS w
    WHERE s.missed_at >= w.window_start
      AND s.missed_at <  w.window_end
      AND (p.created_at IS NULL OR s.missed_at >= p.created_at)
    GROUP BY s.product_id
)
SELECT p.product_id,
       p.product_name,
       p.stock_quantity,
       coalesce(od.units, 0)                          AS units_ordered_30d,
       round(coalesce(od.units, 0) / 30.0, 2)         AS daily_rate,
       round(p.stock_quantity / (od.units / 30.0), 1) AS days_left,
       CASE WHEN od.units IS NULL THEN 'no orders in 30 days' END AS note,
       coalesce(ms.attempts, 0)                       AS missed_attempts,
       coalesce(ms.units, 0)                          AS missed_units,
       coalesce(ms.customers, 0)                      AS missed_customers
FROM products AS p
LEFT JOIN ordered AS od ON od.product_id = p.product_id
LEFT JOIN missed  AS ms ON ms.product_id = p.product_id
ORDER BY days_left NULLS LAST, p.product_id;
