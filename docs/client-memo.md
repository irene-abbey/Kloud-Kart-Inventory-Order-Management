# Memo: Kloud Kart orders and stock

- **To:** Nana Adjei
- **From:** Irene Abbey
- **Date:** 27 November 2026

## In short

Overselling is fixed: in a test of 400 buyers competing for 50 units, exactly 50 were sold, every time, in under 3 seconds. The Monday report now runs in under a second instead of 40 minutes, and its figures include the 80% of sales the old status filter missed. A low-stock view and an audit trail of every stock change are in place. A few decisions are yours, listed at the end.

## What was wrong

- **Overselling.** When two customers bought the last unit at the same moment, both orders went through. 14 products had gone below zero: 27 units sold that didn't exist.
- **Order status is spelled 15 different ways.** A report looking for exactly completed sees about a fifth of completed sales.
- **The data has smaller gaps.** 2,279 order totals don't match their lines; 210 orders belong to customers who don't exist; 1,068 customers share an email; 144 products have stock the stock log can't explain. The data diagnosis ranks them by cost.

## What was done

1. **Orders can no longer oversell.** Each order checks and takes the stock in one step, so a second buyer for the last unit is told it's out of stock. Stock can no longer go below zero; the 14 products that had were set to 0 and the change recorded.
2. **The Monday report** gives each customer's total spent and order count, their monthly spend over the last 12 months with a running total, and the top 100. It counts shipped and completed orders, under every spelling. On this data it takes about a seventh of a second for the top 100.
3. **A low-stock view** shows, for every category, how many products are out of stock and how many are running low, counted up through the whole category tree.
4. **An audit trail** records every change to stock: what changed, when, and from which login. Nobody can edit or delete its records through normal use.

## What it means for you

- Customers won't be sold stock you don't have, even in a flash sale.
- The weekly figures you see are now close to complete. Expect them to be five to six times higher than a report that looked for exactly completed.
- You can see shortages by category at a glance, including products that have no category yet.
- Any stock change that doesn't match a recorded sale, restock or correction can now be found.

## What I need from you

1. **When is an order paid, and should refunded orders count as spent?** For now: shipped and completed count; pending, refunded and cancelled don't.
2. **What does low stock mean to you?** For now: below 5 units. You can change it without changing any code.
3. **A stock count of the 14 products that were below zero.** Their stock is set to 0, which may be wrong in either direction.
4. **Where three categories belong:** Clearance has no parent, and Promotions and Seasonal Promotions point at each other.

The full list of questions and the assumptions used meanwhile is in `docs/questions.md`.
