# Nexcore AR Analytics — Data Dictionary

## 1. Project Overview

Nexcore AR Analytics is an accounts receivable analytics project for Nexcore Electrical Equipment S.A., a fictional industrial electrical equipment manufacturer headquartered in Montevideo, Uruguay.

The project follows this approved stack:

```text
CSV → SQLite → SQL → Power BI Desktop via SQLite ODBC
```

The project is built from an analyst perspective. The goal is not only to identify who owes money, but to explain why AR is aging, where credit risk is concentrated, how collections are performing, and how currency exposure affects the receivables portfolio.

---

## 2. Source-of-Truth Rules

The SQL analytical query files are the source of truth for business logic.

Power BI measures are DAX translations of the approved SQL logic.

Power BI visuals are the presentation layer.

The final Power BI dashboard must be traceable back to:

1. Raw CSV files
2. SQLite database tables
3. SQL query files M01–M08
4. Validated benchmark outputs
5. Power BI measures and visuals

---

## 3. Project Files Covered by This Dictionary

```text
data/raw/
data/database/nexcore_ar_analytics.db
sql/schema/create_tables.sql
sql/load/load_data.sql
sql/queries/01_ar_aging.sql
sql/queries/02_customer_balance.sql
sql/queries/03_dso_analysis.sql
sql/queries/04_collections_effectiveness.sql
sql/queries/05_dispute_analysis.sql
sql/queries/06_payment_behavior.sql
sql/queries/07_country_currency_exposure.sql
sql/queries/08_credit_risk.sql
sql/data_quality_checks/01_row_counts.sql
sql/data_quality_checks/02_key_checks.sql
docs/data_dictionary.md
powerbi/nexcore_ar_analytics.pbix
README.md
```

---

## 4. Global Data Rules

| Rule | Definition |
|---|---|
| Reporting date | 2025-06-30 |
| Base currency | USD |
| Foreign currencies | UYU, BRL |
| Date format | YYYY-MM-DD |
| Date storage type | TEXT |
| Boolean storage type | INTEGER, where 0 = false and 1 = true |
| Monetary storage type | NUMERIC |
| ID fields | TEXT |
| DSO method | Simple DSO |
| Power BI logic | Must map back to approved SQL logic |
| Validation approach | SQL benchmarks first, Power BI validation second |

---

## 5. Currency Rules

Nexcore operates across USD, UYU, and BRL.

Fixed exchange rates are used for the project to keep the AR analytics story focused and reproducible.

| From Currency | To Currency | Fixed Exchange Rate |
|---|---:|---:|
| UYU | USD | 0.0253 |
| BRL | USD | 0.1724 |

General conversion rule:

```text
amount_usd = amount × exchange_rate
```

Important rule:

Gross `amount_usd` remains correct for total invoiced USD, credit sales USD, invoice activity, the DSO denominator, the collection-rate denominator, and the write-off ratio denominator.

Open AR exposure uses recalculated open balances, not gross invoice USD.

---

## 6. Final Open AR Business Logic

Open AR must be calculated using the corrected approved logic:

```text
open local balance = invoice amount - amount paid - approved discount amount
```

```text
open USD balance = open local balance × decimal-safe amount_usd / amount
```

Only positive open balances are included.

Open statuses:

```text
Open
Overdue
Partial
Dispute
```

Approved discount source:

```text
payments.discount_amount
```

Reversed payments are excluded where relevant.

Aging is recalculated from due date to the fixed reporting date:

```text
2025-06-30
```

---

## 7. Table Relationship Overview

```text
customers.customer_id
    → invoices.customer_id
    → payments.customer_id
    → disputes.customer_id
    → collections_dunning.customer_id

invoices.invoice_id
    → payments.invoice_id
    → disputes.invoice_id
    → collections_dunning.invoice_id
```

Main relationship logic:

| Parent Table | Child Table | Relationship |
|---|---|---|
| customers | invoices | One customer can have many invoices |
| customers | payments | One customer can have many payments |
| customers | disputes | One customer can have many disputes |
| customers | collections_dunning | One customer can have many dunning records |
| invoices | payments | One invoice can have one or more payment records |
| invoices | disputes | One invoice can have one or more dispute records |
| invoices | collections_dunning | One invoice can have one or more collection actions |

