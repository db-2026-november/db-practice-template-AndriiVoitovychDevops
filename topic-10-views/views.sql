-- =====================================================================
-- Restaurant Management System — SQL Views (PostgreSQL 14+)
-- Variant 3. Author: Andrii Voitovych (solo project)
--
-- Run AFTER topic-04 schema.sql and topic-09 dml.sql:
--   psql -U postgres -d restaurant -f views.sql
--
-- All views live in a separate schema "reporting":
--   * tables (mvp, final) keep the data, views are the "windows" into it
--     for different roles: guests, managers, kitchen, bar, analytics;
--   * the script is re-runnable: it drops and recreates only this schema,
--     the data in mvp/final is not touched;
--   * schema.sql drops mvp/final with CASCADE, so after re-creating the
--     tables this script must be run again.
--
-- Terminology note. The task defines:
--   horizontal view = a subset of COLUMNS,
--   vertical view   = a subset of ROWS.
-- Some textbooks use the opposite words. This file follows the task.
--
-- Contents:
--   1. Horizontal  v_menu_public            (columns only)
--   2. Vertical    v_open_orders            (rows only)
--   3. Mixed       v_open_location_contacts (columns + rows)
--   4. JOIN        v_order_details          (6 tables)
--   5. Subquery    v_top_rated_menu_items
--   6. UNION       v_customer_activity      (orders + reservations)
--   7. View on view v_location_revenue      (built on v_order_details)
--   8. CHECK OPTION v_bar_menu              (updatable, only drinks)
--   9. Demo SELECTs
-- =====================================================================

DROP SCHEMA IF EXISTS reporting CASCADE;
CREATE SCHEMA reporting;

-- =====================================================================
-- 1. HORIZONTAL VIEW — selected columns, all rows
-- Purpose: the menu as a guest or the website sees it.
-- Relation to design: mvp.menu_items also stores menu_item_id and
-- prep_time_minutes. These are internal (kitchen planning, keys), so the
-- public menu shows only name, category and price.
-- One shared menu for the whole chain (design choice from topic 03),
-- so no location column is needed.
-- =====================================================================
CREATE VIEW reporting.v_menu_public AS
SELECT name,
       category,
       price
FROM mvp.menu_items;

COMMENT ON VIEW reporting.v_menu_public IS
    'Horizontal view: public menu (name, category, price) without internal columns';

-- =====================================================================
-- 2. VERTICAL VIEW — all columns, selected rows
-- Purpose: orders that are still "in work" (new, cooking, served but not
-- paid yet). This is the working list for the floor manager and kitchen.
-- Relation to design: mvp.orders.status has a CHECK list
-- (new, cooking, served, paid, cancelled). paid and cancelled are
-- closed orders = history, so they are filtered out.
-- =====================================================================
CREATE VIEW reporting.v_open_orders AS
SELECT *
FROM mvp.orders
WHERE status IN ('new', 'cooking', 'served');

COMMENT ON VIEW reporting.v_open_orders IS
    'Vertical view: orders that are not paid or cancelled yet (all columns)';

-- =====================================================================
-- 3. MIXED VIEW — selected columns AND selected rows
-- Purpose: contact list of the locations that are open now
-- (for a call center or the "Contacts" page of the website).
-- Relation to design: locations are never deleted, they get a status
-- (open, closed, renovation). Closed or renovated places must not be
-- shown to guests, and technical columns (id, status) are hidden.
-- =====================================================================
CREATE VIEW reporting.v_open_location_contacts AS
SELECT name,
       address,
       phone,
       email
FROM mvp.locations
WHERE status = 'open';

COMMENT ON VIEW reporting.v_open_location_contacts IS
    'Mixed view: contacts (columns) of open locations only (rows)';

-- =====================================================================
-- 4. JOIN VIEW — several tables
-- Purpose: one row per order line with all human-readable data:
-- where, who served, which customer, which dish, how much.
-- Relation to design: the schema is normalized (3NF), so one "receipt"
-- is spread over 6 tables. This view collects it back once, and other
-- reports reuse it (see view 7).
--   * order_items.price is the price AT THE MOMENT OF ORDER (copied on
--     purpose), so line_total uses it, not the current menu price;
--   * LEFT JOIN for staff and customers: staff_id NULL = not assigned
--     yet (delivery), customer_id NULL = anonymous guest. An INNER JOIN
--     would silently lose these orders.
-- =====================================================================
CREATE VIEW reporting.v_order_details AS
SELECT o.order_id,
       o.order_time,
       o.type                       AS order_type,
       o.status                     AS order_status,
       l.location_id,
       l.name                       AS location_name,
       s.name                       AS staff_name,
       c.name                       AS customer_name,
       m.name                       AS menu_item,
       m.category,
       oi.quantity,
       oi.price                     AS unit_price,
       oi.quantity * oi.price       AS line_total
