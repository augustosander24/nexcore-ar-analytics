/*

Collections Effectiveness

Purpose:
Measures how effectively Nexcore converts receivables into cash and resolves collection activity before escalation or write-off.

This file returns:
1. CEI by invoice period.
2. Collection rate by account manager.
3. Dunning resolution rate by dunning level.
4. Write-off analysis by customer.

Reporting date:
2025-06-30

Approved logic:
- Uses invoices as the base AR table.
- Uses payments to calculate collected cash.
- Uses collections_dunning to evaluate dunning resolution and write-offs.
- Uses customers to add account manager, customer, country, and risk attributes.
- Uses amount_usd and payment_amount_usd for monetary values.
- CEI = ((Beginning AR + Credit Sales - Ending AR) / (Beginning AR + Credit Sales - Current AR)) * 100.
- Current AR means open invoices not yet due as of the reporting date.
- Period CEI uses invoice-period cohorts as of the fixed reporting date.
- Beginning AR is set to 0 for each invoice-period cohort because historical AR snapshots are not stored.
- Credit Sales includes regular invoices only.
- Ending AR and Current AR use corrected true open AR balances.
- Open AR = invoice amount - amount paid - approved discount amount.
- Open AR statuses are Open, Overdue, Partial, and Dispute.
- Collection rate = Total Collected USD / Total Invoiced USD * 100.
- Dunning resolution means the customer responded without escalation to collections.
- Write-off ratio = Total Written Off USD / Total Invoiced USD * 100.
- Normalizes imported date text before collections calculations.
- Handles both YYYY-MM-DD and M/D/YYYY style date text.
- Uses decimal-safe division for percentage and FX-ratio calculations.

*/


/*
Query 01 of 04: CEI by invoice period

Purpose:
Returns the collections effectiveness index by invoice period.

Expected result:
One row per invoice period.
*/

WITH reporting AS (
    SELECT DATE('2025-06-30') AS reporting_date
),