---

# 8. Table: customers

## Purpose

The `customers` table stores customer master data. It provides customer identity, geography, currency, risk tier, payment terms, account ownership, and credit limit context.

## Grain

One row per customer.

## Primary Key

```text
customer_id
```

## Fields

| Field | Type | Description |
|---|---|---|
| customer_id | TEXT | Unique customer identifier, such as CUST-001 |
| customer_name | TEXT | Customer legal or business name |
| country | TEXT | Customer country |
| region | TEXT | Geographic region |
| currency | TEXT | Customer transaction currency |
| customer_type | TEXT | Business classification such as distributor, utility, manufacturer, contractor, or government |
| credit_limit | NUMERIC | Customer credit limit expressed in USD |
| credit_limit_local | NUMERIC | Customer credit limit expressed in local currency |
| risk_tier | TEXT | Customer risk classification |
| payment_terms | INTEGER | Contractual payment terms in days |
| account_manager | TEXT | Internal account owner |
| account_status | TEXT | Customer status, such as Active or Inactive |
| customer_since | TEXT | Date customer relationship began |
| address | TEXT | Customer address |
| city | TEXT | Customer city |
| state_province | TEXT | Customer state, province, or department |
| postal_code | TEXT | Postal code |
| phone | TEXT | Customer phone number |
| contact_name | TEXT | Main customer contact |
| contact_email | TEXT | Main customer contact email |
| tax_id | TEXT | Customer tax identifier |
| dunning_level | INTEGER | Current dunning level assigned to the customer |
| last_payment_date | TEXT | Most recent payment date available for the customer |
| notes | TEXT | Optional customer notes |

## Business Use

This table supports:

1. Country analysis
2. Currency exposure analysis
3. Risk tier analysis
4. Credit limit usage
5. Account manager slicing
6. Customer segmentation
7. Power BI slicers

---

# 9. Table: exchange_rates

## Purpose

The `exchange_rates` table stores the fixed monthly exchange rates used to convert UYU and BRL values into USD.

## Grain

One row per currency per monthly period.

## Primary Key

```text
rate_id
```

## Fields

| Field | Type | Description |
|---|---|---|
| rate_id | TEXT | Unique exchange rate record ID |
| from_currency | TEXT | Original transaction currency |
| to_currency | TEXT | Target reporting currency, always USD |
| exchange_rate | NUMERIC | Fixed conversion rate from local currency to USD |
| rate_type | TEXT | Rate classification, fixed for this project |
| effective_date | TEXT | Date rate becomes effective |
| expiry_date | TEXT | Date rate expires |
| period | TEXT | Accounting period for the rate |
| source | TEXT | Rate source, internal fixed rate |
| created_by | TEXT | User or system that created the rate record |
| notes | TEXT | Optional exchange rate notes |

## Business Use

This table supports:

1. USD conversion
2. Currency exposure analysis
3. Cross-country AR comparison
4. Reproducible fixed-rate reporting

---

# 10. Table: invoices

## Purpose

The `invoices` table stores invoice-level AR activity. It is the primary fact table for invoice value, invoice status, due dates, payment timing, disputes, and aging analysis.

## Grain

One row per invoice or credit memo document.

## Primary Key

```text
invoice_id
```

## Foreign Key

```text
customer_id → customers.customer_id
```

## Fields

| Field | Type | Description |
|---|---|---|
| invoice_id | TEXT | Unique invoice identifier |
| customer_id | TEXT | Customer linked to the invoice |
| invoice_date | TEXT | Date invoice was issued |
| due_date | TEXT | Contractual due date |
| amount | NUMERIC | Gross invoice amount in transaction currency |
| currency | TEXT | Invoice currency |
| amount_usd | NUMERIC | Gross invoice amount converted to USD |
| status | TEXT | Invoice status |
| product_category | TEXT | Product group sold |
| payment_terms | INTEGER | Payment terms in days |
| payment_date | TEXT | Payment date when available |
| amount_paid | NUMERIC | Amount paid against the invoice in transaction currency |
| days_to_pay | INTEGER | Number of days between invoice date and payment date |
| days_overdue | INTEGER | Source overdue-days field |
| dispute_flag | INTEGER | 1 if invoice is disputed, otherwise 0 |
| dispute_reason | TEXT | Dispute reason code when applicable |
| collection_flag | INTEGER | 1 if invoice entered collections or dunning activity, otherwise 0 |
| document_type | TEXT | Document type, usually INV for invoice or CM for credit memo |
| po_number | TEXT | Purchase order reference |
| notes | TEXT | Optional invoice notes |

