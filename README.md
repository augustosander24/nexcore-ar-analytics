# Nexcore AR Analytics

**[Leer en español »](README.es.md)**

An end-to-end accounts receivable analytics project — from raw CSVs to a validated Power BI dashboard — built to demonstrate how an analyst turns transactional data into a decision-ready story for management.

Fictional company: **Nexcore Electrical Equipment S.A.**, an industrial electrical equipment manufacturer. Built by **Max (Augusto Sander)** as a portfolio project for Analista Contable and data analyst roles in Montevideo, Uruguay.

---

## Why this project exists

Most AR "dashboards" stop at KPI cards: open balance, DSO, collection rate. This project goes a step further — every number on every page traces back to SQL logic that was validated against the source data before a single visual was built, and the final output is a written analysis, not just a report. The goal was to work the way an AR analyst actually would: pull the data, build the logic, validate it, then explain to management what it means and what to do about it.

## The business story

As of the fixed reporting date (2025-06-30), Nexcore's headline AR metrics look healthy — a 95.74% Collection Effectiveness Index, a 94.53% collection rate, and a DSO of 17.64 days against 44-day average terms. But that headline masks a concentration problem: only 7 of Nexcore's 20 customers carry any open balance, and just 4 of them — Blackwell & Reed Electric, Neves Industrial, Electrotek Distribuidora, and Torres Construcciones — account for roughly 80% of both open and overdue AR. Three of those four are already at 95%+ of their credit limit. Pricing and delivery disputes drive over half of all disputed value, the collections process shows a clear breakdown (dunning resolution collapses from 87.5% to 0% once a case escalates to its third level), and 100% of the company's foreign-currency exposure sits with the same handful of accounts. The dashboard's Executive Insight page walks through this in full, with page references back to where each claim can be verified.

## Pipeline

```
CSV → SQLite → SQL → Power BI Desktop
```

- **CSV** — 6 raw source files (customers, invoices, payments, disputes, collections/dunning, exchange rates), never modified after import.
- **SQLite** — a relational database built from the CSVs via a documented schema and load script.
- **SQL** — 8 analytical modules covering AR aging, customer balance, DSO, collections effectiveness, disputes, payment behavior, currency exposure, and credit risk. These SQL files are the single source of truth for every business rule in the project.
- **Power BI Desktop** — DAX measures are direct translations of the approved SQL logic, never the reverse. Every dashboard number was validated against its SQL benchmark before being considered final.

No Python, automation, or APIs anywhere in the production pipeline — Python was used only for verification and testing, never for business logic.

## Dashboard pages

### 1. Executive AR Overview
![Executive AR Overview](screenshots/executive_ar_overview.jpg)
The summary view: total open and overdue AR, DSO, CEI, high-risk and foreign-currency exposure percentages, an aging bucket breakdown, top customers by open AR, and the full written Executive Insight with page-referenced findings and recommendations.

### 2. AR Aging & Customer Exposure
![AR Aging & Customer Exposure](screenshots/ar_aging_&_customer_exposure.jpg)
A drillable view of the aging book — filterable by country, risk tier, and account manager — with a full customer-level table showing balance, overdue amount, disputed amount, and days overdue per account.

### 3. Collections & Payment Performance
![Collections & Payment Performance](screenshots/collections_&_payment_performance.jpg)
Collections effectiveness, collection rate by account manager, and a dunning resolution table by escalation level — this is where the collections process breakdown (0% resolution at level 3) shows up directly in the data.

### 4. Disputes & Credit Risk
![Disputes & Credit Risk](screenshots/disputes_&_credit_risk.jpg)
Open and total dispute value by reason, high-risk AR by customer, and a credit utilization table showing exactly which accounts are approaching or at their credit limit.

### 5. Country & Currency Exposure
![Country & Currency Exposure](screenshots/country_&_currency_exposure.jpg)
Open AR and DSO broken out by country and currency, isolating exactly how much of the receivables book is exposed to BRL and UYU movement.

### 6. Validation / Reconciliation
![Validation / Reconciliation](screenshots/validation_reconciliation.jpg)
A direct side-by-side of every headline KPI against its SQL benchmark. This page exists so the dashboard's credibility isn't a claim — it's checkable, on the same page as the numbers themselves.

## Key metrics (validated against live SQL benchmarks)

| KPI | Value |
|---|---:|
| Open AR USD | $121,976.30 |
| Current AR USD | $15,072.31 |
| Overdue AR USD | $106,903.99 |
| 90+ Days AR USD | $14,534.88 |
| Total Invoiced USD | $2,524,455.23 |
| DSO | 17.64 days |
| CEI | 95.74% |
| Collection Rate | 94.53% |
| Open Dispute AR USD | $40,558.66 |
| Total Dispute Value USD | $50,029.26 |
| High-Risk AR USD / % | $82,018.53 / 67.24% |
| Foreign Currency AR USD / % | $54,478.91 / 44.66% |

## Reproducibility

This isn't just claimed — it was stress-tested. The SQLite database was rebuilt from scratch using only the schema script, the load script, and the 6 raw CSVs, then diffed against the live database: every table matched, all 8 SQL modules reproduced every benchmark above exactly, and a sample of the DAX measures behind the dashboard (DSO, CEI, and others) were confirmed to be pure formulas with zero hardcoded values. Swap in any AR dataset with the same schema, update the one reporting-date parameter, and the entire framework — SQL, DAX, and dashboard — rebuilds with new numbers.

## Tools to reproduce this project

- **SQLite3** (CLI or any SQLite-compatible client) — builds the database from `sql/schema/create_tables.sql` and loads the 6 CSVs via `sql/load/load_data.sql`.
- **SQLite ODBC Driver** — required for Power BI Desktop to connect to the `.db` file.
- **Power BI Desktop** — opens `powerbi/nexcore_ar_analytics.pbix` and refreshes against the rebuilt database.
- **Git** — clones the repository.
- **Python 3.x** (optional) — used only for verification and testing during development, never for production logic; not required to reproduce the dashboard itself.

## Repository structure

```
nexcore-ar-analytics/
├── data/
│   ├── raw/                        # 6 source CSVs
│   └── database/
│       └── nexcore_ar_analytics.db # SQLite database
├── sql/
│   ├── schema/create_tables.sql
│   ├── load/load_data.sql
│   ├── queries/                    # 8 analytical modules — source of truth
│   └── data_quality_checks/
├── docs/
│   └── data_dictionary.md
├── screenshots/                    # Dashboard page images used above
├── powerbi/
│   └── nexcore_ar_analytics.pbix
├── README.md                       # This file
└── README.es.md                    # Spanish version
```
