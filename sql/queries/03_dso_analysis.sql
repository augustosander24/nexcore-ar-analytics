/*
DSO Analysis

Purpose:
Calculates simple DSO across Nexcore's AR portfolio to evaluate how efficiently invoiced revenue is converting into cash.

This file returns:
1. Overall DSO.
2. Monthly DSO trend.
3. DSO by country.
4. DSO vs payment terms by customer.

Reporting date:
2025-06-30

Approved logic:
- Uses invoices as the base table.
- Uses amount_usd for total invoiced USD.
- Uses corrected true open AR for Open AR USD.
- Open AR = invoice amount - amount paid - approved discount amount.
- Converts open local balance to USD using decimal-safe proportional conversion.
- DSO = Open AR USD / Total Invoiced USD * 365.
- Open AR statuses are Open, Overdue, Partial, and Dispute.
- Total invoiced USD includes all invoice statuses.
- Normalizes imported invoice date text before monthly DSO calculations.
- Handles both YYYY-MM-DD and M/D/YYYY style date text.
*/


/*
1. Overall DSO
*/

WITH payment_adjustments AS (
    SELECT
        invoice_id,
        ROUND(SUM(COALESCE(discount_amount, 0)), 2) AS total_discount_amount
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
        END AS invoice_date_sql

    FROM invoices i
),

invoice_dso_base AS (
    SELECT
        ni.invoice_id,
        ni.customer_id,
        ni.invoice_date,
        ni.invoice_date_sql,
        ni.status,
        ni.document_type,
        ni.amount,
        ni.amount_usd,
        COALESCE(ni.amount_paid, 0) AS amount_paid_local,
        COALESCE(pa.total_discount_amount, 0) AS discount_amount_local,

        ROUND(
            CASE
                WHEN ni.document_type = 'INV'
                     AND ni.status IN ('Open', 'Overdue', 'Partial', 'Dispute')
                     AND ROUND(
                         ni.amount
                         - COALESCE(ni.amount_paid, 0)
                         - COALESCE(pa.total_discount_amount, 0),
                         2
                     ) > 0
                THEN (
                    ni.amount
                    - COALESCE(ni.amount_paid, 0)
                    - COALESCE(pa.total_discount_amount, 0)
                ) * (
                    CAST(ni.amount_usd AS REAL)
                    / NULLIF(CAST(ni.amount AS REAL), 0)
                )
                ELSE 0
            END,
            2
        ) AS open_amount_usd

    FROM normalized_invoices ni
    LEFT JOIN payment_adjustments pa
        ON ni.invoice_id = pa.invoice_id
)

SELECT
    ROUND(SUM(amount_usd), 2) AS total_invoiced_usd,
    ROUND(SUM(open_amount_usd), 2) AS open_ar_usd,
    ROUND(
        (
            CAST(SUM(open_amount_usd) AS REAL)
            / NULLIF(CAST(SUM(amount_usd) AS REAL), 0)
        ) * 365,
        2
    ) AS dso
FROM invoice_dso_base;


/*
2. Monthly DSO trend
*/

WITH payment_adjustments AS (
    SELECT
        invoice_id,
        ROUND(SUM(COALESCE(discount_amount, 0)), 2) AS total_discount_amount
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
        END AS invoice_date_sql

    FROM invoices i
),