## Approved Invoice Status Values

```text
Open
Paid
Partial
Overdue
Dispute
Written Off
```

## Business Use

This table supports:

1. AR aging
2. Customer balance
3. DSO analysis
4. Total invoiced USD
5. Open AR exposure
6. Product category analysis
7. Credit risk analysis
8. Payment timing analysis

## Important Logic Notes

Gross `amount_usd` is used for:

1. Total invoiced USD
2. Credit sales USD
3. Invoice activity
4. DSO denominator
5. Collection-rate denominator
6. Write-off ratio denominator

Open AR exposure must use the corrected open AR logic, not gross invoice USD.

---

# 11. Table: payments

## Purpose

The `payments` table stores cash application activity, including applied payments, unapplied payments, partial payments, discounts, and reversals.

## Grain

One row per payment application record.

## Primary Key

```text
payment_id
```

## Foreign Keys

```text
customer_id → customers.customer_id
invoice_id → invoices.invoice_id
```

## Fields

| Field | Type | Description |
|---|---|---|
| payment_id | TEXT | Unique payment identifier |
| customer_id | TEXT | Customer linked to the payment |
| invoice_id | TEXT | Invoice linked to the payment |
| receipt_date | TEXT | Date cash was received |
| posting_date | TEXT | Date payment was posted |
| clearing_date | TEXT | Date payment cleared |
| payment_amount | NUMERIC | Total payment amount in transaction currency |
| currency | TEXT | Payment currency |
| payment_amount_usd | NUMERIC | Payment amount converted to USD |
| amount_applied | NUMERIC | Amount applied to an invoice |
| amount_unapplied | NUMERIC | Amount not applied to an invoice |
| discount_amount | NUMERIC | Approved discount amount |
| payment_method | TEXT | Payment method such as ACH, wire, check, or bank transfer |
| payment_status | TEXT | Payment status |
| payment_reference | TEXT | Customer or remittance payment reference |
| bank_reference | TEXT | Bank reference number |
| accounting_period | TEXT | Accounting period for posting |
| reversal_flag | INTEGER | 1 if payment was reversed, otherwise 0 |
| notes | TEXT | Optional payment notes |
| created_by | TEXT | User or system that created the payment record |

## Approved Payment Status Values

```text
Applied
Unapplied
Partial
Reversed
```

## Business Use

This table supports:

1. Collections effectiveness
2. Payment behavior
3. Discount analysis
4. Unapplied cash analysis
5. Short-pay analysis
6. Reversal exclusion logic
7. Open AR recalculation

## Important Logic Notes

Approved discounts come from:

```text
payments.discount_amount
```

Reversed payments must be excluded where relevant.

---

# 12. Table: disputes

## Purpose

The `disputes` table stores dispute case information, including dispute reason, dispute value, status, resolution timing, and credit memo outcome.

## Grain

One row per dispute case.

## Primary Key

```text
dispute_id
```

## Foreign Keys

```text
invoice_id → invoices.invoice_id
customer_id → customers.customer_id
```

## Fields

