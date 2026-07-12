-- ============================================================
-- File: 07_country_currency_exposure.sql
-- Project: Nexcore AR Analytics
-- Description: Currency exposure, foreign currency AR, overdue foreign currency accounts, and DSO by currency
-- Reporting Date: 2025-06-30
-- ============================================================

/*
Purpose:
Analyzes accounts receivable exposure by country and currency.

This file returns:
1. AR exposure by currency.
2. Foreign currency AR as a percentage of total AR.
3. Overdue foreign currency accounts.
4. Overdue AR by currency and aging bucket.
5. DSO by currency.

Reporting date:
2025-06-30

Approved logic:
- Open AR includes invoices with status Open, Overdue, Partial, or Dispute.
- Open AR uses corrected true open receivable balance.
- Open local balance = invoice amount - amount paid - approved discount amount.
- Open USD balance = open local balance * decimal-safe stored invoice USD ratio.
- Only positive open balances are included in AR exposure.
- Monetary exposure is shown in local currency and USD where relevant.
- USD values use stored invoice amount_usd ratios from invoices.
- Foreign currency means UYU and BRL.
- Aging buckets are recalculated from due_date to the fixed reporting date.
- DSO uses the simple DSO formula:
  DSO = (Total Open AR in USD / Total Invoiced in USD) * 365.
- Total invoiced USD remains gross invoice amount_usd.
- Reporting date is fixed at 2025-06-30.
- Uses decimal-safe division for percentages, implied USD rates, and DSO.
*/

WITH reporting_parameters AS (
    SELECT
        DATE('2025-06-30') AS reporting_date
),

payment_adjustments AS (
    SELECT
        invoice_id,
        ROUND(SUM(COALESCE(discount_amount, 0)), 2) AS total_discount_amount
    FROM payments
    WHERE COALESCE(reversal_flag, 0) = 0
      AND COALESCE(payment_status, '') <> 'Reversed'
    GROUP BY
        invoice_id
),

normalized_invoices AS (
    SELECT
        i.*,

        CASE
            WHEN i.due_date IS NULL OR TRIM(i.due_date) = '' THEN NULL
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

invoice_base AS (
    SELECT
        ni.invoice_id,
        ni.customer_id,
        c.customer_name,
        c.country,
        c.region,
        c.customer_type,
        c.risk_tier,
        c.account_manager,
        ni.invoice_date,
        ni.due_date,
        ni.due_date_sql,
        ni.amount,
        ni.currency,
        ni.amount_usd,
        ni.status,
        ni.payment_terms,
        ni.payment_date,
        ni.amount_paid,
        ni.days_to_pay,
        ni.days_overdue,
        ni.dispute_flag,
        ni.collection_flag,
        ni.document_type,
        COALESCE(pa.total_discount_amount, 0) AS total_discount_amount,

        CASE
            WHEN ni.status IN ('Open', 'Overdue', 'Partial', 'Dispute')
            THEN 1
            ELSE 0
        END AS open_ar_flag,

        CASE
            WHEN ni.currency IN ('UYU', 'BRL')
            THEN 1
            ELSE 0
        END AS foreign_currency_flag,

        CASE
            WHEN ni.due_date_sql IS NULL THEN NULL
            ELSE CAST(
                JULIANDAY((SELECT reporting_date FROM reporting_parameters))
                - JULIANDAY(ni.due_date_sql)
                AS INTEGER
            )
        END AS recalculated_days_overdue,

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
        ) AS open_amount_usd

    FROM normalized_invoices ni
    LEFT JOIN customers c
        ON ni.customer_id = c.customer_id
    LEFT JOIN payment_adjustments pa
        ON ni.invoice_id = pa.invoice_id
    WHERE COALESCE(ni.document_type, 'INV') = 'INV'
),

invoice_bucketed AS (
    SELECT
        *,

        CASE
            WHEN recalculated_days_overdue <= 0 OR recalculated_days_overdue IS NULL THEN 'Current'
            WHEN recalculated_days_overdue BETWEEN 1 AND 30 THEN '1-30'
            WHEN recalculated_days_overdue BETWEEN 31 AND 60 THEN '31-60'
            WHEN recalculated_days_overdue BETWEEN 61 AND 90 THEN '61-90'
            ELSE '90+'
        END AS aging_bucket,

        CASE
            WHEN recalculated_days_overdue <= 0 OR recalculated_days_overdue IS NULL THEN 1
            WHEN recalculated_days_overdue BETWEEN 1 AND 30 THEN 2
            WHEN recalculated_days_overdue BETWEEN 31 AND 60 THEN 3
            WHEN recalculated_days_overdue BETWEEN 61 AND 90 THEN 4
            ELSE 5
        END AS aging_bucket_sort

    FROM invoice_base
),

