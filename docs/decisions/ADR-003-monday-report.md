# ADR-003: The Monday report as views over a status map and a report date

- **Status:** Accepted
- **Date:** 27 November 2026
- **Files:** `sql/03_monday_report.sql`, `sql/tests.sql` (part D)

## Context

Every Monday, Adwoa produces a report for Nana: each customer's total spent and order count, monthly spend over the trailing 12 months with a running total, and the top 100 customers. It takes about 40 minutes. Three findings from the diagnosis decide whether its figures are right:

- **Status:** 15 spellings of five real values. A filter on exactly `completed` misses 80% of completed revenue (finding 1).
- **Dates:** the extract runs from 2 August 2025 to 31 August 2026 (D6), but 24 orders are dated on or after 1 September 2026. The diagnosis counted 15 in the future when it ran; the other 9 fall between the end of the extract and that day.
- **Missing customers:** 210 orders point at customers that don't exist (finding 6).

The status lifecycle is pending → shipped → completed (received).

## Decisions

### 1. Spent means shipped or completed

Shipped orders are paid for and on their way, so they count. Excluded:

- pending, which isn't paid for yet and may still be cancelled;
- refunded, because the money went back;
- cancelled.

If Nana counts refunded orders as money spent, these totals come out lower than his.

Check 16 in the diagnosis counted refunded orders as sold. That is about stock leaving the shelf; this is about money kept, so the two rules differ on purpose.

### 2. The 12 months run back from a report date in a one-row table

`report_period` holds one date. For this extract it is 1 September 2026, so the 12 months are September 2025 to August 2026. In production, Adwoa sets it to the Monday she runs the report.

Anything on or after the report date is left out, which removes all 24 out-of-range orders without hard-coding them. Total spent and order count cover all orders before the report date, not just the 12 months: the brief lists them separately from the monthly figures, and the data only spans 13 months.

A rerun keeps the date Adwoa has set (`ON CONFLICT DO NOTHING`).

### 3. The status mapping lives in a table, `order_status_map`

All 15 spellings exactly as stored, the status each one stands for, and whether it counts as spent. Chosen over two alternatives:

- **A `CASE` inside the view:** only this report would benefit, and every other query would need its own copy.
- **Rewriting the column and adding a CHECK constraint:** the checkout application writes `status`, so if it still sends one of the old spellings, a constraint would reject real orders at checkout.

With a table, the original data stays as it was, there's no risk at checkout, and a new spelling means adding one row. This file defines the mapping, so a rerun overwrites each row (`ON CONFLICT DO UPDATE`).

This changes the recommendation in the data diagnosis, which proposed rewriting the column and adding a CHECK constraint. The diagnosis's fix table has been updated to match.

### 4. The top 100 by total spent, with `RANK()`

Customers who spent the same share a rank, so a tie at 100 returns 101 or more rows rather than dropping a customer at random. `ROW_NUMBER()` would always give exactly 100, but who gets cut would depend on row order. Today there is no tie inside the top 100 (D3: 100 rows, max rank 100).

### 5. Missing customers are left out of the per-customer views

There's no one to attribute those orders to. Among the 210, 155 have a spent status before the report date, worth 427,668.87 (D5). The per-customer totals fall short of revenue by exactly that much.

### Also decided

- **Order values are the stored `total_amount`**, not the sum of the lines. 2,279 orders don't match their lines (check 1a), so the choice is stated.
- **The monthly view only has rows for months with spending**, not twelve rows per customer padded with zeros: 101,563 rows. The running total is still correct, because it adds up month by month.
- **The running total starts at the beginning of the 12 months.** By the last month it equals the customer's spend over those 12 months.
- **The shape:** four views. `monday_spent_orders` (the filter), `monday_customer_summary` (one row per customer), `monday_monthly_spend` (one row per customer per month) and `monday_top_100`.
- **Statistics:** the file runs `ANALYZE` on the two small tables. Without it the report took 475 ms, mostly compiling; with it, 138 ms (see the measurement report).

### How the report is fast

The report reads `orders` once and works out every customer's figures in that single pass: `GROUP BY` for the totals, window functions for the running total (`sum(...) OVER (PARTITION BY customer_id ORDER BY month)`) and the ranking (`rank() OVER (...)`). A report that queried each customer or each month separately, or built the running total by joining every month to every earlier month, does the same work thousands of times. Statistics on the two small tables keep the planner from over-preparing (475 ms to 138 ms for the top 100; `docs/measurement-report.md`). No index, no bigger server.

### What a naive build would have cost later

- **A filter on exactly `completed`:** the report would show a fifth of real spending, every week, with nothing to show it was wrong.
- **The date hard-coded in the query:** someone has to edit SQL every Monday, and one forgotten edit reports the wrong year.
- **A `CASE` copied into each report:** the copies drift apart, and two reports disagree on what was spent.

## Evidence

`sql/tests.sql`, part D, on `kloudkart_lab`:

| Test | Expected | Result |
|---|---|---|
| D1. Spellings not in the map | 0 | 0 |
| D2. Spent orders against per-customer totals | equal | 380,090,162.62 both |
| D3. The top 100 | 100 rows, max rank 100 | 100, 100 |
| D4. The months | Sep 2025 to Aug 2026, 12 months | as expected; 101,563 rows |
| D5. Spent orders with no customer | 155, 427,668.87 | 155, 427,668.87 |
| D6. The extract's dates | last 31 Aug 2026, 24 after, first 2 Aug 2025 | as expected |

## Consequences

- **Spent revenue before the report date is 380,090,162.62**, against 339.6 million of completed revenue in the diagnosis. The difference is that this counts shipped orders as well, and leaves out missing customers and out-of-range dates.
- **A spelling not yet in the map counts as not spent** until someone adds it. Test D1 catches it.
- **New orders from `place_order` are `pending`**, so they don't count until they're shipped. That is deliberate.
- **Shared emails are not merged** (finding 4), so one person split across accounts is ranked as separate customers.
- **Stored totals carry the 2,279 mismatches** from check 1a.
