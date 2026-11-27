# Implemented improvement: a record of missed sales, and how long stock will last

## The decision it changes

**How much stock to buy for the next flash sale, and whether a product deserves one.**

Today Nana decides that from units sold. But units sold can never be more than the stock he had: a product with 50 units that 400 people wanted shows "50 sold", exactly like a product that 50 people wanted. The demand he turned away leaves no trace. `place_order` now refuses the 350 correctly, and before this change it forgot them the moment it did.

With this in place, after a flash sale he can see: 50 sold, 350 attempts turned away, from this many different customers, worth this much at the price on the day. That's the figure he needs to size the next order.

It has to exist *before* the first flash sale. Most improvements can be added later with nothing lost; demand can only be recorded while it happens.

## What was built

**`missed_sales`, a table** (created at the top of `sql/02_place_order.sql`). `place_order` adds one row each time it turns a buyer away for lack of stock:

| Column | Holds |
|---|---|
| `missed_id` | Identity, as in `stock_audit` |
| `product_id`, `customer_id` | Who wanted what |
| `quantity_requested` | How many they asked for |
| `stock_at_time` | The stock when they were refused: 0, or less than they asked for |
| `unit_price` | The price then, so missed units can be valued even after prices change |
| `missed_at` | When, with time zone |

The refusal branch already needed a second read to tell "no such product" from "out of stock". That read now also fetches the stock and price, so recording a missed sale adds one insert and no extra read.

**`flash_sale_planning`, a view** (`sql/06_flash_sale_planning.sql`), one row per product, over the 30 days before the report date:

| Column | Meaning |
|---|---|
| `stock_quantity` | Stock now |
| `units_ordered_30d`, `daily_rate` | Units on orders that weren't cancelled, and that divided by 30 |
| `days_left` | Stock ÷ daily rate: how long the stock lasts at the recent rate |
| `note` | "no orders in 30 days" when there's no rate to divide by |
| `missed_attempts`, `missed_units`, `missed_customers` | Refusals in the same window |

Sorted by days left, so the products about to run out come first. Products with no orders are kept, with days left empty, and sorted last: those with stock are dead stock, and those with missed sales but no orders are the clearest case for buying more.

## The judgement calls

**Units ordered count every order except cancelled ones. The Monday report counts only shipped and completed.** The two answer different questions: the report measures money spent; this measures stock leaving the shelf. `place_order` creates every new order as pending, so with the report's rule the newest demand would be invisible until it shipped, exactly when it matters most. Refunded orders count too, because the stock left; returned units come back through the stock log, not through this view. If I'm wrong and Nana wants pending orders excluded, days left will look longer than it is, and he will reorder later than he should.

**Only out-of-stock refusals are recorded.** That covers no stock at all and not enough stock (asking for 10 when 3 are left). A bad quantity, an unknown customer or an unknown product is an input error, not demand, and counting it would inflate the figure Nana buys against.

**Attempts and customers are shown separately.** A customer who retries five times during a flash sale makes five refusals. The number of different customers is the honest demand figure; attempts show how hard they tried. The race test shows why: its 350 refusals come from one customer.

**No foreign keys on `missed_sales`.** `race_test.py` deletes its test products when it finishes. A foreign key to `products` would make that delete fail, and the race test with it. So the test's rows stay behind, and the view joins to `products`, which leaves out rows for products that no longer exist.

**A refusal recorded before a product was created doesn't count for it.** The race test reuses the same product ids on every run (the largest id + 1,000 onwards), so the first real product given one of those ids would otherwise inherit hundreds of test refusals. The view compares `missed_at` with the product's `created_at`.

## Why the missed columns are empty on the lab data

The extract came with no record of refusals: nobody kept one, which is the problem this solves. The only refusals in the table are the race test's, and they are for products the test deletes and dated today, outside a window that ends on 1 September 2026. So every product shows 0 missed attempts. That's correct, not broken; the evidence that recording works comes from the race test and the tests below, not from the view.

## Evidence

**The race test, run unmodified.** Every run passes as before, and each run records 383 rows: one per refusal.

| Race test | Refusals the test reports | Rows recorded | Units | Different customers | Stock when refused |
|---|---|---|---|---|---|
| Test 1: two buyers, one unit, 25 rounds | 25 | 25, one per product | 25 | 1 | 0 |
| Test 2: 400 buyers, 50 units | 350 | 350 | 350 | 1 | 0 |
| Test 3: asking for 10 when 3 are left | 1 | 1 | 10 | 1 | 3 |
| Test 4: 12 buyers, 5 units | 7 | 7 | 7 | 1 | 0 |

The query behind it (run straight after the race test, before the next run adds to it):

    SELECT product_id, count(*), sum(quantity_requested), count(DISTINCT customer_id)
    FROM missed_sales
    GROUP BY product_id;

**The cost to a flash sale is small.** Test 2's wall clock (400 buyers, 50 units, 350 refused), before and after recording each refusal:

| `place_order` | Test 2 wall clock | Average |
|---|---|---|
| Before (no recording, audit trigger in place; runs 3 and 4 in `docs/measurement-report.md`) | 2.48 and 2.73 s | 2.61 s |
| After (recording each refusal; runs 5 to 7) | 3.17, 2.95 and 2.76 s | 2.96 s |

The runs with recording average about 0.35 s slower, the cost of 350 extra rows, but the two ranges nearly meet, and two or three runs each can't separate it cleanly from normal variation. Every run is under a third of the 10 seconds the brief allows. A refused buyer has already waited for the row lock; the insert goes to a separate table with no foreign key, so it holds no lock on `products`.

**The view returns in 137 to 155 ms** (`EXPLAIN ANALYZE`, three runs, 4,023 rows), well inside Nana's couple of seconds.

**Tests** in `sql/tests.sql`:

- **C5 / C5b:** the refused order for 999,999 units writes one row, with that quantity, the stock after C1's sale and the catalogue price.
- **C11:** the four input errors (C7 to C10) write nothing.
- **G1:** one row per product, 4,023.
- **G2:** product 5001 checked by hand: stock 90, 28 units in the window, 0.93 a day, 96.4 days left.
- **G3:** a product with no orders shows empty days left with its label, and sorts last.
- **G4:** two refusals from one customer count as 2 attempts, 5 units and 1 customer.
- **G5:** a refusal recorded the day before a product was created isn't counted for it: the table holds 1 row, the view counts 0. This is the guard against the race test's reused ids.

All write inside `BEGIN ... ROLLBACK`, so they leave nothing behind.

## Limits

- **It's a minimum.** It counts buyers who reached checkout. A shopper who saw "out of stock" on the product page and left isn't recorded; counting them would need the shop's website, not the database.
- **Days left inherits the stock figures.** For the 144 products whose stock the log can't explain (`docs/data-diagnosis.md`), it can be wrong.
- **Duplicated order lines inflate the rate** for the products they affect (diagnosis, check 19).
- **The window is fixed at 30 days**, ending on the report date. A product in a flash sale will show a spike; that's the point, but a 30-day rate after a sale overstates normal demand.
- **The table grows** by 383 rows each time the race test runs, all for deleted test products. They cost nothing in the view; to count them: `SELECT count(*) FROM missed_sales AS s WHERE NOT EXISTS (SELECT 1 FROM products AS p WHERE p.product_id = s.product_id);`
