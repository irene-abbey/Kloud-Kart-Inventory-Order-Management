# ADR-001: Stop overselling with one conditional update

- **Status:** Accepted
- **Date:** 26 November 2026
- **Files:** `sql/02_place_order.sql`, `sql/01_schema_changes.sql`, `sql/tests.sql`

## Context

Kloud Kart takes about 4,000 orders a day, and flash sales reach 400 orders in 10 seconds on one product. Two buyers can both be sold the last unit. The data shows the result: 14 products were below zero, 27 units in all, before the fix in ADR-002.

The bundle had no way to place an order safely. The schema has no foreign keys, no CHECK constraints and no generated ids, so `place_order` had to be written from scratch.

### How overselling happens

One unit left, two buyers, A and B, at the same moment:

1. A reads the stock: 1.
2. B reads the stock: 1. A hasn't written yet, so B sees the same figure.
3. A checks 1 ≥ 1, passes, and writes 0.
4. B checks 1 ≥ 1 against the figure it read in step 2, passes, and writes 0 (or −1 if it subtracts).
5. Both orders are confirmed; one unit existed.

Each buyer's logic is correct on its own. The fault is the gap between reading the stock and changing it, which lets another buyer act on the same figure.

## Options considered

- **Check the stock, then update it, with no lock:** rejected. This is the race described above, the one Nana already has.
- **`SELECT ... FOR UPDATE`, then update:** correct, and it would pass the test. Rejected because it takes two statements and a separate check in the function, which is more code for the same result, and each buyer holds the row lock slightly longer (not measured).
- **One conditional `UPDATE ... WHERE stock_quantity >= quantity` (chosen):** checks and takes the stock in one statement, under the row lock. A buyer who waited is re-checked against the stock the previous buyer left, so they update nothing and are told the product is out of stock.
- **Serializable isolation:** correct, but a buyer who loses the race gets a serialization error instead of an answer. Retrying inside the function doesn't help, because the whole call is one transaction with one fixed snapshot. The error reaches the shop, and `race_test.py` counts it as a failure.
- **`NOWAIT` or `SKIP LOCKED`, to refuse at once instead of waiting:** rejected. While stock is still left, buyers who find the row locked would be refused, so a flash sale would sell fewer units than it has. Test 2 requires exactly 50 of 50.

## Would triggers alone have fixed it?

No. A trigger runs inside the buyer's own transaction and sees the same data that transaction sees. A trigger that reads the stock and rejects the sale when there isn't enough has the same gap as the code above: both buyers' triggers read 1 before either commits, both pass, and the unit is sold twice. A trigger that instead does the conditional update is just the chosen fix in a different place. The row lock does the work, not the trigger.

A trigger can also refuse only by raising an error or by silently skipping the row. An error aborts the transaction, and the shop gets an error instead of a clear out of stock message it can show the customer; a skipped row gives no reason at all. `race_test.py` counts an error as a failure, and the shop would have to read error text to tell a sell-out from a crash.

The same applies to the CHECK constraint in ADR-002: on its own it would stop stock going below zero, but the losing buyer would get a constraint error, not an answer. The constraint is a backstop, not the mechanism.

## Decision

`place_order(customer_id, product_id, quantity)` returns `success`, `order_id` and `message`. One call is one transaction, at Read Committed, the default.

1. Refuse a quantity below 1, or a missing quantity: Quantity must be at least 1.
2. Refuse a customer that doesn't exist: Customer not found.
3. Take the stock with one `UPDATE ... WHERE stock_quantity >= quantity RETURNING price`.
4. If no row was updated, refuse: Product not found if the product doesn't exist, otherwise Product is out of stock.
An out-of-stock refusal is also recorded in `missed_sales` (see `docs/improvement.md`).
5. Write the order (status `pending`, total = quantity × price), its line at the same price, and a `sale` movement of −quantity in `inventory_log`, all stamped `now()`.
6. Return success with the new order id.

Refusals are returned as rows, not raised as errors, so the caller gets a reason.

### Why Read Committed is enough

Under Read Committed, an `UPDATE` that finds its row locked by another transaction waits. When that transaction commits, PostgreSQL re-reads the latest version of the row and re-checks the `WHERE` condition before updating. The check therefore always runs against the current stock, while holding the lock. The whole decision is one statement on one row, so there is no anomaly a stricter level would prevent. Repeatable Read and Serializable would turn that same wait into a serialization error for the losing buyer.

## Evidence

`sql/tests.sql` on `kloudkart_scratch` and `kloudkart_lab`: C1 to C10 passed. A sale writes one order, one line and one movement and lowers stock by 1; every refusal leaves stock unchanged.

`race_test.py` on `kloudkart_lab`, run 1, 26 November 2026

| Test | Result |
|---|---|
| 1. Two buyers, one unit, 25 rounds | 25 of 25: exactly one winner, stock 0, one order, no errors |
| 2. Flash sale, 400 buyers, 50 units | 50 sold, 350 refused, 0 errors, 2.63 s |
| 3. Asking for more than exists | Refused, stock untouched |
| 4. Audit trail after contention | 5 sold, 5 movements recorded |

Run 2, after new orders became `pending`: passed 4 of 4; flash sale 50 sold, 350 refused, 0 errors, 2.17 s.

## Consequences

- Every buyer of the same product waits in one queue, because they all need the same row lock. Measured: 400 buyers in 2.63 s, about 150 orders a second on one product, against a flash-sale target of 40 a second (400 in 10 s). That leaves headroom of about 3.8 times. Buyers of different products don't wait for each other.
- Once stock reaches zero, refusals are instant. No buyer holds the lock any more, so nobody waits.
- The test needs `max_connections` of at least 500; PostgreSQL's default is 100. This is a setting on the existing server, not new infrastructure. In production the shop should reuse connections rather than open one per buyer.
- One product per call. A basket with several products would need to lock its rows in a fixed order (by `product_id`) to avoid deadlocks. Not built, because the contract is one product.
- A naive build that reads the stock and then writes it passes a quiet day's testing and fails at the first flash sale, when 400 buyers read the same figure. Ids from max(id) + 1 fail the same way.

### Assumptions

- New orders are `pending`, on the assumption that customers pay when they order.
- `order_date` and the log time use `now()`, the moment the buyer's call started.
- The server runs in UTC. Accra is on UTC all year, so the time zone of order dates (`docs/questions.md`) doesn't affect new orders unless the server's time zone changes.

### Not fixed by this

- Anything else that changes stock (restocks, manual edits) must also use a conditional update. The ADR-002 constraint stops any of them taking stock below zero.
- The 144 products whose stock doesn't match the log.
- Each sale's log row links to its order only through the note order N. The audit trail decision should make that a real column.

### What to watch

Lock waits on hot products during a flash sale (`pg_stat_activity`, `wait_event_type = 'Lock'`), and the race test's flash-sale time after any change to `place_order`.