/*
Payment Behavior

Purpose:
Analyzes customer payment behavior to identify late payment patterns, short payments, unapplied cash, early pay discounts, and broken payment promises.

This file returns:
1. Average days late by customer.
2. Short pay analysis by customer.
3. Unapplied cash by customer.
4. Early pay discounts by accounting period.
5. Broken payment promises.

Reporting date:
2025-06-30

Approved source-aligned logic:
- Uses invoices as the base table for paid invoice behavior.
- Uses payments for unapplied cash and early pay discount analysis.
- Uses collections_dunning for broken payment promises.
- Uses customers to add customer, country, risk, and account manager attributes.
- Uses amount_usd and payment_amount_usd for monetary values where already available.
- Derives USD value for local-only payment fields using stored local-to-USD payment ratio.
- Uses decimal-safe division for invoice and payment USD ratios.
- Excludes reversed payments from payment-based calculations.
- Source CSV stores days_to_pay as days relative to due date, not invoice-date-to-payment-date elapsed days.
- Average days late uses paid invoices where days_to_pay > 0.
- Days late = days_to_pay.
- Short pay analysis uses invoices where amount_paid < amount, excluding discount-backed early-payment invoices.
- Short pay USD = (amount - amount_paid) * decimal-safe invoice USD ratio.
- Unapplied cash uses amount_unapplied > 0.
- Early pay discounts use discount_amount > 0.
- Broken payment promises use promise_kept = 0 and promised_payment_date < 2025-06-30.
- Normalizes imported promised payment date text before broken-promise calculations.
- Handles both YYYY-MM-DD and M/D/YYYY style date text.
*/

WITH reporting_parameters AS (
    SELECT
        '2025-06-30' AS reporting_date
),

payment_by_invoice AS (
    SELECT
        invoice_id,
        COUNT(*) AS payment_record_count,
        SUM(COALESCE(payment_amount, 0)) AS total_payment_amount,
        SUM(COALESCE(payment_amount_usd, 0)) AS total_payment_amount_usd,
        SUM(COALESCE(amount_applied, 0)) AS total_amount_applied,
        SUM(COALESCE(amount_unapplied, 0)) AS total_amount_unapplied,
        SUM(COALESCE(discount_amount, 0)) AS total_discount_amount
    FROM payments
    WHERE COALESCE(reversal_flag, 0) = 0
      AND COALESCE(payment_status, '') <> 'Reversed'
    GROUP BY
        invoice_id
),

invoice_base AS (
    SELECT
        i.invoice_id,
        i.customer_id,
        c.customer_name,
        c.country,
        c.risk_tier,
        c.account_manager,
        i.invoice_date,
        i.due_date,
        i.amount,
        i.currency,
        i.amount_usd,
        i.status,
        i.product_category,
        i.payment_terms,
        i.payment_date,
        i.amount_paid,
        i.days_to_pay,
        i.days_overdue,
        i.dispute_flag,
        i.dispute_reason,
        i.collection_flag,
        i.document_type,
        COALESCE(pbi.payment_record_count, 0) AS payment_record_count,
        COALESCE(pbi.total_discount_amount, 0) AS total_discount_amount,

        CASE
            WHEN i.amount <> 0
            THEN CAST(i.amount_usd AS REAL) / NULLIF(CAST(i.amount AS REAL), 0)
            ELSE NULL
        END AS invoice_usd_ratio
    FROM invoices i
    LEFT JOIN customers c
        ON i.customer_id = c.customer_id
    LEFT JOIN payment_by_invoice pbi
        ON i.invoice_id = pbi.invoice_id
),

late_payment_summary AS (
    SELECT
        '01 - Average days late by customer' AS analysis_section,
        customer_id,
        customer_name,
        country,
        risk_tier,
        account_manager,
        NULL AS accounting_period,
        COUNT(*) AS record_count,
        COUNT(*) AS invoice_count,
        0 AS payment_count,
        0 AS dunning_count,
        ROUND(AVG(days_to_pay), 2) AS average_days_late,
        MAX(days_to_pay) AS max_days_late,
        NULL AS short_pay_amount_usd,
        NULL AS unapplied_cash_usd,
        NULL AS discount_amount_usd,
        NULL AS broken_promise_amount_usd,
        ROUND(SUM(amount_usd), 2) AS related_invoice_amount_usd,
        'Paid invoices where source days_to_pay > 0. Source days_to_pay means days after due date.' AS notes
    FROM invoice_base
    WHERE status = 'Paid'
      AND payment_date IS NOT NULL
      AND days_to_pay > 0
      AND COALESCE(document_type, 'INV') = 'INV'
    GROUP BY
        customer_id,
        customer_name,
        country,
        risk_tier,
        account_manager
),

