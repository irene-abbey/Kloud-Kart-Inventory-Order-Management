-- 03_monday_report.sql
-- Adwoa's Monday report as views: one row per customer (totals and rank),
-- one row per customer per month (spend and running total), and the top 100.
-- Run after M03_Resources/load.sql. Safe to run again.
-- Reasoning: docs/decisions/ADR-003-monday-report.md

DROP VIEW IF EXISTS monday_top_100, monday_monthly_spend,
                    monday_customer_summary, monday_spent_orders;


-- Status mapping: one row per spelling exactly as stored (spaces and capitals
-- included), the clean status it stands for, and whether it counts as spent.
-- Spent means shipped or completed (received). A spelling missing from this
-- table counts as not spent until it is added.
-- This file defines the mapping, so a rerun overwrites each row with the
-- values below: a change made here (say, refunded counted as spent) takes
-- effect the next time the file runs.

CREATE TABLE IF NOT EXISTS order_status_map (
    raw_status text PRIMARY KEY,
    status     text NOT NULL,
    is_spent   boolean NOT NULL
);

INSERT INTO order_status_map (raw_status, status, is_spent) VALUES
    (' completed', 'completed', true),
    ('COMPLETED',  'completed', true),
    ('Completed',  'completed', true),
    ('complete',   'completed', true),
    ('completed',  'completed', true),
    ('Shipped',    'shipped',   true),
    ('shipped',    'shipped',   true),
    ('Pending',    'pending',   false),
    ('pending',    'pending',   false),
    ('Refunded',   'refunded',  false),
    ('refunded',   'refunded',  false),
    ('CANCELLED',  'cancelled', false),
    ('Cancelled',  'cancelled', false),
    ('canceled',   'cancelled', false),
    ('cancelled',  'cancelled', false)
ON CONFLICT (raw_status) DO UPDATE
    SET status = EXCLUDED.status,
        is_spent = EXCLUDED.is_spent;


-- Report date: the report covers orders before this date. The extract ends on
-- 31 August 2026, so it is 1 September 2026 here; in production, Adwoa sets it
-- to the Monday the report runs. The id column allows one row only.

CREATE TABLE IF NOT EXISTS report_period (
    id          boolean PRIMARY KEY DEFAULT true CHECK (id),
    report_date date NOT NULL
);

-- DO NOTHING on a rerun: a date Adwoa has set is kept, not reset to the
-- extract's date.
INSERT INTO report_period (report_date) VALUES ('2026-09-01')
ON CONFLICT (id) DO NOTHING;


-- Statistics for the two small tables, so the planner estimates their rows
-- correctly. Without this it guessed 2,470 rows for the 1-row report_period,
-- judged the report expensive and spent most of its time compiling it (JIT):
-- 475 ms before, 138 ms after. Autovacuum won't analyze tables this small.
-- See docs/measurement-report.md.
ANALYZE order_status_map, report_period;

-- Orders that count as spending: a spent status, a customer that exists,
-- and dated before the report date.

CREATE VIEW monday_spent_orders AS
SELECT o.order_id, o.customer_id, o.order_date, o.total_amount
FROM orders AS o
JOIN order_status_map AS m ON m.raw_status = o.status
JOIN customers AS c ON c.customer_id = o.customer_id
CROSS JOIN report_period AS r
WHERE m.is_spent
  AND o.order_date < r.report_date;


-- One row per customer: total spent, order count and rank by total spent.
-- Customers with no spending are included, with 0.

CREATE VIEW monday_customer_summary AS
WITH customer_totals AS (
    SELECT s.customer_id,
           sum(s.total_amount) AS total_spent,
           count(*) AS order_count
    FROM monday_spent_orders AS s
    GROUP BY s.customer_id
)
SELECT c.customer_id,
       c.full_name,
       coalesce(t.total_spent, 0) AS total_spent,
       coalesce(t.order_count, 0) AS order_count,
       rank() OVER (ORDER BY coalesce(t.total_spent, 0) DESC) AS spend_rank
FROM customers AS c
LEFT JOIN customer_totals AS t ON t.customer_id = c.customer_id;


-- One row per customer per month with spending, for the 12 months before the
-- report date, with a running total that restarts for each customer.

CREATE VIEW monday_monthly_spend AS
WITH monthly AS (
    SELECT s.customer_id,
           date_trunc('month', s.order_date)::date AS month,
           sum(s.total_amount) AS month_spend
    FROM monday_spent_orders AS s
    CROSS JOIN report_period AS r
    WHERE s.order_date >= r.report_date - INTERVAL '12 months'
    GROUP BY s.customer_id, date_trunc('month', s.order_date)
)
SELECT m.customer_id,
       m.month,
       m.month_spend,
       sum(m.month_spend) OVER (PARTITION BY m.customer_id
                                ORDER BY m.month) AS running_total
FROM monthly AS m;


-- The top 100 by total spent. Ties share a rank, so a tie at 100 returns
-- more than 100 rows.

CREATE VIEW monday_top_100 AS
SELECT *
FROM monday_customer_summary
WHERE spend_rank <= 100;