payment_adjustments AS (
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
            WHEN i.invoice_date IS NULL OR TRIM(i.invoice_date) = '' THEN NULL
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

invoice_periods AS (
    SELECT
        ni.invoice_id,
        ni.customer_id,
        ni.invoice_date,
        ni.invoice_date_sql,
        ni.due_date,
        ni.due_date_sql,
        ni.amount,
        ni.amount_usd,
        COALESCE(ni.amount_paid, 0) AS amount_paid_local,
        COALESCE(pa.total_discount_amount, 0) AS discount_amount_local,
        ni.status,
        ni.document_type,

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
    LEFT JOIN payment_adjustments pa
        ON ni.invoice_id = pa.invoice_id
    WHERE ni.document_type = 'INV'
),

cei_by_period AS (
    SELECT
        accounting_period,
        period_sort,
        COUNT(invoice_id) AS invoice_count,
        0.00 AS beginning_ar_usd,
        ROUND(SUM(amount_usd), 2) AS credit_sales_usd,

        ROUND(
            SUM(
                CASE
                    WHEN status IN ('Open', 'Overdue', 'Partial', 'Dispute')
                     AND ROUND(open_amount_local, 2) > 0
                        THEN open_amount_usd
                    ELSE 0
                END
            ),
            2
        ) AS ending_ar_usd,

        ROUND(
            SUM(
                CASE
                    WHEN status IN ('Open', 'Overdue', 'Partial', 'Dispute')
                     AND ROUND(open_amount_local, 2) > 0
                     AND due_date_sql >= (SELECT reporting_date FROM reporting)
                        THEN open_amount_usd
                    ELSE 0
                END
            ),
            2
        ) AS current_ar_usd

    FROM invoice_periods
    GROUP BY
        accounting_period,
        period_sort
)

SELECT
    accounting_period,
    period_sort,
    invoice_count,
    beginning_ar_usd,
    credit_sales_usd,
    ending_ar_usd,
    current_ar_usd,
    ROUND(
        (
            CAST(
                beginning_ar_usd
                + credit_sales_usd
                - ending_ar_usd
                AS REAL
            )
            / NULLIF(
                CAST(
                    beginning_ar_usd
                    + credit_sales_usd
                    - current_ar_usd
                    AS REAL
                ),
                0
            )
        ) * 100,
        2
    ) AS cei_pct
FROM cei_by_period
ORDER BY
    period_sort ASC;


/*
Query 02 of 04: Collection rate by account manager

Purpose:
Returns collection rate by account manager using invoiced USD and collected payment USD.

Expected result:
One row per account manager.
*/

WITH invoice_totals AS (
    SELECT
        c.account_manager,
        COUNT(i.invoice_id) AS invoice_count,
        ROUND(SUM(i.amount_usd), 2) AS total_invoiced_usd
    FROM invoices i
    INNER JOIN customers c
        ON i.customer_id = c.customer_id
    WHERE i.document_type = 'INV'
    GROUP BY
        c.account_manager
),

payment_totals AS (
    SELECT
        c.account_manager,
        COUNT(p.payment_id) AS payment_count,
        ROUND(SUM(p.payment_amount_usd), 2) AS total_collected_usd
    FROM payments p
    INNER JOIN customers c
        ON p.customer_id = c.customer_id
    WHERE COALESCE(p.reversal_flag, 0) = 0
      AND p.payment_status <> 'Reversed'
    GROUP BY
        c.account_manager
)

SELECT
    it.account_manager,
    it.invoice_count,
    COALESCE(pt.payment_count, 0) AS payment_count,
    it.total_invoiced_usd,
    COALESCE(pt.total_collected_usd, 0) AS total_collected_usd,
    ROUND(
        (
            CAST(COALESCE(pt.total_collected_usd, 0) AS REAL)
            / NULLIF(CAST(it.total_invoiced_usd AS REAL), 0)
        ) * 100,
        2
    ) AS collection_rate_pct
FROM invoice_totals it
LEFT JOIN payment_totals pt
    ON it.account_manager = pt.account_manager
ORDER BY
    collection_rate_pct DESC;


/*
Query 03 of 04: Dunning resolution rate by dunning level

Purpose:
Returns dunning response, escalation, and resolution rates by dunning level.

Expected result:
One row per dunning level.
*/

WITH normalized_dunning AS (
    SELECT
        cd.*,

        CASE
            WHEN cd.dunning_date IS NULL OR TRIM(cd.dunning_date) = '' THEN NULL
            WHEN cd.dunning_date LIKE '____-__-__' THEN DATE(cd.dunning_date)
            ELSE DATE(
                printf(
                    '%04d-%02d-%02d',
                    CAST(
                        substr(
                            substr(cd.dunning_date, instr(cd.dunning_date, '/') + 1),
                            instr(substr(cd.dunning_date, instr(cd.dunning_date, '/') + 1), '/') + 1
                        ) AS INTEGER
                    ),
                    CAST(substr(cd.dunning_date, 1, instr(cd.dunning_date, '/') - 1) AS INTEGER),
                    CAST(
                        substr(
                            substr(cd.dunning_date, instr(cd.dunning_date, '/') + 1),
                            1,
                            instr(substr(cd.dunning_date, instr(cd.dunning_date, '/') + 1), '/') - 1
                        ) AS INTEGER
                    )
                )
            )
        END AS dunning_date_sql,

        CASE
            WHEN cd.response_date IS NULL OR TRIM(cd.response_date) = '' THEN NULL
            WHEN cd.response_date LIKE '____-__-__' THEN DATE(cd.response_date)
            ELSE DATE(
                printf(
                    '%04d-%02d-%02d',
                    CAST(
                        substr(
                            substr(cd.response_date, instr(cd.response_date, '/') + 1),
                            instr(substr(cd.response_date, instr(cd.response_date, '/') + 1), '/') + 1
                        ) AS INTEGER
                    ),
                    CAST(substr(cd.response_date, 1, instr(cd.response_date, '/') - 1) AS INTEGER),
                    CAST(
                        substr(
                            substr(cd.response_date, instr(cd.response_date, '/') + 1),
                            1,
                            instr(substr(cd.response_date, instr(cd.response_date, '/') + 1), '/') - 1
                        ) AS INTEGER
                    )
                )
            )
        END AS response_date_sql

    FROM collections_dunning cd
),

dunning_summary AS (
    SELECT
        dunning_level,
        COUNT(dunning_id) AS dunning_case_count,
        SUM(response_received) AS response_count,
        SUM(escalated_to_collections) AS escalated_case_count,
        SUM(
            CASE
                WHEN response_received = 1
                 AND escalated_to_collections = 0
                    THEN 1
                ELSE 0
            END
        ) AS resolved_without_escalation_count
    FROM normalized_dunning
    GROUP BY
        dunning_level
)

SELECT
    dunning_level,
    dunning_case_count,
    response_count,
    escalated_case_count,
    resolved_without_escalation_count,
    ROUND(
        (
            CAST(resolved_without_escalation_count AS REAL)
            / NULLIF(CAST(dunning_case_count AS REAL), 0)
        ) * 100,
        2
    ) AS dunning_resolution_rate_pct,
    ROUND(
        (
            CAST(response_count AS REAL)
            / NULLIF(CAST(dunning_case_count AS REAL), 0)
        ) * 100,
        2
    ) AS response_rate_pct,
    ROUND(
        (
            CAST(escalated_case_count AS REAL)
            / NULLIF(CAST(dunning_case_count AS REAL), 0)
        ) * 100,
        2
    ) AS escalation_rate_pct
FROM dunning_summary
ORDER BY
    dunning_level ASC;


/*
Query 04 of 04: Write-off analysis by customer

Purpose:
Returns customer-level write-off exposure and write-off ratio.

Expected result:
One row per customer.
*/

WITH invoice_totals AS (
    SELECT
        customer_id,
        COUNT(invoice_id) AS invoice_count,
        ROUND(SUM(amount_usd), 2) AS total_invoiced_usd
    FROM invoices
    WHERE document_type = 'INV'
    GROUP BY
        customer_id
),

write_offs AS (
    SELECT
        customer_id,
        invoice_id,
        dunning_id,
        write_off_flag,
        ROUND(
            CASE
                WHEN COALESCE(outstanding_amount, 0) = 0 THEN 0
                ELSE COALESCE(write_off_amount, 0)
                     * (
                         CAST(outstanding_amount_usd AS REAL)
                         / NULLIF(CAST(outstanding_amount AS REAL), 0)
                     )
            END,
            2
        ) AS write_off_amount_usd
    FROM collections_dunning
    WHERE write_off_flag = 1
)

SELECT
    c.customer_id,
    c.customer_name,
    c.country,
    c.region,
    c.currency,
    c.customer_type,
    c.risk_tier,
    c.account_manager,
    COALESCE(it.invoice_count, 0) AS invoice_count,
    COALESCE(it.total_invoiced_usd, 0) AS total_invoiced_usd,
    COUNT(w.dunning_id) AS write_off_case_count,
    ROUND(COALESCE(SUM(w.write_off_amount_usd), 0), 2) AS total_written_off_usd,
    ROUND(
        (
            CAST(COALESCE(SUM(w.write_off_amount_usd), 0) AS REAL)
            / NULLIF(CAST(COALESCE(it.total_invoiced_usd, 0) AS REAL), 0)
        ) * 100,
        2
    ) AS write_off_ratio_pct
FROM customers c
LEFT JOIN invoice_totals it
    ON c.customer_id = it.customer_id
LEFT JOIN write_offs w
    ON c.customer_id = w.customer_id
GROUP BY
    c.customer_id,
    c.customer_name,
    c.country,
    c.region,
    c.currency,
    c.customer_type,
    c.risk_tier,
    c.account_manager,
    it.invoice_count,
    it.total_invoiced_usd
ORDER BY
    write_off_ratio_pct DESC,
    total_written_off_usd DESC;