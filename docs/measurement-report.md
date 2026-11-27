# Measurement report

- **Date:** 27 November 2026
- **Database:** `kloudkart_lab`, PostgreSQL 18 in Docker, on one laptop
- **Data:** the bundle as loaded (159,384 orders, 40,420 customers), plus the changes in `sql/01` to `sql/05`
- **Method:** `EXPLAIN ANALYZE` on each view, run from psql in the terminal. Single runs; times vary from run to run, so small differences are not meaningful.

## 1. The Monday report: statistics on the small tables

### Before

| View | Execution time | Of which JIT compilation |
|---|---|---|
| `monday_top_100` | 475 ms | 316 ms |
| `monday_monthly_spend` | 492 ms | 369 ms |

What the plans showed:

- Reading all of `orders` (sequential scan) took about 3 ms. The data was not the problem.
- The planner estimated 2,470 rows for `report_period`, which has 1, and 435 for `order_status_map`, which has 7 spent rows. The two tables had never been analyzed, so PostgreSQL had no statistics and used a default guess.
- Multiplied through the joins, the guess made the query look very expensive (an estimated cost of about 2 million for the top 100, and about 3 billion for the monthly view). Above a set cost, PostgreSQL compiles the query to machine code first (JIT). Here the compiling took most of the time.
- Autovacuum analyzes a table only after about 50 rows change. These tables hold 1 and 15 rows, so they could stay unanalyzed indefinitely.

### The change

`ANALYZE order_status_map, report_period;` at the end of the inserts in `sql/03_monday_report.sql`, and `ANALYZE low_stock_setting;` in `sql/04_low_stock_rollup.sql`, so a fresh load gets the statistics too.

### After

| View | Before | After | Change | JIT |
|---|---|---|---|---|
| `monday_top_100` | 475 ms | 138 ms | −71% | none |
| `monday_monthly_spend` | 492 ms | 271 ms | −45% | none |

`report_period` is now estimated at 1 row and `order_status_map` at 7. The estimated costs fell to about 11,000 and 7,000, below the JIT threshold.

## 2. The same report built the naive way

To show what the design is worth, not just assert it: a common way to build this report is one lookup of the orders per customer. Timed on the same data, the same laptop and the same session settings, with no index on `orders.customer_id`:

    SELECT c.customer_id,
           (SELECT sum(o.total_amount)
            FROM orders AS o
            JOIN order_status_map AS m ON m.raw_status = o.status
            WHERE o.customer_id = c.customer_id
              AND m.is_spent
              AND o.order_date < '2026-09-01') AS total_spent
    FROM customers AS c;

| Version | What it computes | Time |
|---|---|---|
| Per-customer lookup (naive) | Total spent only | Did not finish in 120 s; cancelled (`statement_timeout`) |
| `monday_top_100` (built) | Total spent, order count and rank for every customer | 138 ms |

The naive version scans the orders once per customer: 40,420 times. The view reads the orders once and groups them. That makes it at least 870 times faster while computing more. This pattern, repeated per month for the monthly figures, is a likely explanation for a report that takes 40 minutes.

## 3. The low-stock rollup

`EXPLAIN ANALYZE SELECT * FROM low_stock_by_category;` on the same data:

| View | Rows | Time | Nana's budget |
|---|---|---|---|
| `low_stock_by_category` | 95 (94 categories + Uncategorised) | 3.75 ms | a couple of seconds |

The plan shows the recursive walk ran four levels deep (`Recursive Union`, `loops=4`) without the depth being written anywhere, and that the `CYCLE` clause dropped the 2 rows where the Promotions loop closes (`Rows Removed by Filter: 2`). The category table is small (94 rows), so the rollup's time depends mostly on the number of products, which a single scan handles.

## 4. Tested and not kept

### An index

Not added. The report needs most of `orders` (about 124,000 of 159,384 rows are spent orders before the report date), and the full scan of the table takes about 6 to 7 ms. An index helps a query that picks out a few rows; for one that reads most of the table, a full scan is already the right plan.