short_pay_summary AS (
    SELECT
        '02 - Short pay analysis by customer' AS analysis_section,
        customer_id,
        customer_name,
        country,
        risk_tier,
        account_manager,
        NULL AS accounting_period,
        COUNT(*) AS record_count,
        COUNT(*) AS invoice_count,
        0 AS payment_count,
        0 AS dunning_count,
        NULL AS average_days_late,
        NULL AS max_days_late,
        ROUND(SUM((amount - amount_paid) * invoice_usd_ratio), 2) AS short_pay_amount_usd,
        NULL AS unapplied_cash_usd,
        NULL AS discount_amount_usd,
        NULL AS broken_promise_amount_usd,
        ROUND(SUM(amount_usd), 2) AS related_invoice_amount_usd,
        'Invoices where amount_paid < amount, excluding invoices with early-payment discount records.' AS notes
    FROM invoice_base
    WHERE amount_paid IS NOT NULL
      AND ROUND(amount_paid, 2) < ROUND(amount, 2)
      AND COALESCE(total_discount_amount, 0) = 0
      AND status <> 'Written Off'
      AND COALESCE(document_type, 'INV') = 'INV'
      AND invoice_usd_ratio IS NOT NULL
    GROUP BY
        customer_id,
        customer_name,
        country,
        risk_tier,
        account_manager
),

payment_base AS (
    SELECT
        p.payment_id,
        p.customer_id,
        c.customer_name,
        c.country,
        c.risk_tier,
        c.account_manager,
        p.invoice_id,
        p.receipt_date,
        p.posting_date,
        p.clearing_date,
        p.payment_amount,
        p.currency,
        p.payment_amount_usd,
        p.amount_applied,
        p.amount_unapplied,
        p.discount_amount,
        p.payment_method,
        p.payment_status,
        p.payment_reference,
        p.accounting_period,
        p.reversal_flag,

        CASE
            WHEN p.payment_amount <> 0
            THEN CAST(p.payment_amount_usd AS REAL) / NULLIF(CAST(p.payment_amount AS REAL), 0)
            ELSE NULL
        END AS payment_usd_ratio
    FROM payments p
    LEFT JOIN customers c
        ON p.customer_id = c.customer_id
    WHERE COALESCE(p.reversal_flag, 0) = 0
      AND COALESCE(p.payment_status, '') <> 'Reversed'
),

unapplied_cash_summary AS (
    SELECT
        '03 - Unapplied cash by customer' AS analysis_section,
        customer_id,
        customer_name,
        country,
        risk_tier,
        account_manager,
        NULL AS accounting_period,
        COUNT(*) AS record_count,
        0 AS invoice_count,
        COUNT(*) AS payment_count,
        0 AS dunning_count,
        NULL AS average_days_late,
        NULL AS max_days_late,
        NULL AS short_pay_amount_usd,
        ROUND(SUM(amount_unapplied * payment_usd_ratio), 2) AS unapplied_cash_usd,
        NULL AS discount_amount_usd,
        NULL AS broken_promise_amount_usd,
        ROUND(SUM(payment_amount_usd), 2) AS related_invoice_amount_usd,
        'Payments where amount_unapplied > 0. USD value derived from decimal-safe payment_amount_usd / payment_amount.' AS notes
    FROM payment_base
    WHERE amount_unapplied > 0
      AND payment_usd_ratio IS NOT NULL
    GROUP BY
        customer_id,
        customer_name,
        country,
        risk_tier,
        account_manager
),

