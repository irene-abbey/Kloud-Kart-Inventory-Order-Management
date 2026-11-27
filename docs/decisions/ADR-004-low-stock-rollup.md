# ADR-004: The low-stock rollup as a recursive view

- **Status:** Accepted
- **Date:** 27 November 2026
- **Files:** `sql/04_low_stock_rollup.sql`, `sql/tests.sql` (part E)

## Context

Nana wants to see which categories have products running low, counted up through the category tree: a low product in a subcategory also counts towards every category above it. The depth of the tree must not be hard-coded.

The tree has 94 categories, 7 of them top-level. Three things in the data affect the rollup:

- 37 products have no category (check 7c).
- 1 category, Clearance, points at a parent that doesn't exist (check 9).
- 2 categories, Promotions (9002) and Seasonal Promotions (9001), are each other's parent, so a walk down from the top never reaches them. Seasonal Promotions holds 6 products, 2 of them low (0 and 3 units).

Stock across the 4,023 products:

| Stock | Products | Share |
|---|---|---|
| 0 | 591 | 15% |
| below 5 | 1,424 | 35% |
| below 10 | 1,949 | 48% |
| below 20 | 2,225 | 55% |

## Decisions

### 1. Low means below 5, in a one-row setting table

`low_stock_setting` holds the threshold, starting at 5. Below 10 flags almost half the catalogue (48%), which isn't something Nana can read at a glance. A setting table lets him change it without anyone editing the view, and a rerun keeps his value (`ON CONFLICT DO NOTHING`). A CHECK keeps it above 0.

### 2. Out of stock is its own column, and the two columns don't overlap

Running out is more urgent than running low. `out_of_stock_products` counts stock of 0; `low_stock_products` counts stock from 1 up to just below the threshold. Together they add up to everything needing attention, with nothing counted twice.

### 3. Products with no category get an Uncategorised row

Twelve of the 37 are below 5, and six of those are at zero. Leaving them out would hide exactly the shortages Nana asked to see, and the row keeps the gap visible until someone assigns their categories.

### 4. The category with a missing parent is treated as top-level

Clearance has no products or subcategories today, so no numbers change. Keeping it in the tree means anything added to it later is counted, not lost. The design gives it this without special code: every category gets its own row.

### 5. The loop is counted and flagged

The recursive walk starts from every category, not only the top-level ones, so the two categories in the loop still get rows, each counting its own products and the other's. A `CYCLE` clause stops the walk when it would revisit a category; without it the query never finishes. The column `in_category_loop` marks both rows, because they roll up into no top-level category. The real parent is a question for Nana (`docs/questions.md`).

The flag only marks a category that is itself in a loop. A category above a loop would count the loop's products but show false. No category sits above this loop today.

## Evidence

`sql/tests.sql`, part E, on `kloudkart_lab`:

| Test | Result |
|---|---|
| E1. Rows | 95: 94 categories and Uncategorised |
| E2. Top-level rows, including Clearance | 584 out of stock, 826 low |
| E3. The loop and Uncategorised | 9001 and 9002 flagged, 1 and 1 each; Uncategorised 6 and 6 |

Reconciliation: 1,410 (top-level) + 2 (the loop, counted once) + 12 (Uncategorised) = 1,424, every product below 5. Out of stock alone: 584 + 1 + 6 = 591, every product at 0. Nothing is lost or counted twice.

## Consequences

- The threshold is a guess until Nana says what low means to him (`docs/questions.md`).
- The loop's two rows count the same products, so adding them together double-counts. Their counts are not in any top-level row.
- The view reads `stock_quantity`, which for 144 products doesn't match the log (check 15).
- The file runs `ANALYZE` on the setting table, for the reason in the measurement report.
- A naive build joining categories a fixed number of levels deep would silently stop counting when marketing adds a level, which the brief says they keep doing.