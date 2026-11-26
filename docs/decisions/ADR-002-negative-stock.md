# ADR-002: Reset negative stock to zero and forbid it

- **Status:** Accepted
- **Date:** 26 November 2026
- **Files:** `sql/01_schema_changes.sql`, `sql/tests.sql`

## Context

Before this change, 14 products had stock below zero, 27 units in all: units sold that didn't exist (diagnosis, check 8c). Nothing in the schema stopped it, because there are no CHECK constraints.

Separately, 144 products have stock that doesn't match the sum of their movements in `inventory_log` (check 15).

## Options considered

| Option | What it does | Cost |
|---|---|---|
| A. Set the 14 to 0, and log each change as a correction | Lets the constraint check every row | Assumes 0 is the true stock; nobody knows the real figure until a count |
| B. Add the constraint as `NOT VALID` | Checks new and changed rows only; leaves the 14 as they are | The 14 stay wrong until a stock take, and a restock that leaves one of them still negative is rejected |
| C. No constraint; rely on `place_order` alone | Nothing to change now | Anything else that changes stock can still take it below zero |

## Decision

Option A. In one transaction:

1. Log a `correction` movement for each product below zero, adding back exactly what was missing, with the note reset from N to 0 before adding the no-negative-stock rule.
2. Set those products' stock to 0.
3. Add the constraint `products_stock_not_negative CHECK (stock_quantity >= 0)`.

Because it is one transaction, the rule is never added while a negative value remains. The script can be run again: the second run logs and updates nothing, and the constraint is dropped and re-added.

### Why A

- **Negative stock can't be true.** A shelf can't hold −3 units, so all 14 figures were wrong whatever we chose, and 0 is the closest honest value.
- **It stops overselling those products.** At 0, `place_order` refuses every order for them until real stock arrives.
- **The evidence stays in the trail.** The correction rows record exactly how far below zero each product was (27 units in all), and when it was reset.
- **The rule holds for every row.** The database can guarantee that stock is never negative, so the report, the rollup and the function don't need exceptions.

B leaves impossible values in the low-stock view, and staff restocking one of these products could hit an error. C relies on every future piece of code being correct.

## Evidence

`sql/tests.sql`, part B, on `kloudkart_scratch` and `kloudkart_lab`:

| Test | Expected | Result |
|---|---|---|
| B1. Products below zero | 0 | 0 |
| B2. Correction rows logged | 14 | 14 |
| B3. Units added back | 27 | 27 |
| B4. Constraint exists | 1 row | 1 row |
| B5. Setting stock to −1 | rejected | rejected by `products_stock_not_negative` |

## Consequences

- **0 is an assumption, not a count.** If any of the 14 really have units on the shelf, those units can't be sold until someone counts them. Recommendation for Nana: a stock take of these 14 products.
- **Any write that would take stock below zero now fails with an error**, from any tool, not just `place_order`. Restock and correction tools must expect that.
- **The constraint is a backstop, not the overselling fix** (see ADR-001). `place_order` never reaches it, because its update only takes stock that exists.
- **The 144 products whose stock doesn't match the log are not fixed by this**, only the 14 that were impossible.
- **Running it again is safe:** a second run logs and updates nothing. If a later change adds a trigger that logs every stock change, this script must not also write its own correction rows, or the reset is logged twice.