early_discount_summary AS (
    SELECT
        '04 - Early pay discounts by accounting period' AS analysis_section,
        NULL AS customer_id,
        'All discount customers' AS customer_name,
        NULL AS country,
        NULL AS risk_tier,
        NULL AS account_manager,
        accounting_period,
        COUNT(*) AS record_count,
        0 AS invoice_count,
        COUNT(*) AS payment_count,
        0 AS dunning_count,
        NULL AS average_days_late,
        NULL AS max_days_late,
        NULL AS short_pay_amount_usd,
        NULL AS unapplied_cash_usd,
        ROUND(SUM(discount_amount * payment_usd_ratio), 2) AS discount_amount_usd,
        NULL AS broken_promise_amount_usd,
        ROUND(SUM(payment_amount_usd), 2) AS related_invoice_amount_usd,
        'Payments where discount_amount > 0, grouped by accounting period.'
            AS notes
    FROM payment_base
    WHERE discount_amount > 0
      AND payment_usd_ratio IS NOT NULL
    GROUP BY
        accounting_period
),

dunning_raw AS (
    SELECT
        d.dunning_id,
        d.customer_id,
        c.customer_name,
        c.country,
        c.risk_tier,
        c.account_manager,
        d.invoice_id,
        d.dunning_level,
        d.dunning_date,
        d.due_date,
        d.days_overdue,
        d.outstanding_amount,
        d.currency,
        d.outstanding_amount_usd,
        d.promised_payment_date,
        TRIM(d.promised_payment_date) AS promised_payment_date_clean,
        d.promised_amount,
        d.promise_kept,
        d.write_off_flag
    FROM collections_dunning d
    LEFT JOIN customers c
        ON d.customer_id = c.customer_id
),

dunning_slash_parse AS (
    SELECT
        *,
        INSTR(promised_payment_date_clean, '/') AS first_slash_position,
        SUBSTR(
            promised_payment_date_clean,
            INSTR(promised_payment_date_clean, '/') + 1
        ) AS text_after_first_slash
    FROM dunning_raw
),

dunning_slash_parse_2 AS (
    SELECT
        *,
        INSTR(text_after_first_slash, '/') AS second_slash_position
    FROM dunning_slash_parse
),

dunning_normalized AS (
    SELECT
        *,
        CASE
            WHEN promised_payment_date_clean IS NULL
              OR promised_payment_date_clean = ''
            THEN NULL

            WHEN promised_payment_date_clean LIKE '____-__-__'
            THEN promised_payment_date_clean

            WHEN first_slash_position > 0
             AND second_slash_position > 0
            THEN printf(
                '%04d-%02d-%02d',
                CAST(SUBSTR(text_after_first_slash, second_slash_position + 1) AS INTEGER),
                CAST(SUBSTR(promised_payment_date_clean, 1, first_slash_position - 1) AS INTEGER),
                CAST(SUBSTR(text_after_first_slash, 1, second_slash_position - 1) AS INTEGER)
            )

            ELSE NULL
        END AS normalized_promised_payment_date
    FROM dunning_slash_parse_2
),

broken_promise_summary AS (
    SELECT
        '05 - Broken payment promises' AS analysis_section,
        customer_id,
        customer_name,
        country,
        risk_tier,
        account_manager,
        NULL AS accounting_period,
        COUNT(*) AS record_count,
        0 AS invoice_count,
        0 AS payment_count,
        COUNT(*) AS dunning_count,
        NULL AS average_days_late,
        NULL AS max_days_late,
        NULL AS short_pay_amount_usd,
        NULL AS unapplied_cash_usd,
        NULL AS discount_amount_usd,
        ROUND(SUM(outstanding_amount_usd), 2) AS broken_promise_amount_usd,
        ROUND(SUM(outstanding_amount_usd), 2) AS related_invoice_amount_usd,
        'Dunning records where promise_kept = 0 and normalized promised payment date is before 2025-06-30.' AS notes
    FROM dunning_normalized
    WHERE promise_kept = 0
      AND normalized_promised_payment_date < (
            SELECT reporting_date
            FROM reporting_parameters
      )
    GROUP BY
        customer_id,
        customer_name,
        country,
        risk_tier,
        account_manager
)

SELECT *
FROM late_payment_summary

UNION ALL

SELECT *
FROM short_pay_summary

UNION ALL

SELECT *
FROM unapplied_cash_summary

UNION ALL

SELECT *
FROM early_discount_summary

UNION ALL

SELECT *
FROM broken_promise_summary

ORDER BY
    analysis_section,
    customer_id,
    accounting_period;