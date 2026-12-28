-- =====================================================================
-- Restaurant Management System — Functions & Stored Procedures (PostgreSQL 14+)
-- Variant 3. Author: Andrii Voitovych (solo project)
--
-- Run AFTER topic-04 schema.sql and topic-09 dml.sql (as postgres):
--   psql -U postgres -d restaurant -f functions_stored_procedures.sql
-- Optional order with the other topics:
--   schema.sql -> dml.sql -> views.sql -> database_administration.sql -> this file
--
-- All routines live in their own schema "app" (like views in "reporting"):
--   * the script is re-runnable: it drops and recreates only this schema;
--   * schema.sql drops mvp/final with CASCADE, which also removes the
--     trigger on final.reservations, so run this file again after it.
-- All test calls (section 5) run inside BEGIN ... ROLLBACK: the demo data
-- from dml.sql stays the same after the script.
--
-- Function vs procedure in PostgreSQL:
--   FUNCTION  — returns a value, is used inside SELECT/WHERE, runs inside
--               the caller's transaction;
--   PROCEDURE — called with CALL, returns data only through INOUT
--               parameters, made for actions (INSERT/UPDATE). One CALL is
--               atomic: if it fails, all its changes are rolled back.
--
-- Contents:
--   1. Functions (calculations and checks)
--        app.order_total            total of one order
--        app.is_table_available     is a table free for a time interval
--        app.dish_cost              cost of one portion by recipe
--        app.customer_info          customer card with statistics by id
--   2. Trigger: party_size <= seats of the table (promised in topic 04)
--   3. Procedures SELECT / INSERT
--        app.create_order           new order with its lines (INSERT)
--        app.book_table             new reservation with checks (SELECT + INSERT)
--        app.get_location_report    paid orders, revenue, rating (SELECT)
--   4. Procedures UPDATE
--        app.change_order_status    status workflow + stock write-off
--        app.change_menu_price      price change with validation
--   5. Test calls (positive and negative, with error handling)
--   6. Access: EXECUTE only for the roles of topic 11
-- =====================================================================

\set ON_ERROR_STOP on

-- literal times in the tests are local time of the chain (as in dml.sql)
SET timezone = 'Europe/Kyiv';

DROP SCHEMA IF EXISTS app CASCADE;
CREATE SCHEMA app;

-- =====================================================================
-- 1. FUNCTIONS
-- =====================================================================

-- ---------------------------------------------------------------------
-- app.order_total(p_order_id)
-- Purpose : total sum of one order (the "receipt" amount).
-- Params  : p_order_id — id of mvp.orders.
-- Returns : NUMERIC, SUM(quantity * price) of its lines; 0 if the order
--           has no lines yet. Uses order_items.price = the price at the
--           moment of order, not the current menu price.
-- Errors  : unknown order -> exception (no silent NULL).
-- ---------------------------------------------------------------------
CREATE FUNCTION app.order_total(p_order_id INT)
RETURNS NUMERIC
LANGUAGE plpgsql
STABLE                       -- reads data, does not change it
AS $$
DECLARE
    v_total NUMERIC;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM mvp.orders WHERE order_id = p_order_id) THEN
        RAISE EXCEPTION 'Order % does not exist', p_order_id
              USING ERRCODE = 'no_data_found';
    END IF;

    SELECT COALESCE(SUM(quantity * price), 0)
      INTO v_total
      FROM mvp.order_items
     WHERE order_id = p_order_id;

    RETURN v_total;
END;
$$;

COMMENT ON FUNCTION app.order_total(INT) IS 'Total sum of an order (price at the moment of order)';

