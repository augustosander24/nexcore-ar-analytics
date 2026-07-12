/*
Customer Balance

Purpose:
Summarize true open AR exposure by customer as of the fixed reporting date.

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
- Converts open local balance to USD using decimal-safe proportional conversion.
- Customer-level balances reconcile to 01_ar_aging.sql.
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
        c.currency,
        c.customer_type,
        c.risk_tier,
        c.payment_terms,
        c.account_manager,
        c.credit_limit,

        ni.invoice_date,
        ni.invoice_date_sql,
        ni.due_date,
        ni.due_date_sql,
        ni.status AS invoice_status,
        ni.document_type,
        ni.dispute_flag,

        ni.amount AS invoice_amount_local,
        ni.amount_usd AS invoice_amount_usd,
        COALESCE(ni.amount_paid, 0) AS amount_paid_local,
        COALESCE(pa.total_discount_amount, 0) AS discount_amount_local,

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

open_invoices AS (
    SELECT
        *
    FROM invoice_open_balance
    WHERE
        ROUND(open_amount_local, 2) > 0
        AND invoice_status IN ('Open', 'Overdue', 'Partial', 'Dispute')
),

customer_balance_base AS (
    SELECT
        customer_id,
        customer_name,
        country,
        region,
        currency,
        customer_type,
        risk_tier,
        payment_terms,
        account_manager,
        credit_limit,

        COUNT(invoice_id) AS open_invoice_count,

        ROUND(
            SUM(open_amount_usd),
            2
        ) AS customer_balance_usd,

        ROUND(
            SUM(
                CASE
                    WHEN days_past_due > 0 THEN open_amount_usd
                    ELSE 0
                END
            ),
            2
        ) AS overdue_balance_usd,

        ROUND(
            SUM(
                CASE
                    WHEN invoice_status = 'Dispute'
                         OR CAST(COALESCE(dispute_flag, 0) AS INTEGER) = 1
                    THEN open_amount_usd
                    ELSE 0
                END
            ),
            2
        ) AS disputed_balance_usd,

        ROUND(
            SUM(
                CASE
                    WHEN days_past_due <= 0 THEN open_amount_usd
                    ELSE 0
                END
            ),
            2
        ) AS current_balance_usd,

        MAX(
            CASE
                WHEN days_past_due > 0 THEN days_past_due
                ELSE 0
            END
        ) AS max_days_overdue

    FROM open_invoices
    GROUP BY
        customer_id,
        customer_name,
        country,
        region,
        currency,
        customer_type,
        risk_tier,
        payment_terms,
        account_manager,
        credit_limit
),

total_open_ar AS (
    SELECT
        ROUND(SUM(open_amount_usd), 2) AS total_open_ar_usd
    FROM open_invoices
)

SELECT
    cb.customer_id,
    cb.customer_name,
    cb.country,
    cb.region,
    cb.currency,
    cb.customer_type,
    cb.risk_tier,
    cb.payment_terms,
    cb.account_manager,
    cb.open_invoice_count,
    cb.customer_balance_usd,
    cb.overdue_balance_usd,
    cb.disputed_balance_usd,
    cb.current_balance_usd,
    cb.max_days_overdue,

    ROUND(
        (
            CAST(cb.customer_balance_usd AS REAL)
            / NULLIF(CAST(cb.credit_limit AS REAL), 0)
        ) * 100,
        2
    ) AS credit_utilization_pct,

    ROUND(
        (
            CAST(cb.customer_balance_usd AS REAL)
            / NULLIF(CAST(t.total_open_ar_usd AS REAL), 0)
        ) * 100,
        2
    ) AS pct_of_total_open_ar

FROM customer_balance_base cb
CROSS JOIN total_open_ar t
ORDER BY
    cb.customer_balance_usd DESC,
    cb.customer_id;