invoice_dso_base AS (
    SELECT
        ni.invoice_id,
        ni.customer_id,
        ni.invoice_date,
        ni.invoice_date_sql,
        strftime('%Y-%m', ni.invoice_date_sql) AS period_sort,
        CASE strftime('%m', ni.invoice_date_sql)
            WHEN '01' THEN 'JAN-' || strftime('%Y', ni.invoice_date_sql)
            WHEN '02' THEN 'FEB-' || strftime('%Y', ni.invoice_date_sql)
            WHEN '03' THEN 'MAR-' || strftime('%Y', ni.invoice_date_sql)
            WHEN '04' THEN 'APR-' || strftime('%Y', ni.invoice_date_sql)
            WHEN '05' THEN 'MAY-' || strftime('%Y', ni.invoice_date_sql)
            WHEN '06' THEN 'JUN-' || strftime('%Y', ni.invoice_date_sql)
            WHEN '07' THEN 'JUL-' || strftime('%Y', ni.invoice_date_sql)
            WHEN '08' THEN 'AUG-' || strftime('%Y', ni.invoice_date_sql)
            WHEN '09' THEN 'SEP-' || strftime('%Y', ni.invoice_date_sql)
            WHEN '10' THEN 'OCT-' || strftime('%Y', ni.invoice_date_sql)
            WHEN '11' THEN 'NOV-' || strftime('%Y', ni.invoice_date_sql)
            WHEN '12' THEN 'DEC-' || strftime('%Y', ni.invoice_date_sql)
        END AS accounting_period,
        ni.status,
        ni.document_type,
        ni.amount,
        ni.amount_usd,
        COALESCE(ni.amount_paid, 0) AS amount_paid_local,
        COALESCE(pa.total_discount_amount, 0) AS discount_amount_local,

        ROUND(
            CASE
                WHEN ni.document_type = 'INV'
                     AND ni.status IN ('Open', 'Overdue', 'Partial', 'Dispute')
                     AND ROUND(
                         ni.amount
                         - COALESCE(ni.amount_paid, 0)
                         - COALESCE(pa.total_discount_amount, 0),
                         2
                     ) > 0
                THEN (
                    ni.amount
                    - COALESCE(ni.amount_paid, 0)
                    - COALESCE(pa.total_discount_amount, 0)
                ) * (
                    CAST(ni.amount_usd AS REAL)
                    / NULLIF(CAST(ni.amount AS REAL), 0)
                )
                ELSE 0
            END,
            2
        ) AS open_amount_usd

    FROM normalized_invoices ni
    LEFT JOIN payment_adjustments pa
        ON ni.invoice_id = pa.invoice_id
)

SELECT
    accounting_period,
    period_sort,
    COUNT(invoice_id) AS invoice_count,
    ROUND(SUM(amount_usd), 2) AS total_invoiced_usd,
    ROUND(SUM(open_amount_usd), 2) AS open_ar_usd,
    ROUND(
        (
            CAST(SUM(open_amount_usd) AS REAL)
            / NULLIF(CAST(SUM(amount_usd) AS REAL), 0)
        ) * 365,
        2
    ) AS dso
FROM invoice_dso_base
GROUP BY
    accounting_period,
    period_sort
ORDER BY
    period_sort ASC;


/*
3. DSO by country
*/

WITH payment_adjustments AS (
    SELECT
        invoice_id,
        ROUND(SUM(COALESCE(discount_amount, 0)), 2) AS total_discount_amount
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
        END AS invoice_date_sql

    FROM invoices i
),

invoice_dso_base AS (
    SELECT
        ni.invoice_id,
        ni.customer_id,
        c.country,
        ni.invoice_date,
        ni.invoice_date_sql,
        ni.status,
        ni.document_type,
        ni.amount,
        ni.amount_usd,
        COALESCE(ni.amount_paid, 0) AS amount_paid_local,
        COALESCE(pa.total_discount_amount, 0) AS discount_amount_local,

        ROUND(
            CASE
                WHEN ni.document_type = 'INV'
                     AND ni.status IN ('Open', 'Overdue', 'Partial', 'Dispute')
                     AND ROUND(
                         ni.amount
                         - COALESCE(ni.amount_paid, 0)
                         - COALESCE(pa.total_discount_amount, 0),
                         2
                     ) > 0
                THEN (
                    ni.amount
                    - COALESCE(ni.amount_paid, 0)
                    - COALESCE(pa.total_discount_amount, 0)
                ) * (
                    CAST(ni.amount_usd AS REAL)
                    / NULLIF(CAST(ni.amount AS REAL), 0)
                )
                ELSE 0
            END,
            2
        ) AS open_amount_usd

    FROM normalized_invoices ni
    INNER JOIN customers c
        ON ni.customer_id = c.customer_id
    LEFT JOIN payment_adjustments pa
        ON ni.invoice_id = pa.invoice_id
)

