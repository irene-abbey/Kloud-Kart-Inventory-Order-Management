# Kloud Kart: inventory and order management

AmaliTech DE-03 lab. Kloud Kart oversells during busy periods, its Monday report takes about 40 minutes, and it has no low-stock view or audit trail. This repository diagnoses the data, stops overselling, and builds the report, the rollup and the audit trail in PostgreSQL, on the one existing server.

## What's here

| Path | What it is |
|---|---|
| `M03_Resources/` | The bundle as supplied: `schema.sql`, `load.sql`, `race_test.py`. The CSVs in `M03_Resources/data/` are not in the repository; copy them in from the bundle |
| `sql/check_setup.sql` | Confirms the server version, `max_connections` and the six row counts |
| `sql/integrity_checks.sql` | The data checks: one row per check |
| `sql/explore_diagnosis.sql` | The queries behind the costs in the diagnosis |
| `sql/01_schema_changes.sql` | Ids from sequences; no negative stock |
| `sql/02_place_order.sql` | `place_order`: sells one product without overselling, and records each buyer turned away in `missed_sales` |
| `sql/03_monday_report.sql` | The Monday report views, the status mapping table and the report date |
| `sql/04_low_stock_rollup.sql` | The low-stock rollup through the category tree |
| `sql/05_audit_trail.sql` | The stock audit table and its triggers |
| `sql/06_flash_sale_planning.sql` | How long each product's stock will last, and the sales it missed |
| `sql/tests.sql` | Tests for 01 to 06, each with its expected result |
| `docs/data-diagnosis.md` | The findings, ranked by cost |
| `docs/decisions/` | ADR-001 to ADR-005, listed below |
| `docs/measurement-report.md` | Timings before and after, and the race test runs |
| `docs/improvement.md` | The implemented improvement: missed sales and days of stock left |
| `docs/questions.md` | Questions for Nana, and the assumptions used meanwhile |
| `docs/client-memo.md` | The one-page memo to Nana |

## Decisions

| ADR | Decision |
|---|---|
| [ADR-001](docs/decisions/ADR-001-overselling.md) | Stop overselling with one conditional update |
| [ADR-002](docs/decisions/ADR-002-negative-stock.md) | Reset negative stock to zero and forbid it |
| [ADR-003](docs/decisions/ADR-003-monday-report.md) | The Monday report as views over a status map and a report date |
| [ADR-004](docs/decisions/ADR-004-low-stock-rollup.md) | The low-stock rollup as a recursive view |
| [ADR-005](docs/decisions/ADR-005-audit-trail.md) | A trigger-filled, append-only stock audit table |

## Requirements

- Docker, with the `postgres:18` image
- Python 3 with `psycopg2-binary`, for `race_test.py`
- `max_connections` of at least 500: the race test opens 400 connections at once

## Run it from a fresh load

From the repository folder, with the CSVs copied into `M03_Resources/data/`:

**1. Start PostgreSQL** with the repository mounted at `/lab`:

    docker run --name kloudkart -e POSTGRES_PASSWORD=<password> -p 5432:5432 -v "${PWD}:/lab" -d postgres:18 -c max_connections=500

On later days, `docker start kloudkart`.

**2. Create the database and load the bundle:**

    docker exec kloudkart psql -U postgres -c "CREATE DATABASE kloudkart_lab;"
    docker exec -w /lab/M03_Resources -i kloudkart psql -U postgres -d kloudkart_lab -f schema.sql
    docker exec -w /lab/M03_Resources -i kloudkart psql -U postgres -d kloudkart_lab -f load.sql

**3. Check the load, then run the diagnosis** (optional; its figures are from this point, before any changes):

    docker exec -w /lab -i kloudkart psql -U postgres -d kloudkart_lab -f sql/check_setup.sql
    docker exec -w /lab -i kloudkart psql -U postgres -d kloudkart_lab -f sql/integrity_checks.sql

**4. Apply the changes, in number order:**

    docker exec -w /lab -i kloudkart psql -U postgres -d kloudkart_lab -f sql/01_schema_changes.sql
    docker exec -w /lab -i kloudkart psql -U postgres -d kloudkart_lab -f sql/02_place_order.sql
    docker exec -w /lab -i kloudkart psql -U postgres -d kloudkart_lab -f sql/03_monday_report.sql
    docker exec -w /lab -i kloudkart psql -U postgres -d kloudkart_lab -f sql/04_low_stock_rollup.sql
    docker exec -w /lab -i kloudkart psql -U postgres -d kloudkart_lab -f sql/05_audit_trail.sql
    docker exec -w /lab -i kloudkart psql -U postgres -d kloudkart_lab -f sql/06_flash_sale_planning.sql

Each file is safe to run again.

**5. Run the tests**, in a terminal, not a GUI that wraps the file in one transaction (test B5 is meant to fail, and would abort the rest):

    docker exec -w /lab -i kloudkart psql -U postgres -d kloudkart_lab -a -f sql/tests.sql

Compare each result with the Expected line above it.

**6. Run the race test.** `race_test.py` reads the connection from `DATABASE_URL`. Set it in the terminal only, never in a file:

    $env:DATABASE_URL = "postgresql://postgres:<password>@localhost:5432/kloudkart_lab"   # PowerShell
    export DATABASE_URL="postgresql://postgres:<password>@localhost:5432/kloudkart_lab"   # bash
    python M03_Resources/race_test.py

If it fails with password authentication failed, check whether another PostgreSQL on the machine is also using port 5432 (`netstat -ano | findstr :5432` on Windows). If one is, it answers on localhost first; map the container to a different port, such as `-p 5433:5432`, and use that port in `DATABASE_URL`.

## Using it

    SELECT * FROM monday_top_100 ORDER BY spend_rank;
    SELECT * FROM monday_monthly_spend WHERE customer_id = <id> ORDER BY month;
    SELECT * FROM low_stock_by_category ORDER BY out_of_stock_products DESC, low_stock_products DESC;
    SELECT * FROM stock_audit ORDER BY audit_id DESC LIMIT 20;
    SELECT * FROM flash_sale_planning LIMIT 20;

Change the report date or the low-stock threshold without editing any code:

    UPDATE report_period SET report_date = '2026-11-30';
    UPDATE low_stock_setting SET threshold = 10;

## Maintenance

What Nana's team needs to know after handover:

| When | Do this |
|---|---|
| Each Monday | `UPDATE report_period SET report_date = '<the Monday>';` then query the report views |
| A new status spelling appears | Add a row to `order_status_map` in `sql/03`, rerun the file, then check test D1 returns 0 rows |
| Nana changes what low stock means | `UPDATE low_stock_setting SET threshold = <n>;` |
| Categories are added or moved | Nothing: the rollup walks any depth. Check `in_category_loop` for new loops |
| Any new code changes stock | Use one conditional `UPDATE ... WHERE stock_quantity >= <qty>`, as `place_order` does, never read-then-write (ADR-001). The CHECK constraint rejects anything that would go below zero |
| After a bulk load or large change | `ANALYZE` the changed tables, so the planner's estimates stay right (`docs/measurement-report.md`) |
| After any change to `sql/` | Run `sql/tests.sql`; after a change to `place_order`, also `race_test.py` |
| `stock_audit` grows large | It is append-only by design. Archiving needs an administrator to disable its triggers on purpose, then re-enable them |
| After each race-test run | It leaves 383 `missed_sales` rows for its deleted test products. The planning view ignores them; count them with the query in `docs/improvement.md` |
