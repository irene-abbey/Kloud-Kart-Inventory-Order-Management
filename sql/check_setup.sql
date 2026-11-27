-- check_setup.sql
-- Confirms the server and the load: PostgreSQL version, max_connections (the race
-- test needs at least 500) and the row count of each table.
-- Run straight after M03_Resources/load.sql.
-- Expected on a fresh load: categories 94, products 4023, customers 40420,
-- orders 159384, order_items 336559, inventory_log 282352.

SELECT 'server_version', current_setting('server_version')
UNION ALL
SELECT 'max_connections', current_setting('max_connections')
UNION ALL
SELECT 'categories', count(*)::text FROM categories
UNION ALL
SELECT 'products', count(*)::text FROM products
UNION ALL
SELECT 'customers', count(*)::text FROM customers
UNION ALL
SELECT 'orders', count(*)::text FROM orders
UNION ALL
SELECT 'order_items', count(*)::text FROM order_items
UNION ALL
SELECT 'inventory_log', count(*)::text FROM inventory_log;