| Field | Type | Description |
|---|---|---|
| dispute_id | TEXT | Unique dispute case identifier |
| invoice_id | TEXT | Invoice linked to the dispute |
| customer_id | TEXT | Customer linked to the dispute |
| dispute_date | TEXT | Date dispute was opened |
| dispute_amount | NUMERIC | Disputed amount in transaction currency |
| currency | TEXT | Dispute currency |
| dispute_amount_usd | NUMERIC | Disputed amount converted to USD |
| dispute_reason | TEXT | Reason for the dispute |
| dispute_status | TEXT | Current dispute status |
| resolution_date | TEXT | Date dispute was resolved |
| resolution_type | TEXT | Resolution outcome |
| resolved_amount | NUMERIC | Amount resolved |
| credit_memo_issued | INTEGER | 1 if credit memo was issued, otherwise 0 |
| credit_memo_id | TEXT | Credit memo identifier when applicable |
| assigned_to | TEXT | Person assigned to handle the dispute |
| aging_days | INTEGER | Number of days the dispute has aged |
| notes | TEXT | Optional dispute notes |
| created_by | TEXT | User or system that created the dispute record |

## Approved Dispute Status Values

```text
Open
Resolved
Escalated
Written Off
```

## Approved Dispute Reason Values

```text
PRICE
QUANTITY
DELIVERY
DUPLICATE
QUALITY
SHORT_PAY
```

## Business Use

This table supports:

1. Open dispute exposure
2. Total dispute value
3. Dispute reason analysis
4. Dispute aging
5. Resolution performance
6. Credit memo tracking

## Important Logic Notes

M05 dispute exposure intentionally uses:

```text
disputes.dispute_amount_usd
```

This is different from recalculated open AR exposure.

---

# 13. Table: collections_dunning

## Purpose

The `collections_dunning` table stores collections and dunning activity, including contact attempts, customer promises, escalation, recovery, and write-off details.

## Grain

One row per dunning or collections action.

## Primary Key

```text
dunning_id
```

## Foreign Keys

```text
customer_id → customers.customer_id
invoice_id → invoices.invoice_id
```

## Fields

| Field | Type | Description |
|---|---|---|
| dunning_id | TEXT | Unique dunning activity identifier |
| customer_id | TEXT | Customer linked to the dunning action |
| invoice_id | TEXT | Invoice linked to the dunning action |
| dunning_level | INTEGER | Dunning severity level |
| dunning_date | TEXT | Date dunning action occurred |
| due_date | TEXT | Invoice due date |
| days_overdue | INTEGER | Number of days overdue at time of action |
| outstanding_amount | NUMERIC | Outstanding amount in transaction currency |
| currency | TEXT | Transaction currency |
| outstanding_amount_usd | NUMERIC | Outstanding amount converted to USD |
| contact_method | TEXT | Contact method used |
| contact_name | TEXT | Contact person reached |
| response_received | INTEGER | 1 if customer responded, otherwise 0 |
| response_date | TEXT | Date customer responded |
| customer_commitment | TEXT | Customer response or commitment |
| promised_payment_date | TEXT | Date customer promised to pay |
| promised_amount | NUMERIC | Amount customer promised to pay |
| promise_kept | INTEGER | 1 if customer kept promise, otherwise 0 |
| escalated_to_collections | INTEGER | 1 if escalated, otherwise 0 |
| collections_agency | TEXT | External collections agency, if used |
| collections_date | TEXT | Date transferred to collections |
| recovery_amount | NUMERIC | Amount recovered through collections |
| write_off_flag | INTEGER | 1 if written off, otherwise 0 |
| write_off_date | TEXT | Date amount was written off |
| write_off_amount | NUMERIC | Written-off amount |
| assigned_to | TEXT | Person assigned to collections activity |
| notes | TEXT | Optional collections notes |
| created_by | TEXT | User or system that created the dunning record |

## Business Use

This table supports:

1. Collections effectiveness
2. Dunning level analysis
3. Promise-to-pay tracking
4. Escalation analysis
5. Recovery tracking
6. Write-off analysis

---

# 14. SQL Analytical Modules

## M01 — AR Aging

File:

```text
sql/queries/01_ar_aging.sql
```

Purpose:

Analyzes open accounts receivable by aging bucket using recalculated due-date aging to the fixed reporting date.

Core logic:

```text
open local balance = invoice amount - amount paid - approved discount amount
open USD balance = open local balance × decimal-safe amount_usd / amount
```

Includes only positive open balances.

Validated benchmark anchors:

| Metric | Value |
|---|---:|
| Open AR USD | 121,976.30 |
| Current AR USD | 15,072.31 |
| Overdue AR USD | 106,903.99 |
| 90+ AR USD | 14,534.88 |

