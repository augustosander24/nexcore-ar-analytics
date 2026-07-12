-- Nexcore AR Analytics — CSV Load Script
-- Uses sqlite3 CLI dot-commands (not standard SQL).
-- Run from project root:
--   sqlite3 data/database/nexcore_ar_analytics.db < sql/load/load_data.sql
-- Assumes tables already exist (run sql/schema/create_tables.sql first).
-- Header rows are skipped automatically when the target table exists.
-- CSV column order matches schema column order for all six tables.

.mode csv
.separator ","

.import data/raw/customers.csv customers
.import data/raw/exchange_rates.csv exchange_rates
.import data/raw/invoices.csv invoices
.import data/raw/payments.csv payments
.import data/raw/disputes.csv disputes
.import data/raw/collections_dunning.csv collections_dunning
