/*
AR Aging

Purpose:
Classify true open invoice balances into AR aging buckets as of the fixed reporting date.

Reporting date:
2025-06-30

Approved logic:
- Uses invoices as the base table.
- Includes only true open AR balances.
- Excludes credit memos.
- Normalizes imported date text before aging calculations.
- Handles both YYYY-MM-DD and M/D/YYYY style date text.
- Adjusts open balance for approved payment discounts.
- Discount-adjusted open AR = invoice amount - amount paid - discount amount.
*/

WITH reporting AS (
    SELECT DATE('2025-06-30') AS reporting_date
),

payment_adjustments AS (
    SELECT
        invoice_id,
        ROUND(SUM(COALESCE(discount_amount, 0)), 2) AS total_discount_amount,
        ROUND(SUM(COALESCE(amount_applied, 0)), 2) AS total_amount_applied,
        ROUND(SUM(COALESCE(amount_unapplied, 0)), 2) AS total_amount_unapplied
    FROM payments
    GROUP BY invoice_id
),

normalized_invoices AS (
    SELECT
        i.*,

        CASE
            WHEN i.invoice_date LIKE '____-__-__' THEN DATE(i.invoice_date)
            ELSE DATE(
                printf(
                    '%04d-%02d-%02d',
                    CAST(
                        substr(
                            substr(i.invoice_date, instr(i.invoice_date, '/') + 1),
                            instr(substr(i.invoice_date, instr(i.invoice_date, '/') + 1), '/') + 1
                        ) AS INTEGER
                    ),
                    CAST(substr(i.invoice_date, 1, instr(i.invoice_date, '/') - 1) AS INTEGER),
                    CAST(
                        substr(
                            substr(i.invoice_date, instr(i.invoice_date, '/') + 1),
                            1,
                            instr(substr(i.invoice_date, instr(i.invoice_date, '/') + 1), '/') - 1
                        ) AS INTEGER
                    )
                )
            )
        END AS invoice_date_sql,

        CASE
            WHEN i.due_date LIKE '____-__-__' THEN DATE(i.due_date)
            ELSE DATE(
                printf(
                    '%04d-%02d-%02d',
                    CAST(
                        substr(
                            substr(i.due_date, instr(i.due_date, '/') + 1),
                            instr(substr(i.due_date, instr(i.due_date, '/') + 1), '/') + 1
                        ) AS INTEGER
                    ),
                    CAST(substr(i.due_date, 1, instr(i.due_date, '/') - 1) AS INTEGER),
                    CAST(
                        substr(
                            substr(i.due_date, instr(i.due_date, '/') + 1),
                            1,
                            instr(substr(i.due_date, instr(i.due_date, '/') + 1), '/') - 1
                        ) AS INTEGER
                    )
                )
            )
        END AS due_date_sql

    FROM invoices i
),

invoice_open_balance AS (
    SELECT
        ni.invoice_id,
        ni.customer_id,
        c.customer_name,
        c.country,
        c.region,
        c.currency AS customer_currency,
        c.customer_type,
        c.risk_tier,
        c.payment_terms,
        c.account_manager,
        c.account_status,

        ni.invoice_date,
        ni.invoice_date_sql,
        ni.due_date,
        ni.due_date_sql,
        ni.status AS invoice_status,
        ni.document_type,
        ni.product_category,
        ni.dispute_flag,
        ni.collection_flag,
        ni.dispute_reason,

        ni.amount AS invoice_amount_local,
        ni.amount_usd AS invoice_amount_usd,
        COALESCE(ni.amount_paid, 0) AS amount_paid_local,
        COALESCE(pa.total_discount_amount, 0) AS discount_amount_local,
        COALESCE(pa.total_amount_applied, 0) AS payment_amount_applied_local,
        COALESCE(pa.total_amount_unapplied, 0) AS payment_amount_unapplied_local,

        ROUND(
            ni.amount
            - COALESCE(ni.amount_paid, 0)
            - COALESCE(pa.total_discount_amount, 0),
            2
        ) AS open_amount_local,

        ROUND(
            CASE
                WHEN ni.amount = 0 THEN 0
                ELSE (
                    ni.amount
                    - COALESCE(ni.amount_paid, 0)
                    - COALESCE(pa.total_discount_amount, 0)
                ) * (
                    CAST(ni.amount_usd AS REAL)
                    / NULLIF(CAST(ni.amount AS REAL), 0)
                )
            END,
            2
        ) AS open_amount_usd,

        CAST(
            JULIANDAY((SELECT reporting_date FROM reporting)) - JULIANDAY(ni.due_date_sql)
            AS INTEGER
        ) AS days_past_due

    FROM normalized_invoices ni
    INNER JOIN customers c
        ON ni.customer_id = c.customer_id
    LEFT JOIN payment_adjustments pa
        ON ni.invoice_id = pa.invoice_id
    WHERE
        ni.document_type = 'INV'
),

aging_classified AS (
    SELECT
        invoice_id,
        customer_id,
        customer_name,
        country,
        region,
        customer_currency,
        customer_type,
        risk_tier,
        payment_terms,
        account_manager,
        account_status,

        invoice_date,
        invoice_date_sql,
        due_date,
        due_date_sql,
        invoice_status,
        product_category,
        dispute_flag,
        collection_flag,
        dispute_reason,

        invoice_amount_local,
        invoice_amount_usd,
        amount_paid_local,
        discount_amount_local,
        payment_amount_applied_local,
        payment_amount_unapplied_local,
        open_amount_local,
        open_amount_usd,
        days_past_due,

        CASE
            WHEN days_past_due <= 0 THEN 'Current'
            WHEN days_past_due BETWEEN 1 AND 30 THEN '1-30'
            WHEN days_past_due BETWEEN 31 AND 60 THEN '31-60'
            WHEN days_past_due BETWEEN 61 AND 90 THEN '61-90'
            ELSE '90+'
        END AS aging_bucket,

        CASE
            WHEN days_past_due <= 0 THEN 1
            WHEN days_past_due BETWEEN 1 AND 30 THEN 2
            WHEN days_past_due BETWEEN 31 AND 60 THEN 3
            WHEN days_past_due BETWEEN 61 AND 90 THEN 4
            ELSE 5
        END AS aging_bucket_sort

    FROM invoice_open_balance
    WHERE
        ROUND(open_amount_local, 2) > 0
        AND invoice_status IN ('Open', 'Overdue', 'Partial', 'Dispute')
)

SELECT
    invoice_id,
    customer_id,
    customer_name,
    country,
    region,
    customer_currency,
    customer_type,
    risk_tier,
    payment_terms,
    account_manager,
    account_status,
    invoice_date,
    invoice_date_sql,
    due_date,
    due_date_sql,
    invoice_status,
    product_category,
    dispute_flag,
    collection_flag,
    dispute_reason,
    invoice_amount_local,
    invoice_amount_usd,
    amount_paid_local,
    discount_amount_local,
    payment_amount_applied_local,
    payment_amount_unapplied_local,
    open_amount_local,
    open_amount_usd,
    days_past_due,
    aging_bucket,
    aging_bucket_sort
FROM aging_classified
ORDER BY
    aging_bucket_sort,
    days_past_due DESC,
    open_amount_usd DESC;