---

## M02 — Customer Balance

File:

```text
sql/queries/02_customer_balance.sql
```

Purpose:

Calculates customer-level open AR balances and identifies which customers drive receivables exposure.

Core logic:

Uses corrected open AR logic and joins invoices to customers.

Business use:

1. Customer exposure ranking
2. Account manager review
3. Risk-tier analysis
4. Credit limit monitoring

---

## M03 — DSO Analysis

File:

```text
sql/queries/03_dso_analysis.sql
```

Purpose:

Calculates simple DSO using approved SQL logic.

Formula:

```text
DSO = (Total Open AR USD / Total Invoiced USD) × 365
```

Validated benchmark anchors:

| Metric | Value |
|---|---:|
| M03 Total Invoiced USD | 2,523,766.05 |
| DSO | 17.64 |

Important note:

M03 has its own validated total invoiced USD benchmark. This value is intentionally kept as the M03 reference.

---

## M04 — Collections Effectiveness

File:

```text
sql/queries/04_collections_effectiveness.sql
```

Purpose:

Measures collections performance, CEI, collection rate, and written-off AR.

Validated benchmark anchors:

| Metric | Value |
|---|---:|
| Total Invoiced USD | 2,524,455.23 |
| CEI | 95.74% |
| Collection Rate | 94.53% |
| Total Written Off USD | 2,756.40 |

Important note:

Gross `amount_usd` remains valid for collection-rate denominator and write-off ratio denominator.

---

## M05 — Dispute Analysis

File:

```text
sql/queries/05_dispute_analysis.sql
```

Purpose:

Analyzes dispute exposure, dispute value, dispute reasons, dispute aging, and resolution outcomes.

Validated benchmark anchors:

| Metric | Value |
|---|---:|
| Open Dispute AR USD | 40,558.66 |
| Total Dispute Value USD | 50,029.26 |

Important note:

M05 dispute exposure intentionally uses:

```text
disputes.dispute_amount_usd
```

It does not use recalculated open AR exposure.

---

## M06 — Payment Behavior

File:

```text
sql/queries/06_payment_behavior.sql
```

Purpose:

Analyzes payment behavior using actual payment records, payment timing, short payments, unapplied cash, discounts, and source-defined days-to-pay values where appropriate.

Important note:

M06 intentionally uses payment behavior fields and actual payment amounts.

---

## M07 — Country and Currency Exposure

File:

```text
sql/queries/07_country_currency_exposure.sql
```

Purpose:

Analyzes AR exposure by country and currency, including foreign currency exposure.

Validated benchmark anchors:

| Metric | Value |
|---|---:|
| Total Invoiced USD | 2,524,455.23 |
| Foreign Currency AR USD | 54,478.91 |
| Foreign Currency AR % | 44.66% |

---

## M08 — Credit Risk

File:

```text
sql/queries/08_credit_risk.sql
```

Purpose:

Analyzes customer credit risk using risk tier, credit exposure, credit limit utilization, high-risk AR, and write-off behavior.

Validated benchmark anchors:

| Metric | Value |
|---|---:|
| Total Invoiced USD | 2,524,455.23 |
| High-Risk AR USD | 82,018.53 |
| High-Risk AR % | 67.24% |
| Written Off Amount USD for M08 | 1,933.49 |

---

# 15. Final Validated Benchmark Summary

These values are the final benchmark anchors used to validate Power BI against SQL.

| Metric | Final Validated Value |
|---|---:|
| Open AR USD | 121,976.30 |
| Current AR USD | 15,072.31 |
| Overdue AR USD | 106,903.99 |
| 90+ AR USD | 14,534.88 |
| Total Invoiced USD for M04/M07/M08 | 2,524,455.23 |
| M03 Total Invoiced USD | 2,523,766.05 |
| DSO | 17.64 |
| CEI | 95.74% |
| Collection Rate | 94.53% |
| Open Dispute AR USD | 40,558.66 |
| Total Dispute Value USD | 50,029.26 |
| Foreign Currency AR USD | 54,478.91 |
| Foreign Currency AR % | 44.66% |
| High-Risk AR USD | 82,018.53 |
| High-Risk AR % | 67.24% |
| Written Off Amount USD for M08 | 1,933.49 |
| M04 Total Written Off USD | 2,756.40 |