-- ---------------------------------------------------------------------
-- app.is_table_available(p_location_id, p_table_number, p_from, p_to)
-- Purpose : can this table be booked for [p_from, p_to)?
-- Params  : location and table number (composite key of restaurant_tables),
--           the wanted interval.
-- Returns : TRUE if no ACTIVE reservation (booked / seated) overlaps.
--           Same rule as the EXCLUDE constraint of final.reservations:
--           cancelled and no_show rows do not block the table; the interval
--           is half-open, so 19:00-21:00 and 21:00-23:00 do not overlap.
--           FALSE also when the table does not exist.
-- ---------------------------------------------------------------------
CREATE FUNCTION app.is_table_available(
    p_location_id  INT,
    p_table_number INT,
    p_from         TIMESTAMPTZ,
    p_to           TIMESTAMPTZ
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
AS $$
    SELECT EXISTS (SELECT 1 FROM final.restaurant_tables
                    WHERE location_id = p_location_id
                      AND table_number = p_table_number)
       AND NOT EXISTS (
            SELECT 1
              FROM final.reservations r
             WHERE r.location_id  = p_location_id
               AND r.table_number = p_table_number
               AND r.status IN ('booked', 'seated')
               AND tstzrange(r.reserved_from, r.reserved_to) && tstzrange(p_from, p_to)
       );
$$;

COMMENT ON FUNCTION app.is_table_available(INT, INT, TIMESTAMPTZ, TIMESTAMPTZ)
    IS 'TRUE if the table exists and has no active reservation in the interval';

-- ---------------------------------------------------------------------
-- app.dish_cost(p_menu_item_id)
-- Purpose : cost of ONE portion of a dish: recipe amount * cheapest
--           supplier price of each ingredient. Used by the owner to see
--           the margin and by app.change_menu_price (price must not fall
--           below cost).
-- Params  : p_menu_item_id — id of mvp.menu_items.
-- Returns : NUMERIC rounded to 2 digits; NULL if the dish has no recipe
--           (cost unknown — not the same as 0).
-- ---------------------------------------------------------------------
CREATE FUNCTION app.dish_cost(p_menu_item_id INT)
RETURNS NUMERIC
LANGUAGE sql
STABLE
AS $$
    SELECT ROUND(SUM(r.amount * best.unit_price), 2)
      FROM final.menu_item_ingredients r
      JOIN (SELECT ingredient_id, MIN(unit_price) AS unit_price
              FROM final.supplier_ingredients
             GROUP BY ingredient_id) best USING (ingredient_id)
     WHERE r.menu_item_id = p_menu_item_id;
$$;

COMMENT ON FUNCTION app.dish_cost(INT) IS 'Cost of one portion by recipe and cheapest supplier';

-- ---------------------------------------------------------------------
-- app.customer_info(p_customer_id)
-- Purpose : customer card for the manager: contacts + statistics.
-- Params  : p_customer_id — id of final.customers.
-- Returns : one row (TABLE): name, phone, email, number of orders,
--           money spent on paid orders, average feedback rating,
--           number of reservations. 0 rows if the customer does not exist.
-- Note    : the rating comes through orders (feedback is per order and
--           has no customer_id, see topic 04).
-- ---------------------------------------------------------------------
CREATE FUNCTION app.customer_info(p_customer_id INT)
RETURNS TABLE (
    name               VARCHAR,
    phone              VARCHAR,
    email              VARCHAR,
    orders_count       BIGINT,
    total_spent        NUMERIC,
    avg_rating         NUMERIC,
    reservations_count BIGINT
)
LANGUAGE sql
STABLE
AS $$
    SELECT c.name,
           c.phone,
           c.email,
           (SELECT COUNT(*) FROM mvp.orders o WHERE o.customer_id = c.customer_id),
           (SELECT COALESCE(SUM(oi.quantity * oi.price), 0)
              FROM mvp.orders o JOIN mvp.order_items oi USING (order_id)
             WHERE o.customer_id = c.customer_id AND o.status = 'paid'),
           (SELECT ROUND(AVG(f.rating), 2)
              FROM final.customer_feedback f JOIN mvp.orders o USING (order_id)
             WHERE o.customer_id = c.customer_id),
           (SELECT COUNT(*) FROM final.reservations r WHERE r.customer_id = c.customer_id)
      FROM final.customers c
     WHERE c.customer_id = p_customer_id;
$$;

COMMENT ON FUNCTION app.customer_info(INT) IS 'Customer contacts with orders, spending, rating, reservations';

-- =====================================================================
-- 2. TRIGGER: party size must fit the table
-- A CHECK constraint sees only one row of one table, but this rule
-- compares reservations.party_size with restaurant_tables.seats.
-- A BEFORE trigger checks it on every INSERT and on UPDATE of the
-- columns that matter, for any client (app, psql, procedure).
-- =====================================================================

-- ---------------------------------------------------------------------
-- app.trg_check_party_size()
-- Purpose : reject a reservation where party_size > seats of the table.
-- Params  : none (trigger function, uses NEW).
-- Returns : NEW (the row is saved) or raises check_violation.
-- ---------------------------------------------------------------------
CREATE FUNCTION app.trg_check_party_size()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_seats INT;
BEGIN
    SELECT seats INTO v_seats
      FROM final.restaurant_tables
     WHERE location_id = NEW.location_id
       AND table_number = NEW.table_number;

    -- table not found: let the foreign key report it with its own error
    IF FOUND AND NEW.party_size > v_seats THEN
        RAISE EXCEPTION 'Party of % does not fit table % (location %): only % seats',
              NEW.party_size, NEW.table_number, NEW.location_id, v_seats
              USING ERRCODE = 'check_violation';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER reservations_party_size_check
BEFORE INSERT OR UPDATE OF party_size, location_id, table_number
ON final.reservations
FOR EACH ROW
EXECUTE FUNCTION app.trg_check_party_size();

COMMENT ON FUNCTION app.trg_check_party_size() IS 'Trigger: party_size must not exceed seats of the table';

-- =====================================================================
-- 3. PROCEDURES: SELECT / INSERT
-- =====================================================================

-- ---------------------------------------------------------------------
-- app.create_order(...)
-- Purpose : create an order with all its lines in ONE call.
-- Params  : p_location_id, p_staff_id (NULL = not assigned),
--           p_customer_id (NULL = anonymous), p_type (dine_in / takeaway /
--           delivery), p_menu_item_ids and p_quantities (arrays of the same
--           length: dish i is ordered p_quantities[i] times),
--           p_delivery_address (only for delivery),
--           p_order_id INOUT — returns the new order id.
-- Behavior: SELECTs the current menu price and copies it into order_items
--           (later price changes do not touch this order).
--           Atomic: if any line is wrong (unknown dish, quantity <= 0) the
--           whole order is rolled back, no "half order" stays in the DB.
-- ---------------------------------------------------------------------
CREATE PROCEDURE app.create_order(
    p_location_id      INT,
    p_staff_id         INT,
    p_customer_id      INT,
    p_type             VARCHAR,
    p_menu_item_ids    INT[],
    p_quantities       INT[],
    p_delivery_address VARCHAR DEFAULT NULL,
    INOUT p_order_id   INT DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
DECLARE
    i       INT;
    v_price NUMERIC;
BEGIN
    IF COALESCE(array_length(p_menu_item_ids, 1), 0) = 0
       OR array_length(p_menu_item_ids, 1) IS DISTINCT FROM array_length(p_quantities, 1) THEN
        RAISE EXCEPTION 'An order needs at least one dish, and one quantity per dish'
              USING ERRCODE = 'invalid_parameter_value';
    END IF;

    INSERT INTO mvp.orders (location_id, staff_id, customer_id, type, delivery_address)
    VALUES (p_location_id, p_staff_id, p_customer_id, p_type, p_delivery_address)
    RETURNING order_id INTO p_order_id;

    FOR i IN 1 .. array_length(p_menu_item_ids, 1) LOOP
        SELECT price INTO v_price
          FROM mvp.menu_items
         WHERE menu_item_id = p_menu_item_ids[i];

        IF NOT FOUND THEN
            -- the exception cancels the whole CALL, including the INSERT above
            RAISE EXCEPTION 'Dish % does not exist, order is not created', p_menu_item_ids[i]
                  USING ERRCODE = 'foreign_key_violation';
        END IF;

        INSERT INTO mvp.order_items (order_id, menu_item_id, quantity, price)
        VALUES (p_order_id, p_menu_item_ids[i], p_quantities[i], v_price);
    END LOOP;

    RAISE NOTICE 'Order % created, total %', p_order_id, app.order_total(p_order_id);
END;
$$;

COMMENT ON PROCEDURE app.create_order(INT, INT, INT, VARCHAR, INT[], INT[], VARCHAR, INT)
    IS 'Creates an order with its lines atomically, copies menu prices';

-- ---------------------------------------------------------------------
-- app.book_table(...)
-- Purpose : book a table for a customer.
-- Params  : p_location_id, p_table_number, p_customer_id,
--           p_from (start), p_duration (default 2 hours), p_party_size,
--           p_reservation_id INOUT — returns the new reservation id.
-- Behavior: SELECT check first with app.is_table_available and a clear
--           message for the guest ("table is busy"). The party size is
--           checked by the trigger. The EXCLUDE constraint is still the
--           final guard if two bookings race at the same moment.
-- ---------------------------------------------------------------------
CREATE PROCEDURE app.book_table(
    p_location_id        INT,
    p_table_number       INT,
    p_customer_id        INT,
    p_from               TIMESTAMPTZ,
    p_party_size         INT,
    p_duration           INTERVAL DEFAULT INTERVAL '2 hours',
    INOUT p_reservation_id INT DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT app.is_table_available(p_location_id, p_table_number, p_from, p_from + p_duration) THEN
        RAISE EXCEPTION 'Table % (location %) is not available from % to %',
              p_table_number, p_location_id, p_from, p_from + p_duration
              USING ERRCODE = 'exclusion_violation';
    END IF;

    INSERT INTO final.reservations
           (location_id, table_number, customer_id, reserved_from, reserved_to, party_size)
    VALUES (p_location_id, p_table_number, p_customer_id, p_from, p_from + p_duration, p_party_size)
    RETURNING reservation_id INTO p_reservation_id;
END;
$$;

COMMENT ON PROCEDURE app.book_table(INT, INT, INT, TIMESTAMPTZ, INT, INTERVAL, INT)
    IS 'Books a table after an availability check; party size checked by trigger';

-- ---------------------------------------------------------------------
-- app.get_location_report(...)
-- Purpose : short report of one location for a period (SELECT procedure).
-- Params  : p_location_id, p_from / p_to (dates, p_to included),
--           INOUT p_paid_orders, p_revenue, p_avg_rating — the results.
-- Behavior: a procedure cannot RETURN a value, so results go back through
--           INOUT parameters; CALL shows them as one row.
--           Unknown location -> exception.
-- ---------------------------------------------------------------------
CREATE PROCEDURE app.get_location_report(
    p_location_id      INT,
    p_from             DATE,
    p_to               DATE,
    INOUT p_paid_orders BIGINT  DEFAULT NULL,
    INOUT p_revenue     NUMERIC DEFAULT NULL,
    INOUT p_avg_rating  NUMERIC DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM mvp.locations WHERE location_id = p_location_id) THEN
        RAISE EXCEPTION 'Location % does not exist', p_location_id
              USING ERRCODE = 'no_data_found';
    END IF;

    SELECT COUNT(*), COALESCE(SUM(app.order_total(o.order_id)), 0)
      INTO p_paid_orders, p_revenue
      FROM mvp.orders o
     WHERE o.location_id = p_location_id
       AND o.status = 'paid'
       AND o.order_time >= p_from
       AND o.order_time <  p_to + 1;          -- p_to is included as a whole day

    SELECT ROUND(AVG(f.rating), 2)
      INTO p_avg_rating
      FROM final.customer_feedback f
      JOIN mvp.orders o USING (order_id)
     WHERE o.location_id = p_location_id
       AND o.order_time >= p_from
       AND o.order_time <  p_to + 1;
END;
$$;

COMMENT ON PROCEDURE app.get_location_report(INT, DATE, DATE, BIGINT, NUMERIC, NUMERIC)
    IS 'Paid orders, revenue and average rating of a location for a period';

-- =====================================================================
-- 4. PROCEDURES: UPDATE
-- =====================================================================

-- ---------------------------------------------------------------------
-- app.change_order_status(p_order_id, p_new_status)
-- Purpose : move an order along its workflow:
--             new -> cooking -> served -> paid
--             new / cooking -> cancelled
--           Any other jump (paid -> new, served -> cooking ...) is rejected.
-- Params  : p_order_id, p_new_status.
-- Behavior: when the order goes to 'cooking', the kitchen takes the
--           ingredients: stock of the order's location is decreased by
--           recipe amount * quantity. Ingredients that the location does not
--           keep in basic_inventory are not tracked and skipped.
--           Transaction: status change and write-off are ONE unit. If any
--           stock would go below 0, an exception cancels everything — the
--           status stays 'new' and no stock is changed.
--           FOR UPDATE locks the order row, so two cooks cannot start the
--           same order twice at the same moment.
-- ---------------------------------------------------------------------
CREATE PROCEDURE app.change_order_status(p_order_id INT, p_new_status VARCHAR)
LANGUAGE plpgsql
AS $$
DECLARE
    v_old      VARCHAR;
    v_location INT;
    v_short    TEXT;
BEGIN
    SELECT status, location_id INTO v_old, v_location
      FROM mvp.orders
     WHERE order_id = p_order_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Order % does not exist', p_order_id USING ERRCODE = 'no_data_found';
    END IF;

    IF NOT (   (v_old = 'new'     AND p_new_status IN ('cooking', 'cancelled'))
            OR (v_old = 'cooking' AND p_new_status IN ('served', 'cancelled'))
            OR (v_old = 'served'  AND p_new_status = 'paid')) THEN
        RAISE EXCEPTION 'Order %: status change % -> % is not allowed', p_order_id, v_old, p_new_status
              USING ERRCODE = 'invalid_parameter_value';
    END IF;

    UPDATE mvp.orders SET status = p_new_status WHERE order_id = p_order_id;

    IF p_new_status = 'cooking' THEN
        -- not enough stock? collect all short ingredients into one message.
        -- need = recipe amount * ordered quantity, per ingredient
        WITH need AS (
            SELECT r.ingredient_id, SUM(r.amount * oi.quantity) AS need
              FROM mvp.order_items oi
              JOIN final.menu_item_ingredients r USING (menu_item_id)
             WHERE oi.order_id = p_order_id
             GROUP BY r.ingredient_id
        )
        SELECT string_agg(format('%s (need %s, have %s)', i.name, n.need, b.quantity), ', ')
          INTO v_short
          FROM need n
          JOIN mvp.basic_inventory b ON b.ingredient_id = n.ingredient_id
                                    AND b.location_id   = v_location
          JOIN final.ingredients i   ON i.ingredient_id = n.ingredient_id
         WHERE b.quantity < n.need;

        IF v_short IS NOT NULL THEN
            RAISE EXCEPTION 'Order % cannot start cooking, not enough stock: %', p_order_id, v_short
                  USING ERRCODE = 'check_violation';
        END IF;

        WITH need AS (
            SELECT r.ingredient_id, SUM(r.amount * oi.quantity) AS need
              FROM mvp.order_items oi
              JOIN final.menu_item_ingredients r USING (menu_item_id)
             WHERE oi.order_id = p_order_id
             GROUP BY r.ingredient_id
        )
        UPDATE mvp.basic_inventory b
           SET quantity = b.quantity - n.need
          FROM need n
         WHERE b.ingredient_id = n.ingredient_id
           AND b.location_id   = v_location;
    END IF;

    RAISE NOTICE 'Order %: % -> %', p_order_id, v_old, p_new_status;
END;
$$;

COMMENT ON PROCEDURE app.change_order_status(INT, VARCHAR)
    IS 'Order status workflow; on cooking writes off stock in the same transaction';

-- ---------------------------------------------------------------------
-- app.change_menu_price(p_menu_item_id, p_percent)
-- Purpose : change a menu price by a percent (+10 = 10% more, -5 = 5% less).
-- Params  : p_menu_item_id, p_percent (allowed range -50 .. +100, a
--           protection against a typo like 1000 instead of 10).
-- Behavior: the new price is rounded to 2 digits and must stay ABOVE the
--           cost of the dish (app.dish_cost), otherwise every portion is
--           sold at a loss. Old orders keep their prices (order_items.price).
-- ---------------------------------------------------------------------
CREATE PROCEDURE app.change_menu_price(p_menu_item_id INT, p_percent NUMERIC)
LANGUAGE plpgsql
AS $$
DECLARE
    v_old  NUMERIC;
    v_new  NUMERIC;
    v_cost NUMERIC;
BEGIN
    IF p_percent IS NULL OR p_percent NOT BETWEEN -50 AND 100 THEN
        RAISE EXCEPTION 'Percent % is outside -50..100', p_percent
              USING ERRCODE = 'invalid_parameter_value';
    END IF;

    SELECT price INTO v_old FROM mvp.menu_items WHERE menu_item_id = p_menu_item_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Dish % does not exist', p_menu_item_id USING ERRCODE = 'no_data_found';
    END IF;

    v_new  := ROUND(v_old * (1 + p_percent / 100), 2);
    v_cost := app.dish_cost(p_menu_item_id);

    IF v_cost IS NOT NULL AND v_new <= v_cost THEN
        RAISE EXCEPTION 'New price % is not above the cost % of dish %', v_new, v_cost, p_menu_item_id
              USING ERRCODE = 'check_violation';
    END IF;

    UPDATE mvp.menu_items SET price = v_new WHERE menu_item_id = p_menu_item_id;
    RAISE NOTICE 'Dish %: price % -> % (cost %)', p_menu_item_id, v_old, v_new, v_cost;
END;
$$;

COMMENT ON PROCEDURE app.change_menu_price(INT, NUMERIC)
    IS 'Changes a menu price by percent, never below the dish cost';

-- =====================================================================
-- 5. TEST CALLS
-- Everything runs in one transaction and is rolled back at the end.
-- Negative tests are DO blocks: each expects its error and prints
-- "OK rejected"; if the error does not come, it prints FAIL and stops.
-- =====================================================================
BEGIN;

-- 5.1 app.order_total: order 3 = 240 + 90 + 2*60 = 450
SELECT app.order_total(3) AS total_of_order_3;
DO $$ BEGIN
    PERFORM app.order_total(999);
    RAISE EXCEPTION 'FAIL';
EXCEPTION WHEN no_data_found THEN RAISE NOTICE 'OK rejected: order_total of unknown order';
END $$;

-- 5.2 app.is_table_available: table 2 at Kyiv Center is booked 19:00-21:00 on 2026-12-05
SELECT app.is_table_available(1, 2, '2026-12-05 19:30', '2026-12-05 21:30') AS overlap_1930,   -- false
       app.is_table_available(1, 2, '2026-12-05 21:00', '2026-12-05 23:00') AS after_2100,     -- true
       app.is_table_available(1, 99, '2026-12-05 12:00', '2026-12-05 13:00') AS no_such_table; -- false

-- 5.3 app.dish_cost: cost and margin of every dish
SELECT name, price, app.dish_cost(menu_item_id) AS cost,
       price - app.dish_cost(menu_item_id)      AS margin
FROM mvp.menu_items ORDER BY menu_item_id;

-- 5.4 app.customer_info: customer 1 (paid order 1 = 460, rating 5, reservations)
SELECT * FROM app.customer_info(1);
SELECT COUNT(*) AS rows_for_unknown_customer FROM app.customer_info(999);   -- 0

-- 5.5 trigger: 5 guests do not fit table 1 at Kyiv Center (2 seats)
DO $$ BEGIN
    INSERT INTO final.reservations (location_id, table_number, customer_id, reserved_from, reserved_to, party_size)
    VALUES (1, 1, 3, '2026-12-20 19:00', '2026-12-20 21:00', 5);
    RAISE EXCEPTION 'FAIL';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'OK rejected: party of 5 at a 2-seat table (trigger)';
END $$;

-- 5.6 app.create_order: 2 x Borscht + 1 x Uzvar at Kyiv Center
-- \gset saves the INOUT result p_order_id into the psql variable :p_order_id
CALL app.create_order(1, 3, 1, 'dine_in', ARRAY[1, 10], ARRAY[2, 1]) \gset
SELECT o.order_id, o.status, oi.menu_item_id, oi.quantity, oi.price
FROM mvp.orders o JOIN mvp.order_items oi USING (order_id)
WHERE o.order_id = :p_order_id;

-- delivery without address -> the table CHECK rejects it
DO $$ DECLARE v INT; BEGIN
    CALL app.create_order(5, NULL, 7, 'delivery', ARRAY[4], ARRAY[1], NULL, v);
    RAISE EXCEPTION 'FAIL';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'OK rejected: delivery order without address';
END $$;

-- transaction demo: the 2nd dish does not exist -> NO half order stays
DO $$
DECLARE
    v_before BIGINT;
    v_after  BIGINT;
    v        INT;
BEGIN
    SELECT COUNT(*) INTO v_before FROM mvp.orders;
    BEGIN
        CALL app.create_order(1, 3, NULL, 'takeaway', ARRAY[2, 999], ARRAY[1, 1], NULL, v);
        RAISE EXCEPTION 'FAIL';
    EXCEPTION WHEN foreign_key_violation THEN
        RAISE NOTICE 'OK rejected: %', SQLERRM;
    END;
    SELECT COUNT(*) INTO v_after FROM mvp.orders;
    IF v_after <> v_before THEN RAISE EXCEPTION 'FAIL: half order left'; END IF;
    RAISE NOTICE 'OK rolled back: orders before = %, after = %', v_before, v_after;
END $$;

-- 5.7 app.book_table: table 5 at Kyiv Center, 4 seats
CALL app.book_table(1, 5, 2, '2026-12-31 18:00', 4);
SELECT reservation_id, table_number, reserved_from, reserved_to, party_size, status
FROM final.reservations WHERE location_id = 1 AND table_number = 5
ORDER BY reserved_from DESC LIMIT 1;

DO $$ DECLARE v INT; BEGIN
    CALL app.book_table(1, 5, 3, '2026-12-31 19:00', 2, INTERVAL '2 hours', v);  -- overlaps 18-20
    RAISE EXCEPTION 'FAIL';
EXCEPTION WHEN exclusion_violation THEN RAISE NOTICE 'OK rejected: %', SQLERRM;
END $$;

-- 5.8 app.get_location_report: Kyiv Center, November 2026
CALL app.get_location_report(1, '2026-11-01', '2026-11-30');
DO $$ DECLARE a BIGINT; b NUMERIC; c NUMERIC; BEGIN
    CALL app.get_location_report(999, '2026-11-01', '2026-11-30', a, b, c);
    RAISE EXCEPTION 'FAIL';
EXCEPTION WHEN no_data_found THEN RAISE NOTICE 'OK rejected: report for unknown location';
END $$;

-- 5.9 app.change_order_status + stock write-off
-- the order created in 5.6 (2 x Borscht) goes to the kitchen:
-- beetroot 22.50 - 2*0.130 = 22.24, cabbage 18.00 - 2*0.100 = 17.80
-- (potatoes are not kept in stock at Kyiv Center, so they are skipped)
SELECT i.name, b.quantity AS before_cooking
FROM mvp.basic_inventory b JOIN final.ingredients i USING (ingredient_id)
WHERE b.location_id = 1 AND b.ingredient_id IN (1, 2) ORDER BY i.name;

CALL app.change_order_status(:p_order_id, 'cooking');

SELECT i.name, b.quantity AS after_cooking
FROM mvp.basic_inventory b JOIN final.ingredients i USING (ingredient_id)
WHERE b.location_id = 1 AND b.ingredient_id IN (1, 2) ORDER BY i.name;

CALL app.change_order_status(:p_order_id, 'served');
CALL app.change_order_status(:p_order_id, 'paid');

DO $$ BEGIN
    CALL app.change_order_status(1, 'new');          -- order 1 is paid
    RAISE EXCEPTION 'FAIL';
EXCEPTION WHEN invalid_parameter_value THEN RAISE NOTICE 'OK rejected: %', SQLERRM;
END $$;

-- transaction demo: 100 x Borscht at Lviv Old Town (8.50 kg beetroot in stock)
-- -> not enough stock, the status stays 'new' and the stock is not touched
DO $$
DECLARE
    v_order INT;
    v_status VARCHAR;
BEGIN
    CALL app.create_order(3, 10, NULL, 'takeaway', ARRAY[1], ARRAY[100], NULL, v_order);
    BEGIN
        CALL app.change_order_status(v_order, 'cooking');
        RAISE EXCEPTION 'FAIL';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'OK rejected: %', SQLERRM;
    END;
    SELECT status INTO v_status FROM mvp.orders WHERE order_id = v_order;
    RAISE NOTICE 'OK rolled back: order % is still "%", beetroot at Lviv = %',
          v_order, v_status,
          (SELECT quantity FROM mvp.basic_inventory WHERE location_id = 3 AND ingredient_id = 1);
END $$;

-- 5.10 app.change_menu_price: Varenyky +10%  (150.00 -> 165.00)
CALL app.change_menu_price(2, 10);
SELECT name, price FROM mvp.menu_items WHERE menu_item_id = 2;

DO $$ BEGIN
    CALL app.change_menu_price(2, 1000);             -- typo protection
    RAISE EXCEPTION 'FAIL';
EXCEPTION WHEN invalid_parameter_value THEN RAISE NOTICE 'OK rejected: %', SQLERRM;
END $$;

DO $$ BEGIN
    -- Chicken Kyiv, cost 36.20: 240 -> 120 -> 60 is still above cost,
    -- the third cut to 30 would sell every portion at a loss
    CALL app.change_menu_price(4, -50);
    CALL app.change_menu_price(4, -50);
    CALL app.change_menu_price(4, -50);
    RAISE EXCEPTION 'FAIL';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'OK rejected: %', SQLERRM;
END $$;

ROLLBACK;   -- the demo data stays exactly as dml.sql left it

-- =====================================================================
-- 6. ACCESS (link to topic 11)
-- By default PostgreSQL gives EXECUTE on new functions/procedures to
-- PUBLIC. Take it away, then give it only to the roles that need it.
-- Routines are SECURITY INVOKER (default): they run with the caller's
-- table privileges, so a waiter cannot do through a procedure what the
-- tables do not allow (e.g. change_menu_price needs UPDATE on
-- menu_items, which restaurant_staff does not have).
-- Runs only if the roles of topic 11 exist.
-- =====================================================================
REVOKE EXECUTE ON ALL FUNCTIONS  IN SCHEMA app FROM PUBLIC;
REVOKE EXECUTE ON ALL PROCEDURES IN SCHEMA app FROM PUBLIC;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'restaurant_staff') THEN
        GRANT USAGE ON SCHEMA app TO restaurant_staff;
        GRANT EXECUTE ON FUNCTION app.order_total(INT),
                                  app.is_table_available(INT, INT, TIMESTAMPTZ, TIMESTAMPTZ),
                                  app.customer_info(INT)
              TO restaurant_staff;
        GRANT EXECUTE ON PROCEDURE app.create_order(INT, INT, INT, VARCHAR, INT[], INT[], VARCHAR, INT),
                                   app.book_table(INT, INT, INT, TIMESTAMPTZ, INT, INTERVAL, INT)
              TO restaurant_staff;
        RAISE NOTICE 'EXECUTE granted to restaurant_staff';
    ELSE
        RAISE NOTICE 'Roles of topic 11 not found, grants skipped';
    END IF;
END $$;

-- List of all routines of this script with their comments
SELECT p.proname AS routine,
       CASE p.prokind WHEN 'f' THEN 'function' WHEN 'p' THEN 'procedure' END AS kind,
       obj_description(p.oid, 'pg_proc') AS purpose
FROM pg_proc p
WHERE p.pronamespace = 'app'::regnamespace
ORDER BY kind, routine;
