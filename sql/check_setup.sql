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