SELECT
    country,
    COUNT(invoice_id) AS invoice_count,
    ROUND(SUM(amount_usd), 2) AS total_invoiced_usd,
    ROUND(SUM(open_amount_usd), 2) AS open_ar_usd,
    ROUND(
        (
            CAST(SUM(open_amount_usd) AS REAL)
            / NULLIF(CAST(SUM(amount_usd) AS REAL), 0)
        ) * 365,
        2
    ) AS dso
FROM invoice_dso_base
GROUP BY
    country
ORDER BY
    dso DESC;


/*
4. DSO vs payment terms by customer
*/

WITH payment_adjustments AS (
    SELECT
        invoice_id,
        ROUND(SUM(COALESCE(discount_amount, 0)), 2) AS total_discount_amount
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
        END AS invoice_date_sql

    FROM invoices i
),

invoice_dso_base AS (
    SELECT
        ni.invoice_id,
        ni.customer_id,
        c.customer_name,
        c.country,
        c.currency,
        c.customer_type,
        c.risk_tier,
        c.payment_terms,
        ni.invoice_date,
        ni.invoice_date_sql,
        ni.status,
        ni.document_type,
        ni.amount,
        ni.amount_usd,
        COALESCE(ni.amount_paid, 0) AS amount_paid_local,
        COALESCE(pa.total_discount_amount, 0) AS discount_amount_local,

        ROUND(
            CASE
                WHEN ni.document_type = 'INV'
                     AND ni.status IN ('Open', 'Overdue', 'Partial', 'Dispute')
                     AND ROUND(
                         ni.amount
                         - COALESCE(ni.amount_paid, 0)
                         - COALESCE(pa.total_discount_amount, 0),
                         2
                     ) > 0
                THEN (
                    ni.amount
                    - COALESCE(ni.amount_paid, 0)
                    - COALESCE(pa.total_discount_amount, 0)
                ) * (
                    CAST(ni.amount_usd AS REAL)
                    / NULLIF(CAST(ni.amount AS REAL), 0)
                )
                ELSE 0
            END,
            2
        ) AS open_amount_usd

    FROM normalized_invoices ni
    INNER JOIN customers c
        ON ni.customer_id = c.customer_id
    LEFT JOIN payment_adjustments pa
        ON ni.invoice_id = pa.invoice_id
),

customer_dso AS (
    SELECT
        customer_id,
        customer_name,
        country,
        currency,
        customer_type,
        risk_tier,
        payment_terms,
        COUNT(invoice_id) AS invoice_count,
        ROUND(SUM(amount_usd), 2) AS total_invoiced_usd,
        ROUND(SUM(open_amount_usd), 2) AS open_ar_usd,
        ROUND(
            (
                CAST(SUM(open_amount_usd) AS REAL)
                / NULLIF(CAST(SUM(amount_usd) AS REAL), 0)
            ) * 365,
            2
        ) AS actual_dso
    FROM invoice_dso_base
    GROUP BY
        customer_id,
        customer_name,
        country,
        currency,
        customer_type,
        risk_tier,
        payment_terms
)

SELECT
    customer_id,
    customer_name,
    country,
    currency,
    customer_type,
    risk_tier,
    payment_terms,
    invoice_count,
    total_invoiced_usd,
    open_ar_usd,
    actual_dso,
    ROUND(actual_dso - payment_terms, 2) AS variance_days,
    CASE
        WHEN ROUND(actual_dso - payment_terms, 2) > 0 THEN 'Above Terms'
        WHEN ROUND(actual_dso - payment_terms, 2) = 0 THEN 'At Terms'
        ELSE 'Below Terms'
    END AS dso_terms_status
FROM customer_dso
ORDER BY
    variance_days DESC;