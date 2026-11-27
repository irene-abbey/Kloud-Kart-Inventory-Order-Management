# Questions for Nana, and the assumptions made meanwhile

Each question has the assumption the work uses until it's answered, and where that assumption lives, so a different answer is quick to apply.

## Questions

| # | Question | Assumption used for now | Where to change it |
|---|---|---|---|
| 1 | What is the order status lifecycle? | pending → shipped → completed (received); refunded and cancelled end an order | `order_status_map` (`sql/03`) |
| 2 | Is a `pending` order already paid? | Placed but not yet counted as spent; it counts once shipped | `order_status_map.is_spent` |
| 3 | Should refunded orders count as money spent? | No: the money went back | `order_status_map.is_spent` |
| 4 | Which status should a new order get from checkout? | `pending` | `sql/02_place_order.sql` |
| 5 | What does low stock mean for you? | Below 5 units (35% of products); out of stock (0) shown separately | `low_stock_setting` (`sql/04`) |
| 6 | Which of Promotions (9002) and Seasonal Promotions (9001) is the real parent, and what sits above it? | Both are counted and flagged as a loop, outside every top-level category | `categories.parent_id` |
| 7 | Where does Clearance belong? Its parent doesn't exist. | Treated as a top-level category | `categories.parent_id` |
| 8 | Which categories do the 37 products with no category belong to? | Shown together as Uncategorised | `products.category_id` |
| 9 | Can someone count the 14 products that were below zero? | Their stock was set to 0 and the change logged | A stock take, then a `correction` movement per product |
| 10 | What currency are the amounts in? | One currency throughout; figures are shown without a symbol | Labels in the report |
| 11 | What date should the Monday report run up to? | 1 September 2026, the day after the extract ends | `report_period` (`sql/03`) |
| 12 | Are customers sharing an email the same person, or families? | Not merged: each account is ranked separately | A review of the 533 groups |
| 13 | Do stored order totals include shipping or discounts? | The stored total is the order's value, even where it differs from its lines (2,279 orders) | `monday_spent_orders` (`sql/03`) |
| 14 | Does the shop use one database login for everyone? | Yes, possibly; the audit trail records the login, not the person | One login per person, or the application setting a name |

## Other assumptions

- **Time zone:** order and log times are in UTC. Accra is on UTC all year, so a month boundary falls where Nana expects it.
- **Prices:** a new order is charged the catalogue price at the moment it's placed.
- **One product per order** from `place_order`, as the test contract defines. A basket of several products would need its rows locked in a fixed order.
- **The 24 orders dated after 31 August 2026** are not real sales in this extract, so the Monday report leaves them out.
- **The 692 order lines with no order and the 210 orders with no customer** are left in the data, not deleted, until the source system can be checked. Reports exclude them, and the per-customer totals fall short of revenue by 427,668.87 as a result.
