SELECT 'duplicate_customers' AS check_name, COUNT(*) AS issue_count
FROM (
    SELECT customer_id
    FROM customers
    GROUP BY customer_id
    HAVING COUNT(*) > 1
)

UNION ALL

SELECT 'duplicate_invoices', COUNT(*)
FROM (
    SELECT invoice_id
    FROM invoices
    GROUP BY invoice_id
    HAVING COUNT(*) > 1
)

UNION ALL

SELECT 'payments_missing_invoice', COUNT(*)
FROM payments p
LEFT JOIN invoices i
    ON p.invoice_id = i.invoice_id
WHERE i.invoice_id IS NULL

UNION ALL

SELECT 'payments_missing_customer', COUNT(*)
FROM payments p
LEFT JOIN customers c
    ON p.customer_id = c.customer_id
WHERE c.customer_id IS NULL

UNION ALL

SELECT 'disputes_missing_invoice', COUNT(*)
FROM disputes d
LEFT JOIN invoices i
    ON d.invoice_id = i.invoice_id
WHERE i.invoice_id IS NULL

UNION ALL

SELECT 'disputes_missing_customer', COUNT(*)
FROM disputes d
LEFT JOIN customers c
    ON d.customer_id = c.customer_id
WHERE c.customer_id IS NULL

UNION ALL

SELECT 'collections_missing_invoice', COUNT(*)
FROM collections_dunning cd
LEFT JOIN invoices i
    ON cd.invoice_id = i.invoice_id
WHERE i.invoice_id IS NULL

UNION ALL

SELECT 'collections_missing_customer', COUNT(*)
FROM collections_dunning cd
LEFT JOIN customers c
    ON cd.customer_id = c.customer_id
WHERE c.customer_id IS NULL;