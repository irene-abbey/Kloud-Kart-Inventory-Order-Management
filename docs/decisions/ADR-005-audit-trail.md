# ADR-005: A trigger-filled, append-only stock audit table

- **Status:** Accepted
- **Date:** 27 November 2026
- **Files:** `sql/05_audit_trail.sql`, `sql/tests.sql` (part F)

## Context

Nana asked for a record of every stock movement. `inventory_log` already records movements, but only the ones some code chose to write: 144 products have stock that the log can't explain (check 15). One possible cause is changes made directly to `products` without a log row; an audit trail would catch those from now on.

Two constraints from `race_test.py`: its cleanup deletes from `order_items`, `orders`, `inventory_log` and `products`, so the audit trail must not block those deletes; and `place_order` already writes a `sale` row, so a sale must not be logged twice in `inventory_log`.

## Decisions

### 1. What each audit row records

| Field | Why |
|---|---|
| `audit_id` (identity) | The exact order of events; many rows share one `now()` in a flash sale |
| `product_id` | Which product |
| `action`: INSERT, UPDATE or DELETE | So the trail shows products being created and deleted, not just stock changes |
| `old_quantity`, `new_quantity`, `change` | What changed, and by how much |
| `changed_by` (`current_user`) | The database login. Not the person: if the shop logs in as one account, every row says the same name |
| `changed_at` (`now()`) | Within one transaction, the same time as the order and its `inventory_log` row, so they line up |
| `transaction_id` (`txid_current()`) | Groups the audit rows made in one transaction |
| `application_name` | Which program made the change, even if they all share one login |

### 2. A separate table, `stock_audit`, filled by a trigger on `products`

`inventory_log` stays as it is, with `place_order` writing to it. The two do different jobs:

- **`inventory_log` is the business record.** Each row says why stock moved (sale, restock, damage), and `place_order` writes it on purpose, with the order number in the note.
- **`stock_audit` is the safety net.** A trigger records every change to `stock_quantity`, whichever way it happens, including a direct `UPDATE` that never writes a log row. An auditor can then find any stock change with no matching movement.

Not a trigger writing into `inventory_log`, because:

- it can't know the reason; a trigger sees numbers, not sale or restock;
- it would double everything that writes its own row: `place_order` and the ADR-002 corrections would each be logged twice;
- the test's cleanup deletes from `inventory_log`, so that table can't be made delete-proof.

One trigger, `AFTER INSERT OR UPDATE OF stock_quantity OR DELETE`, per row. An update that doesn't change stock is skipped inside the function, and updates that don't touch the column, such as a price change, never fire it.

### 3. Append-only

The test never touches `stock_audit`, so it can be protected: triggers reject every `UPDATE`, `DELETE` and `TRUNCATE` on it. Audit rows can't be edited or deleted through normal statements. A superuser can still disable or drop the triggers.

### 4. No foreign key to `products`

The audit trail has to outlive the product. With `ON DELETE SET NULL`, deleting a product would wipe out which product its audit rows were about, destroying the evidence an auditor would want. With no foreign key, the race test's cleanup deletes its fixture products without any problem, and their audit rows stay behind: an INSERT, the sales, then a DELETE.

## Evidence

`sql/tests.sql`, part F, on `kloudkart_lab`:

| Test | Result |
|---|---|
| F1. A stock change, then an edit to the audit row | 1 row, 90 → 91, change 1; the edit rejected as append-only |
| F2. A price change | 0 audit rows |
| F3. A sale through `place_order` | 1 row, change −1, `changed_at` equal to the order's `order_date` |

`race_test.py` with the trigger in place: passed 4 of 4; flash sale 2.48 s, against 2.63 s and 2.17 s without it.

## Consequences

- Every sale writes one more row, inside the time the row lock is held. On single runs the cost was too small to tell apart from normal variation (measurement report).
- `changed_by` shows the database login, not the person. Naming people needs one login per person, or the application setting a value the trigger can read.
- `stock_audit` grows with every stock change and is never trimmed. Archiving old rows would need the append-only triggers disabled by an administrator, on purpose.
- The audit starts now: it can't explain the 144 products whose stock already doesn't match the log.
