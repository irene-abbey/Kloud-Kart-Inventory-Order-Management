# Memo: Kloud Kart orders and stock

- **To:** Nana Adjei
- **From:** Irene Abbey
- **Date:** 27 November 2026

## In short

Overselling is fixed: in a test of 400 buyers competing for 50 units, exactly 50 were sold, every time, in about 3 seconds. Adwoa's Monday report took about 40 minutes; the new one takes under a second on the same data, and it now includes the 80% of sales that a filter on one status spelling missed. A low-stock view and an audit trail of every stock change are in place.

## What was done

1. **Orders can no longer oversell.** Each order checks and takes the stock in one step, so the second buyer for the last unit is told it's out of stock. Stock can no longer go below zero; the 14 products that had were set to 0 and the change recorded.
2. **The Monday report** gives each customer's total spent and order count, monthly spend over the last 12 months with a running total, and the top 100. Your weekly figures will be five to six times higher than a report that looked for one spelling of completed.
3. **A low-stock view** shows, for every category, how many products are out of stock and how many are running low, counted up through the whole category tree, including products with no category yet.
4. **An audit trail** records every change to stock: what changed, when, and from which login. Its records can't be edited or deleted through normal use, so a stock change with no matching sale or restock can now be found.
5. **Turned-away buyers are now counted.** After a flash sale you'll see how many people wanted a product that had sold out, and how many different customers they were, so you can decide how much to buy next time.

## What I recommend next

1. **Before the first flash sale, raise the server's connection limit or have the shop reuse connections.** At the default settings, 400 buyers at once can't all connect, however well the ordering works.
2. **Count the stock of the 14 products set to 0, and of the 144 whose stock doesn't match the stock log.**
3. **Make checkout send only the five standard statuses**, so new orders stop needing translation.
4. **Recover the missing customers for 210 orders and the missing orders for 692 order lines** from the original records, before anyone deletes them.
5. **Give each member of staff their own database login**, so the audit trail names people, not one shared account.

## What I can't stand behind yet

- **Stock figures.** Overselling is prevented against the stock the system holds. Where that number is wrong, as it is for at least 144 products, the shop can still promise stock that isn't on the shelf.
- **Order totals.** 2,279 stored totals don't match their order lines. The report uses the stored totals, and I can't tell which figure is right.
- **Customer rankings.** 1,068 customers share an email with someone else. Some may be one person with two accounts, which would move them in the top 100.
- **Speed on your server.** Everything was measured on one laptop. The margins are wide (about 3 seconds against your 10 for a flash sale), but your server's figures will differ.
- **Turned-away buyers are a minimum.** They count people who reached checkout. Shoppers who saw "sold out" on the page and left aren't counted.

## What I need from you

1. **When is an order paid, and should refunded orders count as spent?** For now: shipped and completed count; pending, refunded and cancelled don't.
2. **What does low stock mean to you?** For now: below 5 units. It can be changed without changing any code.
3. **Where three categories belong:** Clearance has no parent, and Promotions and Seasonal Promotions point at each other.

The full list of questions, and the assumptions used meanwhile, is in `docs/questions.md`.
