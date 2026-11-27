-- 05_audit_trail.sql
-- An audit trail of every change to a product's stock, however it is made:
-- through place_order, a restock, a correction or a direct UPDATE.
-- inventory_log stays the business record (why stock moved); stock_audit is
-- the safety net (that it moved, by whom, when). A stock change in
-- stock_audit with no matching movement in inventory_log is one an auditor
-- should ask about.
-- Run after M03_Resources/load.sql. Safe to run again.
-- Reasoning: docs/decisions/ADR-005-audit-trail.md


-- The audit table. No foreign key to products: the trail must outlive a
-- deleted product, including the race test's fixtures.

CREATE TABLE IF NOT EXISTS stock_audit (
    audit_id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    product_id       integer NOT NULL,
    action           text NOT NULL
                     CHECK (action IN ('INSERT', 'UPDATE', 'DELETE')),
    old_quantity     integer,            -- null for INSERT
    new_quantity     integer,            -- null for DELETE
    change           integer NOT NULL,   -- new - old; a null side counts as 0
    changed_by       text NOT NULL,      -- database login, not the person
    changed_at       timestamp NOT NULL, -- now(): same time as the order and
                                         -- its inventory_log row
    transaction_id   bigint NOT NULL,    -- txid_current(): groups the audit rows
                                         -- made in one transaction
    application_name text
);

-- Writes one audit row for each product inserted or deleted, and for each
-- update that changes stock_quantity.

CREATE OR REPLACE FUNCTION log_stock_change()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'UPDATE'
       AND OLD.stock_quantity IS NOT DISTINCT FROM NEW.stock_quantity THEN
        RETURN NULL;
    END IF;

    INSERT INTO stock_audit (product_id, action, old_quantity, new_quantity,
                             change, changed_by, changed_at, transaction_id,
                             application_name)
    VALUES (CASE WHEN TG_OP = 'DELETE' THEN OLD.product_id
                 ELSE NEW.product_id END,
            TG_OP,
            CASE WHEN TG_OP = 'INSERT' THEN NULL ELSE OLD.stock_quantity END,
            CASE WHEN TG_OP = 'DELETE' THEN NULL ELSE NEW.stock_quantity END,
            coalesce(CASE WHEN TG_OP = 'DELETE' THEN NULL
                          ELSE NEW.stock_quantity END, 0)
              - coalesce(CASE WHEN TG_OP = 'INSERT' THEN NULL
                              ELSE OLD.stock_quantity END, 0),
            current_user,
            now(),
            txid_current(),
            current_setting('application_name', true));

    RETURN NULL;
END;
$$;

-- UPDATE OF stock_quantity: updates that don't touch stock, such as a price
-- change, never fire the trigger.
DROP TRIGGER IF EXISTS products_stock_audit ON products;
CREATE TRIGGER products_stock_audit
    AFTER INSERT OR UPDATE OF stock_quantity OR DELETE ON products
    FOR EACH ROW
    EXECUTE FUNCTION log_stock_change();


-- Append-only: audit rows can't be edited, deleted or truncated through
-- normal statements. A superuser can still disable or drop these triggers.

CREATE OR REPLACE FUNCTION reject_audit_change()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION 'stock_audit is append-only: % is not allowed', TG_OP;
END;
$$;

DROP TRIGGER IF EXISTS stock_audit_append_only ON stock_audit;
CREATE TRIGGER stock_audit_append_only
    BEFORE UPDATE OR DELETE ON stock_audit
    FOR EACH ROW
    EXECUTE FUNCTION reject_audit_change();

DROP TRIGGER IF EXISTS stock_audit_no_truncate ON stock_audit;
CREATE TRIGGER stock_audit_no_truncate
    BEFORE TRUNCATE ON stock_audit
    FOR EACH STATEMENT
    EXECUTE FUNCTION reject_audit_change();