---

# 16. Data Quality Checks

Only data-quality checks remain in the final SQL validation folder.

The old SQL business-validation folder was removed because it was stale.

Current data-quality check files:

```text
sql/data_quality_checks/01_row_counts.sql
sql/data_quality_checks/02_key_checks.sql
```

## 01_row_counts.sql

Purpose:

Confirms that each core table contains the expected number of records after loading the CSV files into SQLite.

Tables checked:

```text
customers
exchange_rates
invoices
payments
disputes
collections_dunning
```

## 02_key_checks.sql

Purpose:

Checks for key integrity issues such as duplicate IDs and orphaned references.

Core checks include:

1. Duplicate customer IDs
2. Duplicate exchange rate IDs
3. Duplicate invoice IDs
4. Duplicate payment IDs
5. Duplicate dispute IDs
6. Duplicate dunning IDs
7. Invoice customer IDs missing from customers
8. Payment customer IDs missing from customers
9. Payment invoice IDs missing from invoices
10. Dispute customer IDs missing from customers
11. Dispute invoice IDs missing from invoices
12. Dunning customer IDs missing from customers
13. Dunning invoice IDs missing from invoices

Expected result:

```text
All issue_count values should equal 0.
```

---

# 17. Power BI Documentation Notes

Power BI connects to:

```text
data/database/nexcore_ar_analytics.db
```

Power BI file:

```text
powerbi/nexcore_ar_analytics.pbix
```

Power BI should use the approved SQL-backed business logic.

Dashboard design happens only after validation is complete.

Helper columns, validation visuals, and temporary fields can exist during validation, but final dashboard pages should hide unnecessary helper fields from report view when appropriate.

---

# 18. Known Intentional Differences

Some validated metrics use different source logic by design.

| Area | Intentional Logic |
|---|---|
| Open AR aging | Recalculated open balance using invoice amount, amount paid, discounts, and safe USD conversion |
| Gross invoiced USD | Uses invoice `amount_usd` |
| M03 DSO denominator | Uses validated M03 total invoiced USD |
| M04/M07/M08 total invoiced USD | Uses validated gross invoice benchmark |
| M05 dispute exposure | Uses `disputes.dispute_amount_usd` |
| M06 payment behavior | Uses payment behavior fields and actual payment amounts |
| Write-offs | M04 and M08 have separate validated write-off anchors |

These differences are intentional and should not be treated as errors.

---

# 19. Common Failure Points

## Problem: Power BI total does not match SQL

Likely causes:

1. Wrong filter context
2. Missing relationship
3. Using gross invoice amount instead of recalculated open AR
4. Including reversed payments
5. Including paid or written-off invoices in open AR
6. Using dynamic TODAY() instead of fixed reporting date

Fix:

Validate against the matching SQL module and benchmark anchor before changing dashboard visuals.

---

## Problem: Aging buckets change over time

Cause:

A dynamic date was used.

Fix:

Use fixed reporting date:

```text
2025-06-30
```

---

## Problem: Open AR is too high

Likely causes:

1. Paid invoices are included
2. Approved discounts are not subtracted
3. Reversed payments are included
4. Gross invoice amount is used instead of open balance

Fix:

Use corrected open AR logic:

```text
open local balance = invoice amount - amount paid - approved discount amount
```

---

## Problem: Dispute exposure does not match open AR

Cause:

Dispute exposure and open AR exposure use different approved source logic.

Fix:

For M05, use:

```text
disputes.dispute_amount_usd
```

Do not replace it with recalculated open AR.

---

# 20. Final Documentation Status

This data dictionary documents:

1. The final SQLite table structure
2. Field-level definitions
3. Core business rules
4. Approved AR logic
5. SQL module purpose
6. Final validation anchors
7. Data-quality check scope
8. Power BI traceability requirements

This file should be updated only when an approved schema, business rule, validation benchmark, or project file path changes.