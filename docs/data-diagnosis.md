# Data diagnosis

The most dangerous problem is order status: 116,394 orders (73%) are spelled differently from the five standard values, so a report that filters on exactly `completed` misses 273.1 million of 339.6 million in completed revenue (80%). Next is negative stock, with 14 products below zero (27 units sold that didn't exist) and 144 products whose stock doesn't match the log, followed by 2,279 order totals that differ from their lines by 3.76 million (about 1% of completed revenue). Fix the status spellings first: it is the largest cost, every spending figure in the Monday report depends on it, and mapping 15 spellings to five values is the simplest fix on the list. In all, 45 checks were run: 21 found problems, 2 of which need review before they count as findings, and one more problem, a loop between two categories, was found while building the low-stock rollup.

## How to rerun this diagnosis

- **Counts:** `sql/integrity_checks.sql`, one row per check:
      docker exec -w /lab -i kloudkart psql -U postgres -d kloudkart_lab -f sql/integrity_checks.sql

- **Costs and evidence:** `sql/explore_diagnosis.sql`. Each query runs on its own, and its result is written in its comment.
- **Data:** the bundle in `M03_Resources`, loaded with `schema.sql` and `load.sql` on 24 November 2026.
- **Figures are from the data as loaded**, before any of the changes in `sql/01` to `sql/05`. On a database where those have run, some counts differ: for example, check 8c finds 0 products below zero after ADR-002.

## Findings ranked by cost

| Rank | Finding | Check | Count | Cost to Nana |
|---|---|---|---|---|
| 1 | Order status spelled differently | 2 | 116,394 orders (73%) not in a standard spelling | A filter on exactly `completed` misses 89,260 of 111,351 completed orders: 273.1 million of 339.6 million in revenue (80%) |
| 2 | Negative stock, and stock that doesn't match the log | 8c, 15 | 14 products below zero; 144 products whose stock doesn't match the log | 27 units sold that didn't exist; each oversale costs a refund, an apology and a review |
| 3 | Order totals that differ from their lines | 1 | 2,279 orders | 3.76 million of errors in total (about 1% of completed revenue); stored totals run 2.67 million below their lines overall |
| 4 | Customers sharing an email | 20 | 1,068 customers in 533 groups | Up to 535 extra accounts could split one person's spending; can't be bounded without checking which groups are families |
| 5 | Order lines whose order doesn't exist | 3 | 692 lines | 826,328 (about 0.24% of completed revenue) |
| 6 | Orders whose customer doesn't exist | 5 | 210 orders | 665,181 (about 0.2% of completed revenue) |

### Why this order

A filter on exactly `completed` misses 80% of completed revenue, so the Monday report shows about a fifth of the real spending. It hits every figure that filters on status, and Nana sees it every week.

Negative stock is small in money (27 units), but it is the one finding that already hurts customers: each oversale means a refund, an apology and a review. It also undermines the low-stock view, the other thing Nana relies on. So it ranks second: it affects far fewer orders than the status problem, although each one hurts a customer directly.

Order totals rank third: 3.76 million of errors, about 1% of completed revenue, spread across 2,279 orders, and nobody can say which figure is right. Revenue reads 2.67 million lower from stored totals than from the lines, so two reports can disagree without either being wrong. It ranks above shared emails because its cost is measured, and below negative stock because it doesn't hurt customers directly.

Shared emails rank fourth: up to 535 extra accounts could split one person's spending, which could move customers into or out of the top 100 that the brief asks for. That can't be bounded without checking which groups are families.

Order lines with no order rank fifth: 826,328, about 0.24% of completed revenue. They only affect figures built from order lines, and it is a known amount that can be subtracted.

Orders whose customer doesn't exist rank last: 665,181, about 0.2% of completed revenue, the smallest amount. They make per-customer totals fall short of revenue, but they don't change the revenue figure itself.

### What to fix

| Rank | Finding | Fix | Risk |
|---|---|---|---|
| 1 | Order status spelled differently | A mapping table, `order_status_map`: each of the 15 spellings as stored, the standard value it stands for (so `complete` is `completed` and `canceled` is `cancelled`), and whether it counts as spent. Reports join to it instead of filtering on one spelling. Implemented in `sql/03_monday_report.sql` (ADR-003) | A new spelling counts as not spent until a row is added; test D1 catches it. Rewriting the column and adding a CHECK constraint was considered and rejected: it would reject real orders from any app still sending the old spellings |
| 2 | Negative stock, and stock that doesn't match the log | Do a physical stock take for the 14 products below zero and the 144 that don't match, correct the figures, and stop sales that would take stock below 0 | Rebuilding stock from the log would carry over its own faults (the 458 doubled sale groups and 120 movements with no product); blocking sales while stock is still wrong turns away real orders |
| 3 | Order totals that differ from their lines | Choose the lines as the source of truth, recompute the 2,279 totals from them, and work totals out from the lines from then on instead of storing them | The lines have faults of their own (148 with no price, 577 pairs of identical lines), so recomputed totals inherit them; stored totals may include shipping or discounts the lines don't show |
| 4 | Customers sharing an email | Review the 533 groups, merge the ones that are one person under a single customer id, and stop new accounts with an email already in use after `LOWER(TRIM)` | Merging a family into one person inflates one customer's spend and can't easily be undone; keep a record of the old ids |
| 5 | Order lines whose order doesn't exist | Restore the missing orders from the source system if possible; otherwise move the 692 lines into a separate table, then add a foreign key on `order_items.order_id` | Deleting them loses 826,328 that may be real sales whose order rows went missing; the foreign key can't be added until every line is resolved |
| 6 | Orders whose customer doesn't exist | Restore the missing customers from the source system, then add a foreign key on `orders.customer_id` | Grouping the 210 orders under one placeholder customer would put 665,181 on a single account and push it into the top 100; exclude any placeholder from the ranking |

## Other findings

| Check | What is wrong | Count | Impact |
|---|---|---|---|
| 1c, 7i | Order lines with no unit price | 148 lines in 147 orders (28 orders have no usable line at all) | Those orders' totals can't be checked against their lines, and revenue built from lines leaves these lines out |
| 7c | Products with no category | 37 products | They sit outside the category tree, so a rollup through the tree never counts them. The rollup gives them an Uncategorised row (ADR-004) |
| 9 | Category whose parent doesn't exist | 1 category (Clearance) | Its branch is cut off from the tree. It has no products or subcategories today, so nothing is lost; the rollup treats it as top-level (ADR-004) |
| Rollup | Two categories that are each other's parent | 2 categories: Promotions (9002) and Seasonal Promotions (9001) | Found while building the low-stock rollup. A walk down from the top never reaches them, so their 6 products, 2 of them low, sit outside every top-level category. The rollup counts and flags them (ADR-004) |
| 12 | Stock movements for a product that doesn't exist | 120 movements | The audit trail can't tie them to any product, so stock can't be explained from the log |
| 18 | Stock movements recorded more than once | 518 groups (458 sales, 60 restocks); 20 written with back-to-back ids | Identical product, quantity, reason, time and note, so most are likely double-written. The 458 sale groups may make stock look lower than it is. |
| 19 | The same product on more than one line of an order | 616 pairs in 615 orders: 577 exact copies, 39 differing | The 577 exact copies most likely double that sale; the 39 with a different price or quantity could be legitimate split lines |
| 8g, 21 | Order lines with a unit price of 0 | 152 lines | Confirmed as the only lines far from the catalogue price. They add nothing to revenue; a 0 price may be a promotion, so check before calling it a fault. |
| 8i | Orders dated in the future | 15 orders | They land in months that haven't happened yet, which distorts the monthly spend in the Monday report. Counted against the end of the extract (31 August 2026) instead of the day of the check, 24 orders fall outside it; the Monday report leaves all 24 out (ADR-003) |
| 16 | Units sold (shipped and completed) that don't match sale movements in the log | 158 products | The log can't fully explain these products' sales. Likely linked to the doubled sale groups (check 18) and duplicated order lines (check 19), not yet confirmed |

## Looked wrong but isn't

| What looked wrong | Why it isn't a fault | Evidence |
|---|---|---|
| 262,088 stock movements with a negative change | A sale takes stock out, and the schema says negative means outward movement | `schema.sql` comment on `change_qty`; check 14 found no sale with a positive change |
| Free-text reasons in the stock log | Unlike status, all six reasons are spelled consistently, with no nulls | Check 13: 0 |
| Stock movements against their reason | Every sale and damage is negative, and every restock and return is positive | Check 14: 0 |
| Products whose stock has no history | Every product with stock has at least one movement in the log | Check 17: 0 |
| Customers sharing an email | Some groups may be families sharing one address, so not every shared email is a duplicate person | Check 20; listed as finding 4, with that caveat |
| 90 stock movements with a change of 0 (check 8j) | All 90 are stock takes; a count that found nothing to change records 0 | `explore_diagnosis.sql`: zero changes by reason, stock_take 90 only |
| Units sold not matching sale movements for 3,886 products (check 16) | The first rule counted pending and refunded orders as sold. The log records a sale once an order is shipped or completed | `explore_diagnosis.sql`: with that rule, 158 products differ |

## Checks needing review

These results look too large to be true, which suggests the check's rule, not the data, is wrong. They're not counted as findings until reviewed.

| Check | Result | Why it needs review | What I would check next |
|---|---|---|---|
| 22a: unusually large quantities | 16,768 order lines | The IQR rule doesn't suit small whole-number quantities: if Q3 is 2, anything above 3.5 is flagged | Look at the spread of quantities, then choose a rule that fits it |
| 22b: unusually large order totals | 18,323 orders | Same rule, same problem | As for 22a |

## Checked and clean

These checks returned 0:

- **Orders:** no stored total missing (1b); no order without lines (4); no order without a customer id (7d) or an order date (7e); no negative or zero totals (8h).
- **Order lines:** none pointing at a missing product (6); none without an order (7f), a product (7g) or a quantity (7h); no negative or zero quantities (8d, 8e); no negative unit prices (8f).
- **Products:** none without a price (7a) or a stock quantity (7b); no negative or zero prices (8a, 8b); none pointing at a missing category (11).
- **Categories:** none that is its own parent (10).
- **Stock log:** no movement without a product (7j) or a change quantity (7k); reasons consistently spelled (13); signs match reasons (14); every product with stock has a history (17).

## Considered, not checked

These don't affect any figure Nana relies on.

| Check | Reason |
|---|---|
| Repeated ids | Impossible: every table has a primary key, which the database enforces |
| The same category name twice under one parent | The parent's totals stay correct |
| Products sold, or stock moved, before the product was created | `created_at` may be the date the row was loaded, so it can't be judged |
| Dates in the future for customers, products and the log | Not used in the Monday report or the low-stock view |
| Blank names and emails | Totals are unaffected |
| Email shape, phone formats, city spellings | No report uses them; the Monday report is per customer, not per city |
| Stray spaces | Handled where it matters, by `lower(trim(...))` in checks 2 and 20 |
 