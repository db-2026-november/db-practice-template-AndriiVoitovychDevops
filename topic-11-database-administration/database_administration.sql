-- =====================================================================
-- Restaurant Management System — Database Administration (PostgreSQL 14+)
-- Variant 3. Author: Andrii Voitovych (solo project)
--
-- Run as a superuser (postgres), in this order:
--   psql -U postgres -d restaurant -f schema.sql                   (topic 04)
--   psql -U postgres -d restaurant -f dml.sql                      (topic 09)
--   psql -U postgres -d restaurant -f views.sql                    (topic 10)
--   psql -U postgres -d restaurant -f database_administration.sql  (this file)
--
-- Re-runnable: roles are created only if they do not exist yet, GRANT and
-- REVOKE can be repeated. Important: schema.sql and views.sql DROP their
-- schemas with CASCADE, and the privileges on those objects are dropped
-- together with them. So after re-running schema.sql or views.sql,
-- run this file again.
--
-- Permission model (least privilege):
--
--   group role (NOLOGIN)  | who                  | access
--   ----------------------+----------------------+---------------------------------------
--   restaurant_reader     | analyst, owner       | READ-ONLY: SELECT on the views of
--                         |                      | schema reporting, no access to mvp/final
--   restaurant_staff      | floor manager/waiter | READ-WRITE on the daily work: orders,
--                         |                      | order lines, reservations, customers,
--                         |                      | feedback; reference tables read-only
--   restaurant_bar        | bar manager          | drinks only: SELECT, INSERT, UPDATE on
--                         |                      | reporting.v_bar_menu, no DELETE
--
--   login user (LOGIN)    | member of
--   ----------------------+--------------------
--   u_analyst             | restaurant_reader
--   u_waiter              | restaurant_staff
--   u_bar_manager         | restaurant_bar
--
-- Why groups + users and not GRANT directly to people: privileges are given
-- to a ROLE once. A new employee only gets "GRANT role TO user", a leaving
-- one gets "DROP ROLE user"; the permission set itself is not touched.
--
-- How this supports SECURITY:
--   * least privilege: every role gets only what its job needs; PUBLIC
--     (= every role in the cluster) cannot even connect to the database;
--   * the read-only role sees data only through views: hidden columns
--     (ids, purchase prices, internal fields) are never exposed;
--   * nobody except the owner can create objects or TRUNCATE tables.
-- How this supports DATA INTEGRITY:
--   * the read-write role is "read-write" for the daily work, but on
--     purpose without DELETE on history (orders, reservations, customers):
--     they are cancelled by status, so reports and audits stay correct.
--     DELETE is allowed only where it is a normal action (a dish removed
--     from an order);
--   * column-level UPDATE: a waiter cannot move an order to another
--     location or change its time, so revenue per day/location stays true;
--   * menu prices and supplier prices are changed only by management;
--   * the bar manager works through a view WITH CHECK OPTION and cannot
--     touch other categories or delete drinks.
--
-- Sections:
--   1. Roles (groups)            4. REVOKE (least privilege)
--   2. Users                     5. Checks: what each user can and cannot do
--   3. GRANT                     6. Optional cleanup (commented out)
-- =====================================================================

\set ON_ERROR_STOP on

-- =====================================================================
-- 1. ROLES (groups, cannot log in)
-- Roles are cluster-wide objects, there is no CREATE ROLE IF NOT EXISTS,
-- so a DO block checks pg_roles first (makes the script re-runnable).
-- =====================================================================
DO $$
DECLARE
    r TEXT;
BEGIN
    FOREACH r IN ARRAY ARRAY['restaurant_reader', 'restaurant_staff', 'restaurant_bar'] LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
            EXECUTE format('CREATE ROLE %I NOLOGIN', r);
            RAISE NOTICE 'role % created', r;
        END IF;
    END LOOP;
END $$;

COMMENT ON ROLE restaurant_reader IS 'Read-only: reports in schema reporting';
COMMENT ON ROLE restaurant_staff  IS 'Read-write: orders, reservations, customers, feedback';
COMMENT ON ROLE restaurant_bar    IS 'Bar manager: drinks via reporting.v_bar_menu, no DELETE';

