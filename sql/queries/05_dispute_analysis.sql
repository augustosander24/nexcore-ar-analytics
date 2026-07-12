/*

Dispute Analysis

Purpose:
Analyzes disputed AR to identify how much receivable value is tied up in disputes, what causes disputes, how quickly they are resolved, and which customers drive the most dispute exposure.

This file returns:
1. Total AR in open dispute.
2. Dispute reasons by frequency and value.
3. Average days to resolve by dispute reason.
4. Resolution outcome distribution.
5. Disputes by customer.

Reporting date:
2025-06-30

Approved logic:
- Uses disputes as the base table.
- Uses customers to add customer, country, risk, and account manager attributes.
- Uses dispute_amount_usd for all monetary values.
- Open dispute AR = SUM(dispute_amount_usd) where dispute_status = 'Open'.
- Dispute reason analysis groups by dispute_reason.
- Resolution time uses resolved disputes only.
- Resolution outcome distribution groups by resolution_type.
- Customer dispute analysis orders by total disputed value descending.
- Normalizes imported dispute date text before resolution-time calculations.
- Handles both YYYY-MM-DD and M/D/YYYY style date text.
- Uses decimal-safe division for percentage calculations.

*/


/*
Query 01 of 05: Total AR in open dispute

Purpose:
Returns total disputed AR value that remains open as of the reporting date.

Expected result:
One row.
*/

SELECT
    COUNT(dispute_id) AS open_dispute_count,
    ROUND(SUM(dispute_amount_usd), 2) AS open_dispute_ar_usd
FROM disputes
WHERE dispute_status = 'Open';


/*
Query 02 of 05: Dispute reasons by frequency and value

Purpose:
Returns dispute count and disputed value by reason to identify the root causes driving dispute exposure.

Expected result:
One row per dispute reason.
*/

WITH total_disputed_value AS (
    SELECT
        SUM(dispute_amount_usd) AS total_disputed_value_usd
    FROM disputes
)

SELECT
    dispute_reason,
    COUNT(dispute_id) AS dispute_count,
    ROUND(SUM(dispute_amount_usd), 2) AS total_dispute_value_usd,
    ROUND(AVG(dispute_amount_usd), 2) AS avg_dispute_value_usd,
    ROUND(
        (
            CAST(SUM(dispute_amount_usd) AS REAL)
            / NULLIF(CAST((SELECT total_disputed_value_usd FROM total_disputed_value) AS REAL), 0)
        ) * 100,
        2
    ) AS pct_of_total_disputed_value
FROM disputes
GROUP BY
    dispute_reason
ORDER BY
    total_dispute_value_usd DESC;


/*
Query 03 of 05: Average days to resolve by dispute reason

Purpose:
Returns average resolution time by dispute reason using resolved disputes only.

Expected result:
One row per dispute reason with resolved disputes.
*/

WITH normalized_disputes AS (
    SELECT
        d.*,

        CASE
            WHEN d.dispute_date IS NULL OR TRIM(d.dispute_date) = '' THEN NULL
            WHEN d.dispute_date LIKE '____-__-__' THEN DATE(d.dispute_date)
            ELSE DATE(
                printf(
                    '%04d-%02d-%02d',
                    CAST(
                        substr(
                            substr(d.dispute_date, instr(d.dispute_date, '/') + 1),
                            instr(substr(d.dispute_date, instr(d.dispute_date, '/') + 1), '/') + 1
                        ) AS INTEGER
                    ),
                    CAST(substr(d.dispute_date, 1, instr(d.dispute_date, '/') - 1) AS INTEGER),
                    CAST(
                        substr(
                            substr(d.dispute_date, instr(d.dispute_date, '/') + 1),
                            1,
                            instr(substr(d.dispute_date, instr(d.dispute_date, '/') + 1), '/') - 1
                        ) AS INTEGER
                    )
                )
            )
        END AS dispute_date_sql,

        CASE
            WHEN d.resolution_date IS NULL OR TRIM(d.resolution_date) = '' THEN NULL
            WHEN d.resolution_date LIKE '____-__-__' THEN DATE(d.resolution_date)
            ELSE DATE(
                printf(
                    '%04d-%02d-%02d',
                    CAST(
                        substr(
                            substr(d.resolution_date, instr(d.resolution_date, '/') + 1),
                            instr(substr(d.resolution_date, instr(d.resolution_date, '/') + 1), '/') + 1
                        ) AS INTEGER
                    ),
                    CAST(substr(d.resolution_date, 1, instr(d.resolution_date, '/') - 1) AS INTEGER),
                    CAST(
                        substr(
                            substr(d.resolution_date, instr(d.resolution_date, '/') + 1),
                            1,
                            instr(substr(d.resolution_date, instr(d.resolution_date, '/') + 1), '/') - 1
                        ) AS INTEGER
                    )
                )
            )
        END AS resolution_date_sql

    FROM disputes d
),