### More memory per query (`work_mem`)

Both plans wrote a few megabytes to disk for sorting and grouping, because `work_mem` is at its default of 4 MB. Tested at 16 MB on `monday_monthly_spend`:

| `work_mem` | Execution time | Sort | Grouping written to disk |
|---|---|---|---|
| 4 MB (default) | 271 ms | on disk, 2.5 MB | 7.0 MB |
| 16 MB | 292 ms | in memory | 1.6 MB |

The disk writes shrank but the time did not improve (292 against 271 ms is within run-to-run variation), so the setting is not changed.

## 5. Placing orders under load (`race_test.py`)

Flash sale: 400 buyers at once for 50 units of one product.

| Run | Audit trigger on `products` | Result | Time |
|---|---|---|---|
| 1 | no | 50 sold, 350 refused, 0 errors | 2.63 s |
| 2 | no | 50 sold, 350 refused, 0 errors | 2.17 s |
| 3 | yes | 50 sold, 350 refused, 0 errors | 2.48 s |
| 4 | yes, fresh load | 50 sold, 350 refused, 0 errors | 2.73 s |
| 5 | yes, plus missed-sales recording | 50 sold, 350 refused, 0 errors | 3.17 s |
| 6 | yes, plus missed-sales recording | 50 sold, 350 refused, 0 errors | 2.95 s |
| 7 | yes, plus missed-sales recording | 50 sold, 350 refused, 0 errors | 2.76 s |

The brief's flash sale is 400 orders in 10 seconds. Every run handled it in 3.2 seconds or less. Without the trigger the runs took 2.17 and 2.63 s; with it, 2.48 and 2.73 s. The ranges overlap, so any cost of the trigger is within run-to-run variation; more runs would be needed to measure it. Runs 5 to 7 add missed-sales recording; see `docs/improvement.md.`

## What this means

**Adwoa's report is slow because of how it's built, not because of the data or the server.** On the same 159,384 orders, the new report produces the top 100 in about a seventh of a second and the monthly figures in about a quarter of a second, on an ordinary laptop. Reading every order takes a few thousandths of a second. Adwoa's report takes about 40 minutes, so the time is most likely going into how it is put together, for example working customer by customer, or building the running total step by step. I haven't seen her report, so I can't say which. A bigger server would at best make it somewhat faster, while rebuilding the report brings it under a second and costs nothing.

**One small change was made, and two were tested and not kept.**

- **Changed:** the database now has statistics on the two small tables the report uses (one line each in `sql/03` and `sql/04`). Without them, PostgreSQL guessed badly, decided the report was enormous, and spent most of its time preparing for work it never had to do. This cut the times by 45 to 71%.
- **Not added: an index.** The report reads nearly every order, and for that a straight read of the table is already the fastest way.
- **Not changed: the memory setting.** Giving each query more memory didn't make it faster. Every setting left alone is one less thing his team has to maintain.

**Taking orders is fast enough for a flash sale.** 400 buyers competing for 50 units were all served in 2.2 to 3.2 seconds, under a third of the 10 seconds the brief allows, with exactly 50 sold every time. The audit trail adds one record to each sale; on these single runs its cost was too small to tell apart from normal variation.

**What to measure again as Kloud Kart grows.** At 10 to 100 times today's orders (1.6 to 16 million):

- **Time the Monday report again.** It reads every order, so its time will grow roughly in step with the number of orders, from well under a second today towards 15 to 30 seconds at 100 times.
- **Check whether sorting spills to disk.** If it does and the report slows, that is when more memory per query becomes worth testing again.
- **Consider an index on order dates.** The monthly figures cover only the last 12 months. Once years of history build up, those 12 months become a small share of all orders, and an index starts to pay off.
- **Consider storing finished months.** A month that has ended never changes, so past monthly totals could be saved once instead of recalculated every Monday.
- **Run `race_test.py` again with more buyers than 400.** The flash-sale speed depends on how many buyers want the same product at once, not on how many orders exist, so a bigger sale is the test that matters. Check the connection limit (currently 500) too.