-- =====================================================================
-- 2. USERS (can log in, get privileges only through their group)
-- Demo passwords for a local training database. In real life a password
-- is never committed to git: it is set by the admin with \password, or
-- the login goes through a secret store / LDAP / certificates.
-- CONNECTION LIMIT: a small safety net against a leaked password being
-- used by many sessions at once.
-- =====================================================================
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'u_analyst') THEN
        CREATE ROLE u_analyst LOGIN PASSWORD '12345' CONNECTION LIMIT 3;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'u_waiter') THEN
        CREATE ROLE u_waiter LOGIN PASSWORD '12345' CONNECTION LIMIT 5;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'u_bar_manager') THEN
        CREATE ROLE u_bar_manager LOGIN PASSWORD '12345' CONNECTION LIMIT 2;
    END IF;
END $$;

GRANT restaurant_reader TO u_analyst;
GRANT restaurant_staff  TO u_waiter;
GRANT restaurant_bar    TO u_bar_manager;

-- =====================================================================
-- 3. GRANT
-- Order of checks in PostgreSQL: CONNECT to the database -> USAGE on the
-- schema -> privilege on the table/view (or column). Every level is given
-- explicitly; nothing relies on defaults.
-- =====================================================================

-- 3.1 Database level: only our roles may connect (PUBLIC is revoked in 4.1).
-- GRANT ... ON DATABASE needs a literal name, so current_database() is used
-- through dynamic SQL: the script works with any database name.
DO $$
BEGIN
    EXECUTE format('GRANT CONNECT ON DATABASE %I TO restaurant_reader, restaurant_staff, restaurant_bar',
                   current_database());
END $$;

-- 3.2 READ-ONLY role: schema level + all views of reporting.
-- Views run with the privileges of their OWNER (postgres), so the analyst
-- reads the reports without any right on mvp/final tables: the view is the
-- only "window" to the data. GRANT SELECT is enough because PostgreSQL
-- makes simple views updatable automatically (review of topic 10):
-- without INSERT/UPDATE/DELETE privileges they stay read-only.
GRANT USAGE  ON SCHEMA reporting                 TO restaurant_reader;
GRANT SELECT ON ALL TABLES IN SCHEMA reporting   TO restaurant_reader;  -- "TABLES" includes views

-- 3.3 READ-WRITE role: daily work of the floor.
GRANT USAGE ON SCHEMA mvp, final TO restaurant_staff;

-- reference data: the staff reads it but does not change the menu,
-- locations, suppliers or prices (that is the job of management)
GRANT SELECT ON mvp.locations, mvp.menu_items, mvp.staff,
                final.restaurant_tables, final.ingredients
             TO restaurant_staff;

-- transactional data: create and change, but not delete history
GRANT SELECT, INSERT         ON mvp.orders                TO restaurant_staff;
GRANT SELECT, INSERT, UPDATE ON mvp.order_items           TO restaurant_staff;
GRANT SELECT, INSERT, UPDATE ON final.reservations        TO restaurant_staff;
GRANT SELECT, INSERT, UPDATE ON final.customers           TO restaurant_staff;
GRANT SELECT, INSERT         ON final.customer_feedback   TO restaurant_staff;

-- column level: in an order a waiter may change only the status, the
-- assigned waiter and the delivery address; location, customer and
-- order_time are fixed when the order is created
GRANT UPDATE (status, staff_id, delivery_address) ON mvp.orders TO restaurant_staff;

-- DELETE only where it is a normal action: a guest removes a dish from an
-- order. Orders, reservations, customers are never deleted by the floor:
-- they are cancelled (status), the row stays for reports.
GRANT DELETE ON mvp.order_items TO restaurant_staff;

-- the working list of open orders (topic 10) is useful for the floor too
GRANT USAGE  ON SCHEMA reporting             TO restaurant_staff;
GRANT SELECT ON reporting.v_open_orders      TO restaurant_staff;

-- 3.4 BAR role: only drinks, only through the view with CHECK OPTION.
-- CHECK OPTION blocks INSERT/UPDATE of non-drinks, but it does NOT check
-- DELETE (review of topic 10): so DELETE is simply not granted.
GRANT USAGE ON SCHEMA reporting                     TO restaurant_bar;
GRANT SELECT, INSERT, UPDATE ON reporting.v_bar_menu TO restaurant_bar;

