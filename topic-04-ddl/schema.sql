-- =====================================================================
-- Restaurant Management System — DDL (PostgreSQL 14+)
-- Variant 3. Author: Andrii Voitovych (solo project)
--
-- Schemas:
--   mvp   — MVP tables. Part A creates them WITHOUT any reference to final.*,
--           so the MVP can be deployed and used on its own.
--   final — Final version. Part B creates the new tables and extends the MVP
--           tables with ALTER TABLE (customer_id, delivery, ingredient_id).
-- Run:  psql -U postgres -d restaurant -f schema.sql
-- The script is re-runnable: it drops and recreates both schemas.
-- WARNING: all data in mvp/final is lost on every run (dev/test use only).
--
-- Conventions:
--   * ids are GENERATED ALWAYS AS IDENTITY (SQL standard, blocks manual ids);
--   * moments in time are TIMESTAMPTZ (the chain works in one country now,
--     but timestamps stay correct if a location in another zone is added);
--   * events that last (reservations, shifts) are stored as start + end,
--     so overlaps can be forbidden by an exclusion constraint.
-- =====================================================================

-- btree_gist lets "=" on plain columns be combined with "&&" (range overlap)
-- in one exclusion constraint. It is a trusted extension (PG 13+).
CREATE EXTENSION IF NOT EXISTS btree_gist;

DROP SCHEMA IF EXISTS final CASCADE;
DROP SCHEMA IF EXISTS mvp CASCADE;
CREATE SCHEMA mvp;
CREATE SCHEMA final;

-- =====================================================================
-- PART A. MVP (independent of the final schema)
-- =====================================================================

