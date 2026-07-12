-- ============================================================
-- File: 08_credit_risk.sql
-- Project: Nexcore AR Analytics
-- Description: Credit utilization, high-risk AR exposure, payment trend, and customer credit risk summary
-- Reporting Date: 2025-06-30
-- ============================================================

/*
Purpose:
Analyzes customer credit risk.

This file returns:
1. Credit utilization by customer.
2. High-risk AR exposure as a percentage of total open AR.
3. Payment trend by customer using recent and prior payment behavior.
4. Customer credit risk summary using invoice, dispute, and collections indicators.

Reporting date:
2025-06-30

Approved corrected logic:
- Credit utilization = corrected customer open AR in USD / credit_limit * 100.
- Corrected open local balance = amount - amount_paid - approved discount amount.
- Corrected open USD balance = corrected open local balance * decimal-safe amount_usd / amount.
- Approved discount source = payments.discount_amount.
- Reversed payments are excluded from discount adjustments.
- Open AR includes invoices with status Open, Overdue, Partial, or Dispute.
- Only positive corrected open balances are included in open AR exposure.
- Overdue AR risk is based on recalculated days overdue from due_date to 2025-06-30.
- Total invoiced USD remains gross invoice amount_usd.
- High-risk AR exposure uses customers where risk_tier = 'High'.
- Payment trend compares average days from due date in the last 3 months versus the prior 3 months.
- Source days_to_pay is treated as days relative to due date.
- Deteriorating: recent average is more than 5 days worse than prior average.
- Improving: recent average is more than 5 days better than prior average.
- Stable: variance is within 5 days or there is insufficient comparison history.
- All utilization and percentage calculations use decimal-safe division.
*/

WITH reporting_parameters AS (
    SELECT
        DATE('2025-06-30') AS reporting_date,
        '2025-04-01' AS recent_period_start,
        '2025-06-30' AS recent_period_end,
        '2025-01-01' AS prior_period_start,
        '2025-03-31' AS prior_period_end
),