-- =====================================================================
-- 4. REVOKE (least privilege)
-- =====================================================================

-- 4.1 By default every role (PUBLIC) may connect to any database and
-- create temp tables. Take this away: only the roles above may connect.
DO $$
BEGIN
    EXECUTE format('REVOKE ALL ON DATABASE %I FROM PUBLIC', current_database());
END $$;

-- 4.2 Schema public: in PostgreSQL 14 and older PUBLIC may CREATE objects
-- there (a classic attack: a fake function that shadows a real one).
-- PG 15+ already revoked it; repeating the REVOKE is harmless.
REVOKE CREATE ON SCHEMA public FROM PUBLIC;

-- 4.3 Our schemas: make sure nobody gets access "by accident".
REVOKE ALL ON SCHEMA mvp, final, reporting FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA mvp, final, reporting FROM PUBLIC;

-- 4.4 Read-only role must not touch the base tables, even if someone
-- granted it earlier by mistake: the reports go only through views.
REVOKE ALL ON SCHEMA mvp, final                  FROM restaurant_reader;
REVOKE ALL ON ALL TABLES IN SCHEMA mvp, final    FROM restaurant_reader;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE
    ON ALL TABLES IN SCHEMA reporting            FROM restaurant_reader;

-- 4.5 Bar manager: explicit "no DELETE" on drinks (see 3.4) and nothing
-- on the base table: the view is the only way to the menu.
REVOKE DELETE, TRUNCATE ON reporting.v_bar_menu FROM restaurant_bar;
REVOKE ALL ON mvp.menu_items                    FROM restaurant_bar;

-- 4.6 Staff: TRUNCATE (instant delete of a whole table) is never needed.
REVOKE TRUNCATE ON ALL TABLES IN SCHEMA mvp, final FROM restaurant_staff;

-- =====================================================================
-- 5. CHECKS — every user tries allowed and forbidden actions.
-- SET ROLE (we are superuser) acts as that user without a password.
-- Forbidden actions are wrapped in DO blocks: they must fail with
-- insufficient_privilege (error 42501), then a NOTICE is printed.
-- Data changes are inside BEGIN ... ROLLBACK, the demo data stays the same.
-- =====================================================================

-- 5.1 u_analyst (read-only)
SET ROLE u_analyst;
SELECT current_user AS acting_as, location_name, paid_orders, revenue
FROM reporting.v_location_revenue ORDER BY revenue DESC LIMIT 3;

DO $$ BEGIN
    PERFORM 1 FROM mvp.orders LIMIT 1;
    RAISE EXCEPTION 'FAIL: analyst read a base table';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'OK denied: u_analyst cannot read mvp.orders directly';
END $$;

DO $$ BEGIN
    UPDATE reporting.v_menu_public SET price = 1 WHERE name = 'Borscht';
    RAISE EXCEPTION 'FAIL: analyst changed data through a view';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'OK denied: u_analyst cannot UPDATE through an updatable view';
END $$;
RESET ROLE;

-- 5.2 u_waiter (read-write)
SET ROLE u_waiter;
BEGIN;
-- new order + its line in one statement. order_id is an IDENTITY column:
-- INSERT works without any grant on its sequence (unlike old SERIAL),
-- but currval() would need one, so RETURNING passes the new id instead.
WITH new_order AS (
    INSERT INTO mvp.orders (location_id, staff_id, type)
    VALUES (1, 3, 'dine_in')
    RETURNING order_id
)
INSERT INTO mvp.order_items (order_id, menu_item_id, quantity, price)
SELECT n.order_id, m.menu_item_id, 1, m.price
FROM new_order n, mvp.menu_items m
WHERE m.menu_item_id = 1;
UPDATE mvp.orders SET status = 'cooking'
WHERE order_id = (SELECT MAX(order_id) FROM mvp.orders);
SELECT current_user AS acting_as, order_id, status FROM reporting.v_open_orders
ORDER BY order_id DESC LIMIT 1;
ROLLBACK;

DO $$ BEGIN
    UPDATE mvp.orders SET order_time = now() WHERE order_id = 1;
    RAISE EXCEPTION 'FAIL: waiter changed order_time';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'OK denied: u_waiter cannot change orders.order_time (column level)';