-- MVP: restaurant locations of the chain.
-- Capacity is not stored: in Final it is SUM(seats) of final.restaurant_tables.
CREATE TABLE mvp.locations (
    location_id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name        VARCHAR(100) NOT NULL UNIQUE,
    address     VARCHAR(255) NOT NULL,
    phone       VARCHAR(30),
    email       VARCHAR(100) CHECK (email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
    status      VARCHAR(20) NOT NULL DEFAULT 'open'
                CHECK (status IN ('open', 'closed', 'renovation'))
);

-- MVP: menu items. Conscious choice: ONE shared menu and price for the whole chain.
-- If locations get different dishes/prices -> add final.location_menu_items.
-- Category is a fixed CHECK list; it becomes a dictionary table when categories
-- get their own attributes (sort order, description).
CREATE TABLE mvp.menu_items (
    menu_item_id      INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name              VARCHAR(100) NOT NULL UNIQUE,
    category          VARCHAR(30)  NOT NULL
                      CHECK (category IN ('appetizer', 'main', 'dessert', 'drink')),
    price             NUMERIC(8,2) NOT NULL CHECK (price > 0),  -- current selling price
    prep_time_minutes INT CHECK (prep_time_minutes > 0)
);

-- MVP: staff. Conscious restriction: a person works at exactly one location.
-- People are deactivated (is_active = false), not deleted: their orders and
-- shifts are history.
CREATE TABLE mvp.staff (
    staff_id    INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name        VARCHAR(100) NOT NULL,
    position    VARCHAR(30)  NOT NULL
                CHECK (position IN ('chef', 'server', 'manager')),
    location_id INT NOT NULL REFERENCES mvp.locations(location_id),
    is_active   BOOLEAN NOT NULL DEFAULT true,
    -- target for composite FKs: "this staff member works at this location"
    UNIQUE (staff_id, location_id)
);

-- MVP: stock per location, described by its own name + unit.
-- In Part B a row can instead point to the ingredient dictionary.
CREATE TABLE mvp.basic_inventory (
    basic_inventory_id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    location_id        INT NOT NULL REFERENCES mvp.locations(location_id),
    name               VARCHAR(100) NOT NULL,
    quantity           NUMERIC(10,2) NOT NULL CHECK (quantity >= 0),
    unit               VARCHAR(10) NOT NULL CHECK (unit IN ('kg', 'l', 'pcs')),
    UNIQUE (location_id, name)
);

-- MVP: orders (customer_id, 'delivery' and delivery_address are added in Part B)
CREATE TABLE mvp.orders (
    order_id    INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    location_id INT NOT NULL REFERENCES mvp.locations(location_id),
    staff_id    INT,  -- NULL = not assigned yet
    type        VARCHAR(20) NOT NULL,
    status      VARCHAR(20) NOT NULL DEFAULT 'new'
                CHECK (status IN ('new', 'cooking', 'served', 'paid', 'cancelled')),
    order_time  TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT orders_type_check CHECK (type IN ('dine_in', 'takeaway')),
    -- staff must work at the same location as the order;
    -- MATCH SIMPLE (default) skips the check when staff_id IS NULL.
    -- ON DELETE NO ACTION (default): staff with orders cannot be deleted, only deactivated.
    CONSTRAINT orders_staff_location_fk FOREIGN KEY (staff_id, location_id)
        REFERENCES mvp.staff (staff_id, location_id)
);

-- MVP: order lines — junction table orders M:N menu_items.
-- Natural composite PK, same style as final.menu_item_ingredients:
-- one line per dish, several portions = quantity.
CREATE TABLE mvp.order_items (
    -- CASCADE: an order line has no meaning without its order
    order_id      INT NOT NULL REFERENCES mvp.orders(order_id) ON DELETE CASCADE,
    menu_item_id  INT NOT NULL REFERENCES mvp.menu_items(menu_item_id),
    quantity      INT NOT NULL DEFAULT 1 CHECK (quantity > 0),
    -- price at the moment of order: a copy on purpose, the menu price can change later
    price         NUMERIC(8,2) NOT NULL CHECK (price > 0),
    PRIMARY KEY (order_id, menu_item_id)
);

-- =====================================================================
-- PART B. FINAL VERSION
-- =====================================================================

-- FINAL: customers (needed for reservations, feedback, delivery)
CREATE TABLE final.customers (
    customer_id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name        VARCHAR(100) NOT NULL,
    phone       VARCHAR(30)  UNIQUE,
    email       VARCHAR(100) UNIQUE CHECK (email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
    CHECK (phone IS NOT NULL OR email IS NOT NULL)  -- at least one contact
);

-- FINAL: ingredient suppliers
CREATE TABLE final.suppliers (
    supplier_id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name        VARCHAR(100) NOT NULL UNIQUE,
    phone       VARCHAR(30),
    email       VARCHAR(100) CHECK (email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
    address     VARCHAR(255)
);

-- FINAL: ingredients dictionary (suppliers are linked M:N below)
CREATE TABLE final.ingredients (
    ingredient_id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name          VARCHAR(100) NOT NULL UNIQUE,
    unit          VARCHAR(10)  NOT NULL CHECK (unit IN ('kg', 'l', 'pcs'))
);

-- FINAL: who sells which ingredient and for how much — suppliers M:N ingredients.
-- The price is a property of the pair, so it lives here.
CREATE TABLE final.supplier_ingredients (
    -- CASCADE both ways: an offer has no meaning without its supplier or ingredient
    supplier_id   INT NOT NULL REFERENCES final.suppliers(supplier_id) ON DELETE CASCADE,
    ingredient_id INT NOT NULL REFERENCES final.ingredients(ingredient_id) ON DELETE CASCADE,
    unit_price    NUMERIC(10,2) NOT NULL CHECK (unit_price > 0),  -- per 1 unit of the ingredient
    PRIMARY KEY (supplier_id, ingredient_id)
);

-- FINAL: recipes — junction table menu_items M:N ingredients.
-- Dish cost is NOT stored: SUM(amount * unit_price) over the recipe (see dml.sql).
CREATE TABLE final.menu_item_ingredients (
    -- CASCADE: a recipe line is part of the dish
    menu_item_id  INT NOT NULL REFERENCES mvp.menu_items(menu_item_id) ON DELETE CASCADE,
    -- NO ACTION: an ingredient used in recipes cannot be deleted
    ingredient_id INT NOT NULL REFERENCES final.ingredients(ingredient_id),
    amount        NUMERIC(8,3) NOT NULL CHECK (amount > 0),  -- per 1 portion, in ingredient unit
    PRIMARY KEY (menu_item_id, ingredient_id)
);

-- FINAL: extend MVP orders (MVP -> Final migration)
ALTER TABLE mvp.orders
    ADD COLUMN customer_id INT REFERENCES final.customers(customer_id);  -- NULL = anonymous guest
ALTER TABLE mvp.orders DROP CONSTRAINT orders_type_check;
ALTER TABLE mvp.orders ADD CONSTRAINT orders_type_check
    CHECK (type IN ('dine_in', 'takeaway', 'delivery'));
-- delivery needs an address; other order types must not have one.
-- The address belongs to the order, not to the customer (one customer, many addresses).
ALTER TABLE mvp.orders ADD COLUMN delivery_address VARCHAR(255);
ALTER TABLE mvp.orders ADD CONSTRAINT orders_delivery_address_check
    CHECK ((type = 'delivery') = (delivery_address IS NOT NULL));

-- FINAL: extend MVP inventory. Rule: a stock line is described EITHER by the
-- dictionary (ingredient_id, name and unit come from final.ingredients)
-- OR by its own name + unit (old MVP rows / items not in the dictionary).
-- Never both, so the two descriptions cannot disagree.
ALTER TABLE mvp.basic_inventory
    ADD COLUMN ingredient_id INT REFERENCES final.ingredients(ingredient_id),
    ALTER COLUMN name DROP NOT NULL,
    ALTER COLUMN unit DROP NOT NULL,
    ADD CONSTRAINT basic_inventory_one_description_check CHECK (
        (ingredient_id IS NOT NULL AND name IS NULL AND unit IS NULL)
     OR (ingredient_id IS NULL AND name IS NOT NULL AND unit IS NOT NULL)
    ),
    ADD CONSTRAINT basic_inventory_location_ingredient_key UNIQUE (location_id, ingredient_id);

-- FINAL: physical tables of each location ("seating arrangements")
CREATE TABLE final.restaurant_tables (
    location_id  INT NOT NULL REFERENCES mvp.locations(location_id),
    table_number INT NOT NULL CHECK (table_number > 0),
    seats        INT NOT NULL CHECK (seats BETWEEN 1 AND 20),
    PRIMARY KEY (location_id, table_number)
);

-- FINAL: table reservations, an interval [reserved_from, reserved_to)
CREATE TABLE final.reservations (
    reservation_id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    location_id    INT NOT NULL,
    table_number   INT NOT NULL,
    customer_id    INT NOT NULL REFERENCES final.customers(customer_id),
    reserved_from  TIMESTAMPTZ NOT NULL,
    reserved_to    TIMESTAMPTZ NOT NULL,
    party_size     INT NOT NULL CHECK (party_size BETWEEN 1 AND 20),
    status         VARCHAR(20) NOT NULL DEFAULT 'booked'
                   CHECK (status IN ('booked', 'seated', 'cancelled', 'no_show')),
    CHECK (reserved_to > reserved_from),
    -- the table must exist in this location
    FOREIGN KEY (location_id, table_number)
        REFERENCES final.restaurant_tables (location_id, table_number),
    -- no overlapping ACTIVE reservations of the same table:
    -- 19:00-21:00 and 19:30-21:30 conflict; cancelled / no_show rows stay
    -- for history and do not block the table
    CONSTRAINT reservations_no_overlap EXCLUDE USING gist (
        location_id WITH =,
        table_number WITH =,
        tstzrange(reserved_from, reserved_to) WITH &&
    ) WHERE (status IN ('booked', 'seated'))
);
-- Known limit: party_size <= restaurant_tables.seats compares two tables, so a CHECK
-- cannot express it; it will be a trigger in topic 12 (functions and procedures).

-- FINAL: one feedback per order. The customer is NOT stored here: it is
-- orders.customer_id (JOIN), so it cannot disagree with the order (3NF).
CREATE TABLE final.customer_feedback (
    feedback_id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    -- CASCADE: feedback is about this order and is meaningless without it
    order_id    INT NOT NULL UNIQUE REFERENCES mvp.orders(order_id) ON DELETE CASCADE,
    rating      INT NOT NULL CHECK (rating BETWEEN 1 AND 5),
    comment     TEXT,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- FINAL: staff shifts as an interval with full date and time,
-- so night shifts (18:00 -> 02:00 next day) are allowed.
CREATE TABLE final.shift_schedules (
    shift_id    INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    staff_id    INT NOT NULL,
    location_id INT NOT NULL,  -- checked by the composite FK below (staff -> location)
    shift_start TIMESTAMPTZ NOT NULL,
    shift_end   TIMESTAMPTZ NOT NULL,
    CHECK (shift_end > shift_start),
    CHECK (shift_end - shift_start <= INTERVAL '16 hours'),  -- sanity limit
    -- shift is at the location where the person works.
    -- RESTRICT: deleting a person must not silently erase their shift history;
    -- staff are deactivated (mvp.staff.is_active) instead.
    FOREIGN KEY (staff_id, location_id)
        REFERENCES mvp.staff (staff_id, location_id) ON DELETE RESTRICT,
    -- one person cannot have two overlapping shifts
    CONSTRAINT shift_schedules_no_overlap EXCLUDE USING gist (
        staff_id WITH =,
        tstzrange(shift_start, shift_end) WITH &&
    )
);

-- =====================================================================
-- INDEXES
-- PostgreSQL indexes PRIMARY KEY, UNIQUE and EXCLUDE automatically,
-- but NOT foreign keys — so FK columns used in JOINs get indexes here.
-- Covered already: order_items.order_id (first column of its PK),
-- menu_item_ingredients.menu_item_id, supplier_ingredients.supplier_id,
-- reservations (location_id, table_number) and shifts.staff_id (EXCLUDE indexes).
-- =====================================================================
CREATE INDEX idx_staff_location            ON mvp.staff (location_id);
CREATE INDEX idx_orders_location           ON mvp.orders (location_id);
CREATE INDEX idx_orders_staff              ON mvp.orders (staff_id);
CREATE INDEX idx_orders_customer           ON mvp.orders (customer_id);
CREATE INDEX idx_orders_time               ON mvp.orders (order_time);        -- daily revenue reports
CREATE INDEX idx_order_items_menu_item     ON mvp.order_items (menu_item_id);
CREATE INDEX idx_inventory_ingredient      ON mvp.basic_inventory (ingredient_id);
CREATE INDEX idx_supplier_ingr_ingredient  ON final.supplier_ingredients (ingredient_id);
CREATE INDEX idx_recipe_ingredient         ON final.menu_item_ingredients (ingredient_id);
CREATE INDEX idx_reservations_customer     ON final.reservations (customer_id);
CREATE INDEX idx_reservations_from         ON final.reservations (reserved_from);
CREATE INDEX idx_shifts_location_start     ON final.shift_schedules (location_id, shift_start);