customer_base AS (
    SELECT
        customer_id,
        customer_name,
        country,
        region,
        currency,
        customer_type,
        credit_limit,
        credit_limit_local,
        risk_tier,
        payment_terms,
        account_manager,
        account_status
    FROM customers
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

invoice_raw AS (
    SELECT
        i.invoice_id,
        i.customer_id,
        c.customer_name,
        c.country,
        c.region,
        c.customer_type,
        c.risk_tier,
        c.account_manager,
        i.invoice_date,
        i.due_date,
        TRIM(i.due_date) AS due_date_clean,
        i.amount,
        i.currency,
        i.amount_usd,
        i.status,
        i.product_category,
        i.payment_terms,
        i.payment_date,
        TRIM(i.payment_date) AS payment_date_clean,
        i.amount_paid,
        i.days_to_pay,
        i.days_overdue,
        i.dispute_flag,
        i.dispute_reason,
        i.collection_flag,
        i.document_type,
        COALESCE(pa.total_discount_amount, 0) AS total_discount_amount
    FROM invoices i
    LEFT JOIN customers c
        ON i.customer_id = c.customer_id
    LEFT JOIN payment_adjustments pa
        ON i.invoice_id = pa.invoice_id
    WHERE COALESCE(i.document_type, 'INV') = 'INV'
),

invoice_date_parse AS (
    SELECT
        *,
        INSTR(payment_date_clean, '/') AS payment_first_slash_position,
        SUBSTR(
            payment_date_clean,
            INSTR(payment_date_clean, '/') + 1
        ) AS payment_text_after_first_slash,

        INSTR(due_date_clean, '/') AS due_first_slash_position,
        SUBSTR(
            due_date_clean,
            INSTR(due_date_clean, '/') + 1
        ) AS due_text_after_first_slash
    FROM invoice_raw
),

invoice_date_parse_2 AS (
    SELECT
        *,
        INSTR(payment_text_after_first_slash, '/') AS payment_second_slash_position,
        INSTR(due_text_after_first_slash, '/') AS due_second_slash_position
    FROM invoice_date_parse
),

invoice_base AS (
    SELECT
        *,

        CASE
            WHEN payment_date_clean IS NULL
              OR payment_date_clean = ''
            THEN NULL

            WHEN payment_date_clean LIKE '____-__-__'
            THEN payment_date_clean

            WHEN payment_first_slash_position > 0
             AND payment_second_slash_position > 0
            THEN printf(
                '%04d-%02d-%02d',
                CAST(SUBSTR(payment_text_after_first_slash, payment_second_slash_position + 1) AS INTEGER),
                CAST(SUBSTR(payment_date_clean, 1, payment_first_slash_position - 1) AS INTEGER),
                CAST(SUBSTR(payment_text_after_first_slash, 1, payment_second_slash_position - 1) AS INTEGER)
            )

            ELSE NULL
        END AS normalized_payment_date,

        CASE
            WHEN due_date_clean IS NULL
              OR due_date_clean = ''
            THEN NULL

            WHEN due_date_clean LIKE '____-__-__'
            THEN due_date_clean

            WHEN due_first_slash_position > 0
             AND due_second_slash_position > 0
            THEN printf(
                '%04d-%02d-%02d',
                CAST(SUBSTR(due_text_after_first_slash, due_second_slash_position + 1) AS INTEGER),
                CAST(SUBSTR(due_date_clean, 1, due_first_slash_position - 1) AS INTEGER),
                CAST(SUBSTR(due_text_after_first_slash, 1, due_second_slash_position - 1) AS INTEGER)
            )

            ELSE NULL
        END AS normalized_due_date,

        CASE
            WHEN status IN ('Open', 'Overdue', 'Partial', 'Dispute')
            THEN 1
            ELSE 0
        END AS open_ar_flag,

        ROUND(
            amount
            - COALESCE(amount_paid, 0)
            - COALESCE(total_discount_amount, 0),
            2
        ) AS open_amount_local,

        ROUND(
            CASE
                WHEN amount = 0 THEN 0
                ELSE (
                    amount
                    - COALESCE(amount_paid, 0)
                    - COALESCE(total_discount_amount, 0)
                ) * (
                    CAST(amount_usd AS REAL)
                    / NULLIF(CAST(amount AS REAL), 0)
                )
            END,
            2
        ) AS open_amount_usd

    FROM invoice_date_parse_2
),

invoice_risk_base AS (
    SELECT
        *,

        CASE
            WHEN normalized_due_date IS NULL THEN NULL
            ELSE CAST(
                JULIANDAY((SELECT reporting_date FROM reporting_parameters))
                - JULIANDAY(normalized_due_date)
                AS INTEGER
            )
        END AS recalculated_days_overdue,

        CASE
            WHEN open_ar_flag = 1
             AND ROUND(open_amount_local, 2) > 0
            THEN 1
            ELSE 0
        END AS corrected_open_ar_flag

    FROM invoice_base
),

invoice_summary AS (
    SELECT
        customer_id,
        COUNT(*) AS total_invoice_count,

        SUM(
            CASE
                WHEN corrected_open_ar_flag = 1 THEN 1
                ELSE 0
            END
        ) AS open_invoice_count,

        ROUND(SUM(amount_usd), 2) AS total_invoiced_usd,

        ROUND(
            SUM(
                CASE
                    WHEN corrected_open_ar_flag = 1 THEN open_amount_usd
                    ELSE 0
                END
            ),
            2
        ) AS open_ar_usd,

        SUM(
            CASE
                WHEN corrected_open_ar_flag = 1
                 AND recalculated_days_overdue > 0
                THEN 1
                ELSE 0
            END
        ) AS overdue_invoice_count,

        ROUND(
            SUM(
                CASE
                    WHEN corrected_open_ar_flag = 1
                     AND recalculated_days_overdue > 0
                    THEN open_amount_usd
                    ELSE 0
                END
            ),
            2
        ) AS overdue_ar_usd,

        MAX(
            CASE
                WHEN corrected_open_ar_flag = 1
                THEN recalculated_days_overdue
                ELSE 0
            END
        ) AS max_days_overdue,

        SUM(
            CASE
                WHEN dispute_flag = 1 THEN 1
                ELSE 0
            END
        ) AS dispute_invoice_count,

        SUM(
            CASE
                WHEN collection_flag = 1 THEN 1
                ELSE 0
            END
        ) AS collection_flag_count,

        ROUND(
            SUM(
                CASE
                    WHEN status = 'Written Off' THEN amount_usd
                    ELSE 0
                END
            ),
            2
        ) AS written_off_amount_usd
    FROM invoice_risk_base
    GROUP BY
        customer_id
),

total_open_ar AS (
    SELECT
        SUM(open_ar_usd) AS total_open_ar_usd
    FROM invoice_summary
),

dispute_summary AS (
    SELECT
        customer_id,
        COUNT(*) AS dispute_count,

        SUM(
            CASE
                WHEN dispute_status = 'Open' THEN 1
                ELSE 0
            END
        ) AS open_dispute_count,

        ROUND(SUM(dispute_amount_usd), 2) AS dispute_amount_usd,

        ROUND(
            SUM(
                CASE
                    WHEN dispute_status = 'Open' THEN dispute_amount_usd
                    ELSE 0
                END
            ),
            2
        ) AS open_dispute_amount_usd
    FROM disputes
    GROUP BY
        customer_id
),

dunning_raw AS (
    SELECT
        d.dunning_id,
        d.customer_id,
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
        d.escalated_to_collections,
        d.write_off_flag
    FROM collections_dunning d
),

dunning_date_parse AS (
    SELECT
        *,
        INSTR(promised_payment_date_clean, '/') AS first_slash_position,
        SUBSTR(
            promised_payment_date_clean,
            INSTR(promised_payment_date_clean, '/') + 1
        ) AS text_after_first_slash
    FROM dunning_raw
),

dunning_date_parse_2 AS (
    SELECT
        *,
        INSTR(text_after_first_slash, '/') AS second_slash_position
    FROM dunning_date_parse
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
    FROM dunning_date_parse_2
),

dunning_summary AS (
    SELECT
        customer_id,
        COUNT(*) AS dunning_count,
        MAX(dunning_level) AS max_dunning_level,

        SUM(
            CASE
                WHEN promise_kept = 0
                 AND normalized_promised_payment_date < (
                        SELECT reporting_date
                        FROM reporting_parameters
                    )
                THEN 1
                ELSE 0
            END
        ) AS broken_promise_count,

        SUM(
            CASE
                WHEN escalated_to_collections = 1 THEN 1
                ELSE 0
            END
        ) AS collection_escalation_count,

        SUM(
            CASE
                WHEN write_off_flag = 1 THEN 1
                ELSE 0
            END
        ) AS dunning_write_off_count
    FROM dunning_normalized
    GROUP BY
        customer_id
),

payment_trend_base AS (
    SELECT
        customer_id,
        normalized_payment_date,
        days_to_pay,

        CASE
            WHEN normalized_payment_date BETWEEN (
                    SELECT recent_period_start
                    FROM reporting_parameters
                 )
                 AND (
                    SELECT recent_period_end
                    FROM reporting_parameters
                 )
            THEN 'Recent 3 Months'

            WHEN normalized_payment_date BETWEEN (
                    SELECT prior_period_start
                    FROM reporting_parameters
                 )
                 AND (
                    SELECT prior_period_end
                    FROM reporting_parameters
                 )
            THEN 'Prior 3 Months'

            ELSE NULL
        END AS trend_period
    FROM invoice_base
    WHERE status = 'Paid'
      AND normalized_payment_date IS NOT NULL
      AND days_to_pay IS NOT NULL
),

payment_trend_summary AS (
    SELECT
        customer_id,

        ROUND(
            AVG(
                CASE
                    WHEN trend_period = 'Prior 3 Months' THEN days_to_pay
                    ELSE NULL
                END
            ),
            2
        ) AS prior_period_avg_days_from_due,

        ROUND(
            AVG(
                CASE
                    WHEN trend_period = 'Recent 3 Months' THEN days_to_pay
                    ELSE NULL
                END
            ),
            2
        ) AS recent_period_avg_days_from_due,

        COUNT(
            CASE
                WHEN trend_period = 'Prior 3 Months' THEN 1
                ELSE NULL
            END
        ) AS prior_period_paid_invoice_count,

        COUNT(
            CASE
                WHEN trend_period = 'Recent 3 Months' THEN 1
                ELSE NULL
            END
        ) AS recent_period_paid_invoice_count
    FROM payment_trend_base
    WHERE trend_period IS NOT NULL
    GROUP BY
        customer_id
),

payment_trend_classification AS (
    SELECT
        customer_id,
        prior_period_avg_days_from_due,
        recent_period_avg_days_from_due,
        prior_period_paid_invoice_count,
        recent_period_paid_invoice_count,

        CASE
            WHEN prior_period_avg_days_from_due IS NULL
              OR recent_period_avg_days_from_due IS NULL
            THEN 'Stable'

            WHEN recent_period_avg_days_from_due - prior_period_avg_days_from_due > 5
            THEN 'Deteriorating'

            WHEN prior_period_avg_days_from_due - recent_period_avg_days_from_due > 5
            THEN 'Improving'

            ELSE 'Stable'
        END AS payment_trend
    FROM payment_trend_summary
),

customer_risk_base AS (
    SELECT
        cb.customer_id,
        cb.customer_name,
        cb.country,
        cb.customer_type,
        cb.risk_tier,
        cb.account_manager,
        ROUND(cb.credit_limit, 2) AS credit_limit_usd,

        ROUND(COALESCE(inv.open_ar_usd, 0), 2) AS open_ar_balance_usd,

        ROUND(
            (
                CAST(COALESCE(inv.open_ar_usd, 0) AS REAL)
                / NULLIF(CAST(cb.credit_limit AS REAL), 0)
            ) * 100,
            2
        ) AS credit_utilization_percent,

        CASE
            WHEN (
                CAST(COALESCE(inv.open_ar_usd, 0) AS REAL)
                / NULLIF(CAST(cb.credit_limit AS REAL), 0)
            ) * 100 >= 100 THEN 'At Limit'

            WHEN (
                CAST(COALESCE(inv.open_ar_usd, 0) AS REAL)
                / NULLIF(CAST(cb.credit_limit AS REAL), 0)
            ) * 100 >= 80 THEN 'Near Limit'

            ELSE 'Within Limit'
        END AS credit_utilization_status,

        ROUND(COALESCE(inv.total_invoiced_usd, 0), 2) AS total_invoiced_usd,
        ROUND(COALESCE(inv.open_ar_usd, 0), 2) AS open_ar_usd,

        ROUND(
            (
                CAST(COALESCE(inv.open_ar_usd, 0) AS REAL)
                / NULLIF(CAST((SELECT total_open_ar_usd FROM total_open_ar) AS REAL), 0)
            ) * 100,
            2
        ) AS open_ar_percent_of_total,

        CASE
            WHEN cb.risk_tier = 'High'
            THEN ROUND(COALESCE(inv.open_ar_usd, 0), 2)
            ELSE NULL
        END AS high_risk_ar_usd,

        CASE
            WHEN cb.risk_tier = 'High'
            THEN ROUND(
                (
                    CAST(COALESCE(inv.open_ar_usd, 0) AS REAL)
                    / NULLIF(CAST((SELECT total_open_ar_usd FROM total_open_ar) AS REAL), 0)
                ) * 100,
                2
            )
            ELSE NULL
        END AS high_risk_ar_percent,

        pt.prior_period_avg_days_from_due,
        pt.recent_period_avg_days_from_due,
        COALESCE(pt.payment_trend, 'Stable') AS payment_trend,

        COALESCE(inv.total_invoice_count, 0) AS total_invoice_count,
        COALESCE(inv.open_invoice_count, 0) AS open_invoice_count,
        COALESCE(inv.overdue_invoice_count, 0) AS overdue_invoice_count,
        ROUND(COALESCE(inv.overdue_ar_usd, 0), 2) AS overdue_ar_usd,
        COALESCE(inv.max_days_overdue, 0) AS max_days_overdue,

        COALESCE(ds.dispute_count, 0) AS dispute_count,
        COALESCE(ds.open_dispute_count, 0) AS open_dispute_count,
        ROUND(COALESCE(ds.open_dispute_amount_usd, 0), 2) AS open_dispute_amount_usd,

        COALESCE(inv.collection_flag_count, 0) AS collection_flag_count,
        COALESCE(dun.dunning_count, 0) AS dunning_count,
        COALESCE(dun.max_dunning_level, 0) AS max_dunning_level,
        COALESCE(dun.broken_promise_count, 0) AS broken_promise_count,
        COALESCE(dun.collection_escalation_count, 0) AS collection_escalation_count,
        ROUND(COALESCE(inv.written_off_amount_usd, 0), 2) AS written_off_amount_usd

    FROM customer_base cb
    LEFT JOIN invoice_summary inv
        ON cb.customer_id = inv.customer_id
    LEFT JOIN dispute_summary ds
        ON cb.customer_id = ds.customer_id
    LEFT JOIN dunning_summary dun
        ON cb.customer_id = dun.customer_id
    LEFT JOIN payment_trend_classification pt
        ON cb.customer_id = pt.customer_id
),

credit_utilization_section AS (
    SELECT
        '01 - Credit utilization by customer' AS analysis_section,
        customer_id,
        customer_name,
        country,
        customer_type,
        risk_tier,
        account_manager,
        credit_limit_usd,
        open_ar_balance_usd,
        credit_utilization_percent,
        credit_utilization_status,
        total_invoiced_usd,
        open_ar_usd,
        open_ar_percent_of_total,
        NULL AS high_risk_ar_usd,
        NULL AS high_risk_ar_percent,
        NULL AS prior_period_avg_days_from_due,
        NULL AS recent_period_avg_days_from_due,
        NULL AS payment_trend,
        total_invoice_count,
        open_invoice_count,
        overdue_invoice_count,
        overdue_ar_usd,
        max_days_overdue,
        dispute_count,
        open_dispute_count,
        open_dispute_amount_usd,
        collection_flag_count,
        dunning_count,
        max_dunning_level,
        broken_promise_count,
        collection_escalation_count,
        written_off_amount_usd
    FROM customer_risk_base
),

high_risk_exposure_section AS (
    SELECT
        '02 - High-risk AR exposure' AS analysis_section,
        NULL AS customer_id,
        'High-risk customers' AS customer_name,
        NULL AS country,
        NULL AS customer_type,
        'High' AS risk_tier,
        NULL AS account_manager,
        NULL AS credit_limit_usd,
        NULL AS open_ar_balance_usd,
        NULL AS credit_utilization_percent,
        NULL AS credit_utilization_status,
        ROUND(SUM(total_invoiced_usd), 2) AS total_invoiced_usd,
        ROUND(SUM(open_ar_usd), 2) AS open_ar_usd,
        ROUND(
            (
                CAST(SUM(open_ar_usd) AS REAL)
                / NULLIF(CAST((SELECT total_open_ar_usd FROM total_open_ar) AS REAL), 0)
            ) * 100,
            2
        ) AS open_ar_percent_of_total,
        ROUND(SUM(open_ar_usd), 2) AS high_risk_ar_usd,
        ROUND(
            (
                CAST(SUM(open_ar_usd) AS REAL)
                / NULLIF(CAST((SELECT total_open_ar_usd FROM total_open_ar) AS REAL), 0)
            ) * 100,
            2
        ) AS high_risk_ar_percent,
        NULL AS prior_period_avg_days_from_due,
        NULL AS recent_period_avg_days_from_due,
        NULL AS payment_trend,
        SUM(total_invoice_count) AS total_invoice_count,
        SUM(open_invoice_count) AS open_invoice_count,
        SUM(overdue_invoice_count) AS overdue_invoice_count,
        ROUND(SUM(overdue_ar_usd), 2) AS overdue_ar_usd,
        MAX(max_days_overdue) AS max_days_overdue,
        SUM(dispute_count) AS dispute_count,
        SUM(open_dispute_count) AS open_dispute_count,
        ROUND(SUM(open_dispute_amount_usd), 2) AS open_dispute_amount_usd,
        SUM(collection_flag_count) AS collection_flag_count,
        SUM(dunning_count) AS dunning_count,
        MAX(max_dunning_level) AS max_dunning_level,
        SUM(broken_promise_count) AS broken_promise_count,
        SUM(collection_escalation_count) AS collection_escalation_count,
        ROUND(SUM(written_off_amount_usd), 2) AS written_off_amount_usd
    FROM customer_risk_base
    WHERE risk_tier = 'High'
),

payment_trend_section AS (
    SELECT
        '03 - Payment trend by customer' AS analysis_section,
        customer_id,
        customer_name,
        country,
        customer_type,
        risk_tier,
        account_manager,
        credit_limit_usd,
        open_ar_balance_usd,
        credit_utilization_percent,
        credit_utilization_status,
        total_invoiced_usd,
        open_ar_usd,
        open_ar_percent_of_total,
        NULL AS high_risk_ar_usd,
        NULL AS high_risk_ar_percent,
        prior_period_avg_days_from_due,
        recent_period_avg_days_from_due,
        payment_trend,
        total_invoice_count,
        open_invoice_count,
        overdue_invoice_count,
        overdue_ar_usd,
        max_days_overdue,
        dispute_count,
        open_dispute_count,
        open_dispute_amount_usd,
        collection_flag_count,
        dunning_count,
        max_dunning_level,
        broken_promise_count,
        collection_escalation_count,
        written_off_amount_usd
    FROM customer_risk_base
),

credit_risk_summary_section AS (
    SELECT
        '04 - Customer credit risk summary' AS analysis_section,
        customer_id,
        customer_name,
        country,
        customer_type,
        risk_tier,
        account_manager,
        credit_limit_usd,
        open_ar_balance_usd,
        credit_utilization_percent,
        credit_utilization_status,
        total_invoiced_usd,
        open_ar_usd,
        open_ar_percent_of_total,
        high_risk_ar_usd,
        high_risk_ar_percent,
        prior_period_avg_days_from_due,
        recent_period_avg_days_from_due,
        payment_trend,
        total_invoice_count,
        open_invoice_count,
        overdue_invoice_count,
        overdue_ar_usd,
        max_days_overdue,
        dispute_count,
        open_dispute_count,
        open_dispute_amount_usd,
        collection_flag_count,
        dunning_count,
        max_dunning_level,
        broken_promise_count,
        collection_escalation_count,
        written_off_amount_usd
    FROM customer_risk_base
)

SELECT *
FROM credit_utilization_section

UNION ALL

SELECT *
FROM high_risk_exposure_section

UNION ALL

SELECT *
FROM payment_trend_section

UNION ALL

SELECT *
FROM credit_risk_summary_section

ORDER BY
    analysis_section,
    customer_id;