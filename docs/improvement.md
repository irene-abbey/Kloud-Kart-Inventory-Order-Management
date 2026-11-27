# Implemented improvement: a status mapping table

## The problem it fixes

The top-ranked finding in the data diagnosis. `orders.status` holds 15 spellings of five values. A report that filters on exactly `completed`, as a first attempt naturally would, sees 22,091 completed orders worth 66.5 million, when there are 111,351 worth 339.6 million. It misses 80% of completed revenue, and every spending figure in the Monday report depends on it.

## What was built

A table, `order_status_map`, in `sql/03_monday_report.sql`:

| Column | Holds |
|---|---|
| `raw_status` | Each spelling exactly as stored, spaces and capitals included (primary key) |
| `status` | The standard value it stands for: pending, shipped, completed, refunded or cancelled |
| `is_spent` | Whether it counts as money spent: true for shipped and completed |

Reports join `orders.status` to `raw_status` instead of filtering on one spelling. The Monday report's `monday_spent_orders` view uses it, and any future report can do the same.

## Why a table, not the alternatives

- **A `CASE` inside one query** would fix only that query; every other report would need its own copy, and the copies would drift apart.
- **Rewriting the column and adding a CHECK constraint** would make the data clean, but the checkout application writes `status`. If it still sends an old spelling, the constraint would reject a real order at checkout. That risk is too high to take without access to the application.

The table leaves the original data untouched, carries no risk at checkout, and a new spelling means adding one row. What counts as spent is in one place, so if Nana decides refunded orders should count, it is a one-row change.

## Why this goes beyond the brief

The brief asks for a fast Monday report. It doesn't ask for the status problem to be fixed for anyone else. The table does that: it is a single, shared definition of what each status means and what counts as money spent, which any report, export or dashboard Adwoa builds next can join to. Without it, every new report would repeat the 80% mistake or carry its own copy of the fix. If Nana decides refunded orders count, he changes one row, and every report follows.

## Evidence

| Measure | Before | After |
|---|---|---|
| Completed orders found | 22,091 (exact match on `completed`) | 111,351 (every spelling of completed) |
| Completed revenue found | 66.5 million | 339.6 million |
| Spent revenue in the Monday report (shipped and completed, real customers, before the report date) | not available | 380,090,162.62 |
| Spellings in the data not in the table | 15 unhandled | 0 (test D1) |

Test D1 in `sql/tests.sql` lists any spelling in `orders` that the table doesn't cover. It returns 0 rows today, and a new spelling will appear there before it can distort a report.

## Limits

- A spelling not yet in the table counts as not spent until someone adds it.
- The column itself is still inconsistent. Once checkout is confirmed to send only the five values (question 4 in `questions.md`), the column can be rewritten from the table and a CHECK constraint added.

## A second, smaller improvement

`ANALYZE` on the report's small tables cut the Monday report from 475 ms to 138 ms. Details in `docs/measurement-report.md`.
