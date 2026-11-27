-- 04_low_stock_rollup.sql
-- Low stock rolled up through the category tree, at any depth: one row per
-- category, counting its own products and every category below it, plus one
-- Uncategorised row for products with no category.
-- Run after M03_Resources/load.sql. Safe to run again.
-- Reasoning: docs/decisions/ADR-004-low-stock-rollup.md


-- Threshold: a product is low when its stock is above 0 and below this.
-- The id column allows one row only.

CREATE TABLE IF NOT EXISTS low_stock_setting (
    id        boolean PRIMARY KEY DEFAULT true CHECK (id),
    threshold integer NOT NULL CHECK (threshold > 0)
);

-- DO NOTHING on a rerun: a threshold Nana has set is kept, not reset to 5.
INSERT INTO low_stock_setting (threshold) VALUES (5)
ON CONFLICT (id) DO NOTHING;


-- Statistics for the one-row setting table, for the same reason as in
-- 03_monday_report.sql: without them the planner guesses thousands of rows.
ANALYZE low_stock_setting;

DROP VIEW IF EXISTS low_stock_by_category;

CREATE VIEW low_stock_by_category AS
WITH RECURSIVE tree (ancestor_id, descendant_id) AS (
    -- every category is paired with itself, so each one gets its own row,
    -- including Clearance (missing parent) and the two in a loop
    SELECT c.category_id, c.category_id
    FROM categories AS c

    UNION ALL

    -- then with every category below it, one level at a time
    SELECT t.ancestor_id, c.category_id
    FROM tree AS t
    JOIN categories AS c ON c.parent_id = t.descendant_id
) CYCLE descendant_id SET is_cycle USING path
-- CYCLE stops the walk when it would revisit a category (9001 -> 9002 ->
-- 9001); the row where the loop closes is kept, marked is_cycle, and left
-- out of the counts below so nothing is counted twice

SELECT t.ancestor_id AS category_id,
       a.category_name,
       count(p.product_id) FILTER (WHERE p.stock_quantity = 0)
           AS out_of_stock_products,
       count(p.product_id) FILTER (WHERE p.stock_quantity > 0
                                     AND p.stock_quantity < s.threshold)
           AS low_stock_products,
       -- true when the walk down from this category came back to it: a loop,
       -- so the category rolls up into no top-level category
       EXISTS (SELECT 1 FROM tree AS l
               WHERE l.ancestor_id = t.ancestor_id
                 AND l.is_cycle) AS in_category_loop
FROM tree AS t
JOIN categories AS a ON a.category_id = t.ancestor_id
LEFT JOIN products AS p ON p.category_id = t.descendant_id
CROSS JOIN low_stock_setting AS s
WHERE NOT t.is_cycle
GROUP BY t.ancestor_id, a.category_name

UNION ALL

SELECT NULL,
       'Uncategorised',
       count(*) FILTER (WHERE p.stock_quantity = 0),
       count(*) FILTER (WHERE p.stock_quantity > 0
                          AND p.stock_quantity < s.threshold),
       false
FROM products AS p
CROSS JOIN low_stock_setting AS s
WHERE p.category_id IS NULL;