END $$;

DO $$ BEGIN
    DELETE FROM final.reservations WHERE status = 'cancelled';
    RAISE EXCEPTION 'FAIL: waiter deleted reservations';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'OK denied: u_waiter cannot DELETE reservations (history)';
END $$;

DO $$ BEGIN
    UPDATE mvp.menu_items SET price = 1 WHERE name = 'Borscht';
    RAISE EXCEPTION 'FAIL: waiter changed the menu';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'OK denied: u_waiter cannot change menu prices';
END $$;

DO $$ BEGIN
    PERFORM 1 FROM final.supplier_ingredients LIMIT 1;
    RAISE EXCEPTION 'FAIL: waiter read purchase prices';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'OK denied: u_waiter cannot read supplier prices';
END $$;
RESET ROLE;

-- 5.3 u_bar_manager (drinks only)
SET ROLE u_bar_manager;
BEGIN;
INSERT INTO reporting.v_bar_menu (name, category, price, prep_time_minutes)
VALUES ('Lemonade', 'drink', 70.00, 2);
UPDATE reporting.v_bar_menu SET price = 55.00 WHERE name = 'Uzvar';
SELECT current_user AS acting_as, * FROM reporting.v_bar_menu ORDER BY name;
ROLLBACK;

DO $$ BEGIN
    DELETE FROM reporting.v_bar_menu WHERE name = 'Kvass';
    RAISE EXCEPTION 'FAIL: bar manager deleted a drink';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'OK denied: u_bar_manager cannot DELETE drinks';
END $$;

DO $$ BEGIN
    INSERT INTO reporting.v_bar_menu (name, category, price) VALUES ('Steak', 'main', 400);
    RAISE EXCEPTION 'FAIL: bar manager inserted a main dish';
EXCEPTION WHEN with_check_option_violation THEN
    RAISE NOTICE 'OK denied: u_bar_manager cannot add a non-drink (CHECK OPTION)';
END $$;

DO $$ BEGIN
    UPDATE mvp.menu_items SET price = 1 WHERE name = 'Borscht';
    RAISE EXCEPTION 'FAIL: bar manager changed the base table';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'OK denied: u_bar_manager has no access to mvp.menu_items';
END $$;
RESET ROLE;

-- 5.4 Overview: who has which privilege on which object
SELECT grantee, table_schema, table_name,
       string_agg(privilege_type, ', ' ORDER BY privilege_type) AS privileges
FROM information_schema.role_table_grants
WHERE grantee IN ('restaurant_reader', 'restaurant_staff', 'restaurant_bar')
GROUP BY grantee, table_schema, table_name
ORDER BY grantee, table_schema, table_name;

-- column-level grants (UPDATE of selected order columns)
SELECT grantee, table_name, column_name, privilege_type
FROM information_schema.column_privileges
WHERE grantee = 'restaurant_staff' AND table_name = 'orders' AND privilege_type = 'UPDATE'
ORDER BY column_name;

-- users and their groups
SELECT m.rolname AS login_user, g.rolname AS member_of, m.rolconnlimit AS conn_limit
FROM pg_auth_members am
JOIN pg_roles m ON m.oid = am.member
JOIN pg_roles g ON g.oid = am.roleid
WHERE g.rolname LIKE 'restaurant\_%'
ORDER BY m.rolname;

-- =====================================================================
-- 6. OPTIONAL CLEANUP (commented out on purpose)
-- A role that still owns objects or has privileges cannot be dropped.
-- DROP OWNED BY removes its privileges in THIS database first
-- (repeat it in every database where the role has rights).
-- Users first, then groups.
-- =====================================================================
-- DROP OWNED BY u_analyst, u_waiter, u_bar_manager;
-- DROP ROLE IF EXISTS u_analyst;
-- DROP ROLE IF EXISTS u_waiter;
-- DROP ROLE IF EXISTS u_bar_manager;
-- DROP OWNED BY restaurant_reader, restaurant_staff, restaurant_bar;
-- DROP ROLE IF EXISTS restaurant_reader;
-- DROP ROLE IF EXISTS restaurant_staff;
-- DROP ROLE IF EXISTS restaurant_bar;