FROM mvp.orders            o
JOIN mvp.locations         l  ON l.location_id  = o.location_id
JOIN mvp.order_items       oi ON oi.order_id    = o.order_id
JOIN mvp.menu_items        m  ON m.menu_item_id = oi.menu_item_id
LEFT JOIN mvp.staff        s  ON s.staff_id     = o.staff_id
LEFT JOIN final.customers  c  ON c.customer_id  = o.customer_id;

COMMENT ON VIEW reporting.v_order_details IS
    'Join view: order lines with location, staff, customer and dish (6 tables)';

-- =====================================================================
-- 5. SUBQUERY VIEW
-- Purpose: dishes that guests like — average rating of the orders that
-- contain the dish is above 4. Useful for "chef recommends" and for
-- menu decisions.
-- Relation to design: feedback is stored per ORDER (one feedback per
-- order, final.customer_feedback.order_id UNIQUE), not per dish.
-- So the dish rating is derived: feedback -> order -> order_items -> dish.
--   * the subquery in FROM (a derived table) counts the average and the
--     number of feedbacks ONCE per dish, the outer query adds dish data;
--   * HAVING keeps dishes with average > 4 AND at least 2 feedbacks:
--     one single "5" is luck, not a trend.
-- =====================================================================
CREATE VIEW reporting.v_top_rated_menu_items AS
SELECT m.name,
       m.category,
       m.price,
       r.avg_rating,
       r.feedback_count
FROM mvp.menu_items m
JOIN (
        SELECT oi.menu_item_id,
               ROUND(AVG(f.rating), 2) AS avg_rating,
               COUNT(*)                AS feedback_count
          FROM mvp.order_items oi
          JOIN final.customer_feedback f ON f.order_id = oi.order_id
         GROUP BY oi.menu_item_id
        HAVING AVG(f.rating) > 4
           AND COUNT(*) >= 2
     ) r ON r.menu_item_id = m.menu_item_id;

COMMENT ON VIEW reporting.v_top_rated_menu_items IS
    'Subquery view: dishes with average order rating above 4 and at least 2 feedbacks';

-- =====================================================================
-- 6. UNION VIEW
-- Purpose: one timeline of a customer: orders AND table reservations.
-- A manager sees all contacts with the guest in one list (CRM-style).
-- Relation to design: orders (mvp) and reservations (final) are different
-- tables with different columns. UNION needs the same number and types of
-- columns, so both parts are brought to one shape:
--   customer_id, activity, location_id, event_time, status.
-- UNION ALL, not UNION: a row of the first part can never equal a row of
-- the second (activity is 'order' vs 'reservation'), so duplicate removal
-- is not needed. UNION would only add a useless sort/hash step.
-- Anonymous orders (customer_id IS NULL) are skipped: no customer — no CRM.
-- =====================================================================
CREATE VIEW reporting.v_customer_activity AS
SELECT o.customer_id,
       'order'::VARCHAR(20)       AS activity,
       o.location_id,
       o.order_time               AS event_time,
       o.status
FROM mvp.orders o
WHERE o.customer_id IS NOT NULL
UNION ALL
SELECT r.customer_id,
       'reservation'::VARCHAR(20) AS activity,
       r.location_id,
       r.reserved_from            AS event_time,
       r.status
FROM final.reservations r;

COMMENT ON VIEW reporting.v_customer_activity IS
    'UNION view: customer timeline = orders + table reservations';

-- =====================================================================
-- 7. VIEW BASED ON ANOTHER VIEW
-- Purpose: revenue per location for the owner of the chain.
-- Relation to design: the JOIN logic already lives in v_order_details
-- (view 4). This view only aggregates it, so the JOIN rules (LEFT JOIN,
-- price at the moment of order) are written once (DRY). If the detail
-- view changes, this report follows automatically.
--   * starts from mvp.locations + LEFT JOIN: the owner must see ALL
--     locations, also those without sales (revenue 0), not only 4 of 10;
--   * only 'paid' orders are money that really came in. The condition is
--     in ON, not in WHERE: in WHERE it would remove the locations without
--     paid orders again (their joined columns are NULL);
--   * avg_check is NULL when there are no orders (no division by zero).
-- Note: PostgreSQL will not let you DROP v_order_details while this view
-- depends on it (without CASCADE) — the dependency is tracked.
-- =====================================================================
CREATE VIEW reporting.v_location_revenue AS
SELECT l.location_id,
       l.name                                   AS location_name,
       COUNT(DISTINCT d.order_id)               AS paid_orders,
       COALESCE(SUM(d.line_total), 0)           AS revenue,
       ROUND(SUM(d.line_total) / NULLIF(COUNT(DISTINCT d.order_id), 0), 2) AS avg_check