resolved_disputes AS (
    SELECT
        dispute_id,
        dispute_reason,
        dispute_amount_usd,
        dispute_date_sql,
        resolution_date_sql,
        CAST(
            JULIANDAY(resolution_date_sql) - JULIANDAY(dispute_date_sql)
            AS INTEGER
        ) AS days_to_resolve
    FROM normalized_disputes
    WHERE dispute_status = 'Resolved'
      AND resolution_date_sql IS NOT NULL
      AND dispute_date_sql IS NOT NULL
)

SELECT
    dispute_reason,
    COUNT(dispute_id) AS resolved_dispute_count,
    ROUND(SUM(dispute_amount_usd), 2) AS resolved_dispute_value_usd,
    ROUND(AVG(days_to_resolve), 2) AS avg_days_to_resolve,
    MIN(days_to_resolve) AS min_days_to_resolve,
    MAX(days_to_resolve) AS max_days_to_resolve
FROM resolved_disputes
GROUP BY
    dispute_reason
ORDER BY
    avg_days_to_resolve DESC;


/*
Query 04 of 05: Resolution outcome distribution

Purpose:
Returns dispute count and disputed value by resolution outcome.

Expected result:
One row per resolution type.
*/

WITH total_resolved_value AS (
    SELECT
        SUM(dispute_amount_usd) AS total_resolved_dispute_value_usd
    FROM disputes
    WHERE dispute_status = 'Resolved'
      AND resolution_type IS NOT NULL
      AND TRIM(resolution_type) <> ''
)

SELECT
    resolution_type,
    COUNT(dispute_id) AS resolved_dispute_count,
    ROUND(SUM(dispute_amount_usd), 2) AS resolved_dispute_value_usd,
    ROUND(
        (
            CAST(SUM(dispute_amount_usd) AS REAL)
            / NULLIF(CAST((SELECT total_resolved_dispute_value_usd FROM total_resolved_value) AS REAL), 0)
        ) * 100,
        2
    ) AS pct_of_resolved_dispute_value,
    SUM(COALESCE(credit_memo_issued, 0)) AS credit_memo_count
FROM disputes
WHERE dispute_status = 'Resolved'
  AND resolution_type IS NOT NULL
  AND TRIM(resolution_type) <> ''
GROUP BY
    resolution_type
ORDER BY
    resolved_dispute_value_usd DESC;


/*
Query 05 of 05: Disputes by customer

Purpose:
Returns total dispute count and disputed value by customer to identify accounts driving dispute exposure.

Expected result:
One row per customer with dispute activity.
*/

WITH customer_disputes AS (
    SELECT
        d.customer_id,
        COUNT(d.dispute_id) AS dispute_count,
        ROUND(SUM(d.dispute_amount_usd), 2) AS total_dispute_value_usd,
        ROUND(
            SUM(
                CASE
                    WHEN d.dispute_status = 'Open'
                        THEN d.dispute_amount_usd
                    ELSE 0
                END
            ),
            2
        ) AS open_dispute_value_usd,
        SUM(
            CASE
                WHEN d.dispute_status = 'Open' THEN 1
                ELSE 0
            END
        ) AS open_dispute_count,
        SUM(
            CASE
                WHEN d.dispute_status = 'Resolved' THEN 1
                ELSE 0
            END
        ) AS resolved_dispute_count,
        SUM(
            CASE
                WHEN d.dispute_status = 'Escalated' THEN 1
                ELSE 0
            END
        ) AS escalated_dispute_count
    FROM disputes d
    GROUP BY
        d.customer_id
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
    cd.dispute_count,
    cd.open_dispute_count,
    cd.resolved_dispute_count,
    cd.escalated_dispute_count,
    cd.total_dispute_value_usd,
    cd.open_dispute_value_usd,
    ROUND(
        (
            CAST(cd.open_dispute_value_usd AS REAL)
            / NULLIF(CAST(cd.total_dispute_value_usd AS REAL), 0)
        ) * 100,
        2
    ) AS pct_dispute_value_open
FROM customer_disputes cd
INNER JOIN customers c
    ON cd.customer_id = c.customer_id
ORDER BY
    cd.total_dispute_value_usd DESC;