total_open_ar AS (
    SELECT
        ROUND(SUM(open_amount_usd), 2) AS total_open_ar_usd
    FROM invoice_bucketed
    WHERE open_ar_flag = 1
      AND ROUND(open_amount_local, 2) > 0
),

currency_ar_summary AS (
    SELECT
        '01 - AR exposure by currency' AS analysis_section,
        currency,
        NULL AS country,
        NULL AS customer_id,
        'All customers' AS customer_name,
        NULL AS customer_type,
        NULL AS risk_tier,
        NULL AS account_manager,
        NULL AS aging_bucket,
        NULL AS aging_bucket_sort,
        COUNT(*) AS invoice_count,
        COUNT(DISTINCT customer_id) AS customer_count,
        ROUND(SUM(open_amount_local), 2) AS local_ar_amount,
        ROUND(SUM(open_amount_usd), 2) AS ar_amount_usd,
        ROUND(
            (
                CAST(SUM(open_amount_usd) AS REAL)
                / NULLIF(CAST((SELECT total_open_ar_usd FROM total_open_ar) AS REAL), 0)
            ) * 100,
            2
        ) AS percent_of_total_ar,
        CASE
            WHEN currency IN ('UYU', 'BRL')
            THEN ROUND(
                (
                    CAST(SUM(open_amount_usd) AS REAL)
                    / NULLIF(CAST((SELECT total_open_ar_usd FROM total_open_ar) AS REAL), 0)
                ) * 100,
                2
            )
            ELSE NULL
        END AS foreign_currency_ar_percent,
        NULL AS dso,
        NULL AS total_invoiced_usd,
        NULL AS open_ar_usd,
        CASE
            WHEN SUM(open_amount_local) <> 0
            THEN ROUND(
                CAST(SUM(open_amount_usd) AS REAL)
                / NULLIF(CAST(SUM(open_amount_local) AS REAL), 0),
                4
            )
            ELSE NULL
        END AS implied_usd_rate
    FROM invoice_bucketed
    WHERE open_ar_flag = 1
      AND ROUND(open_amount_local, 2) > 0
    GROUP BY
        currency
),

foreign_currency_summary AS (
    SELECT
        '02 - Foreign currency AR percent' AS analysis_section,
        'FX' AS currency,
        NULL AS country,
        NULL AS customer_id,
        'UYU and BRL customers' AS customer_name,
        NULL AS customer_type,
        NULL AS risk_tier,
        NULL AS account_manager,
        NULL AS aging_bucket,
        NULL AS aging_bucket_sort,
        COUNT(*) AS invoice_count,
        COUNT(DISTINCT customer_id) AS customer_count,
        ROUND(SUM(open_amount_local), 2) AS local_ar_amount,
        ROUND(SUM(open_amount_usd), 2) AS ar_amount_usd,
        ROUND(
            (
                CAST(SUM(open_amount_usd) AS REAL)
                / NULLIF(CAST((SELECT total_open_ar_usd FROM total_open_ar) AS REAL), 0)
            ) * 100,
            2
        ) AS percent_of_total_ar,
        ROUND(
            (
                CAST(SUM(open_amount_usd) AS REAL)
                / NULLIF(CAST((SELECT total_open_ar_usd FROM total_open_ar) AS REAL), 0)
            ) * 100,
            2
        ) AS foreign_currency_ar_percent,
        NULL AS dso,
        NULL AS total_invoiced_usd,
        NULL AS open_ar_usd,
        NULL AS implied_usd_rate
    FROM invoice_bucketed
    WHERE open_ar_flag = 1
      AND ROUND(open_amount_local, 2) > 0
      AND currency IN ('UYU', 'BRL')
),

overdue_foreign_currency_accounts AS (
    SELECT
        '03 - Overdue foreign currency accounts' AS analysis_section,
        currency,
        country,
        customer_id,
        customer_name,
        customer_type,
        risk_tier,
        account_manager,
        NULL AS aging_bucket,
        NULL AS aging_bucket_sort,
        COUNT(*) AS invoice_count,
        1 AS customer_count,
        ROUND(SUM(open_amount_local), 2) AS local_ar_amount,
        ROUND(SUM(open_amount_usd), 2) AS ar_amount_usd,
        ROUND(
            (
                CAST(SUM(open_amount_usd) AS REAL)
                / NULLIF(CAST((SELECT total_open_ar_usd FROM total_open_ar) AS REAL), 0)
            ) * 100,
            2
        ) AS percent_of_total_ar,
        ROUND(
            (
                CAST(SUM(open_amount_usd) AS REAL)
                / NULLIF(CAST((SELECT total_open_ar_usd FROM total_open_ar) AS REAL), 0)
            ) * 100,
            2
        ) AS foreign_currency_ar_percent,
        NULL AS dso,
        NULL AS total_invoiced_usd,
        NULL AS open_ar_usd,
        CASE
            WHEN SUM(open_amount_local) <> 0
            THEN ROUND(
                CAST(SUM(open_amount_usd) AS REAL)
                / NULLIF(CAST(SUM(open_amount_local) AS REAL), 0),
                4
            )
            ELSE NULL
        END AS implied_usd_rate
    FROM invoice_bucketed
    WHERE currency IN ('UYU', 'BRL')
      AND open_ar_flag = 1
      AND ROUND(open_amount_local, 2) > 0
      AND recalculated_days_overdue > 0
    GROUP BY
        currency,
        country,
        customer_id,
        customer_name,
        customer_type,
        risk_tier,
        account_manager
),