FROM mvp.locations l
LEFT JOIN reporting.v_order_details d
       ON d.location_id = l.location_id
      AND d.order_status = 'paid'
GROUP BY l.location_id, l.name;

COMMENT ON VIEW reporting.v_location_revenue IS
    'View on view: paid revenue and average check per location, built on v_order_details';

-- =====================================================================
-- 8. UPDATABLE VIEW WITH CHECK OPTION
-- Purpose: the bar manager edits ONLY drinks: adds new ones, changes
-- prices. The app of the bar manager works with this view, not with the
-- table.
-- Relation to design: menu_items has one category column with a CHECK
-- list. The table allows any category; the view narrows it to 'drink'.
-- The view is simple (one table, no GROUP BY / DISTINCT / JOIN), so
-- PostgreSQL makes it updatable automatically.
-- WITH CHECK OPTION: every INSERT/UPDATE through the view must produce a
-- row that the view itself can see. So the bar manager cannot
--   * insert a 'main' dish through it, or
--   * move a drink into another category (the row would "disappear").
-- Without CHECK OPTION both would work silently.
-- menu_item_id is not in the view: it is GENERATED ALWAYS, the DB sets it.
-- Limit: CHECK OPTION checks only INSERT and UPDATE. DELETE through this
-- view works (for drinks). So the bar manager role gets only
-- SELECT, INSERT, UPDATE on it, without DELETE (topic 11).
-- =====================================================================
CREATE VIEW reporting.v_bar_menu AS
SELECT name,
       category,
       price,
       prep_time_minutes
FROM mvp.menu_items
WHERE category = 'drink'
WITH CHECK OPTION;

COMMENT ON VIEW reporting.v_bar_menu IS
    'Updatable view with CHECK OPTION: bar manager can insert/update drinks only';

-- =====================================================================
-- 9. DEMO SELECTS (optional part of the task)
-- =====================================================================

-- 1. Public menu, cheapest first inside each category
SELECT * FROM reporting.v_menu_public ORDER BY category, price;

-- 2. Orders still in work
SELECT order_id, location_id, type, status, order_time
FROM reporting.v_open_orders ORDER BY order_time;

-- 3. Contacts of open locations
SELECT * FROM reporting.v_open_location_contacts ORDER BY name;

-- 4. Full receipt of order 3
SELECT order_id, location_name, staff_name, customer_name,
       menu_item, quantity, unit_price, line_total
FROM reporting.v_order_details WHERE order_id = 3;

-- 5. Best rated dishes
SELECT * FROM reporting.v_top_rated_menu_items ORDER BY avg_rating DESC, name;

-- 6. Timeline of customer 1 (an order and two reservations)
SELECT * FROM reporting.v_customer_activity
WHERE customer_id = 1 ORDER BY event_time;

-- 7. Revenue per location (all 10, also with 0)
SELECT * FROM reporting.v_location_revenue ORDER BY revenue DESC, location_name;

-- 8a. CHECK OPTION, allowed: add a drink and raise a drink price.
--     Done inside a transaction and rolled back, so the demo data stays the same.
BEGIN;
INSERT INTO reporting.v_bar_menu (name, category, price, prep_time_minutes)
VALUES ('Lemonade', 'drink', 70.00, 2);
UPDATE reporting.v_bar_menu SET price = 55.00 WHERE name = 'Uzvar';
SELECT * FROM reporting.v_bar_menu ORDER BY name;
ROLLBACK;

-- 8b. CHECK OPTION, rejected: a main dish and a category change.
--     Each block expects error 44000 (with_check_option_violation).
DO $$
BEGIN
    INSERT INTO reporting.v_bar_menu (name, category, price)
    VALUES ('Steak', 'main', 400.00);
    RAISE EXCEPTION 'FAIL: non-drink was inserted through v_bar_menu';
EXCEPTION WHEN with_check_option_violation THEN
    RAISE NOTICE 'OK rejected: insert of a main dish through v_bar_menu';
END $$;

DO $$
BEGIN
    UPDATE reporting.v_bar_menu SET category = 'dessert' WHERE name = 'Kvass';
    RAISE EXCEPTION 'FAIL: drink was moved to another category';
EXCEPTION WHEN with_check_option_violation THEN
    RAISE NOTICE 'OK rejected: moving a drink out of v_bar_menu';
END $$;

-- 8c. A dish that is not a drink is invisible to the view, so UPDATE
--     through it changes 0 rows (Borscht price stays the same).
UPDATE reporting.v_bar_menu SET price = 1.00 WHERE name = 'Borscht';
SELECT name, price FROM mvp.menu_items WHERE name = 'Borscht';

-- List of all views of this script with their comments
SELECT table_name AS view_name,
       obj_description(format('reporting.%I', table_name)::regclass) AS purpose
FROM information_schema.views
WHERE table_schema = 'reporting'
ORDER BY table_name;