overdue_ar_by_currency_bucket AS (
    SELECT
        '04 - Overdue AR by currency and aging bucket' AS analysis_section,
        currency,
        NULL AS country,
        NULL AS customer_id,
        'All customers' AS customer_name,
        NULL AS customer_type,
        NULL AS risk_tier,
        NULL AS account_manager,
        aging_bucket,
        aging_bucket_sort,
        COUNT(*) AS invoice_count,
        COUNT(DISTINCT customer_id) AS customer_count,
        ROUND(SUM(open_amount_local), 2) AS local_ar_amount,
        ROUND(SUM(open_amount_usd), 2) AS ar_amount_usd,
        ROUND(
            (
                CAST(SUM(open_amount_usd) AS REAL)
                / NULLIF(CAST((SELECT total_open_ar_usd FROM total_open_ar) AS REAL), 0)
            ) * 100,
            2
        ) AS percent_of_total_ar,
        CASE
            WHEN currency IN ('UYU', 'BRL')
            THEN ROUND(
                (
                    CAST(SUM(open_amount_usd) AS REAL)
                    / NULLIF(CAST((SELECT total_open_ar_usd FROM total_open_ar) AS REAL), 0)
                ) * 100,
                2
            )
            ELSE NULL
        END AS foreign_currency_ar_percent,
        NULL AS dso,
        NULL AS total_invoiced_usd,
        NULL AS open_ar_usd,
        CASE
            WHEN SUM(open_amount_local) <> 0
            THEN ROUND(
                CAST(SUM(open_amount_usd) AS REAL)
                / NULLIF(CAST(SUM(open_amount_local) AS REAL), 0),
                4
            )
            ELSE NULL
        END AS implied_usd_rate
    FROM invoice_bucketed
    WHERE open_ar_flag = 1
      AND ROUND(open_amount_local, 2) > 0
      AND recalculated_days_overdue > 0
    GROUP BY
        currency,
        aging_bucket,
        aging_bucket_sort
),

dso_by_currency AS (
    SELECT
        '05 - DSO by currency' AS analysis_section,
        currency,
        NULL AS country,
        NULL AS customer_id,
        'All customers' AS customer_name,
        NULL AS customer_type,
        NULL AS risk_tier,
        NULL AS account_manager,
        NULL AS aging_bucket,
        NULL AS aging_bucket_sort,
        COUNT(*) AS invoice_count,
        COUNT(DISTINCT customer_id) AS customer_count,
        NULL AS local_ar_amount,
        NULL AS ar_amount_usd,
        NULL AS percent_of_total_ar,
        NULL AS foreign_currency_ar_percent,
        ROUND(
            (
                CAST(
                    SUM(
                        CASE
                            WHEN open_ar_flag = 1
                             AND ROUND(open_amount_local, 2) > 0
                                THEN open_amount_usd
                            ELSE 0
                        END
                    ) AS REAL
                )
                / NULLIF(CAST(SUM(amount_usd) AS REAL), 0)
            ) * 365,
            2
        ) AS dso,
        ROUND(SUM(amount_usd), 2) AS total_invoiced_usd,
        ROUND(
            SUM(
                CASE
                    WHEN open_ar_flag = 1
                     AND ROUND(open_amount_local, 2) > 0
                        THEN open_amount_usd
                    ELSE 0
                END
            ),
            2
        ) AS open_ar_usd,
        CASE
            WHEN SUM(amount) <> 0
            THEN ROUND(
                CAST(SUM(amount_usd) AS REAL)
                / NULLIF(CAST(SUM(amount) AS REAL), 0),
                4
            )
            ELSE NULL
        END AS implied_usd_rate
    FROM invoice_bucketed
    GROUP BY
        currency
)

SELECT *
FROM currency_ar_summary

UNION ALL

SELECT *
FROM foreign_currency_summary

UNION ALL

SELECT *
FROM overdue_foreign_currency_accounts

UNION ALL

SELECT *
FROM overdue_ar_by_currency_bucket

UNION ALL

SELECT *
FROM dso_by_currency

ORDER BY
    analysis_section,
    currency,
    country,
    customer_id,
    aging_bucket_sort;