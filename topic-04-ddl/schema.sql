-- =====================================================================
-- Restaurant Management System — DDL (PostgreSQL 14+)
-- Variant 3. Author: Andrii Voitovych (solo project)
--
-- Schemas:
--   mvp   — MVP tables. Part A creates them WITHOUT any reference to final.*,
--           so the MVP can be deployed and used on its own.
--   final — Final version. Part B creates the new tables and extends the MVP
--           tables with ALTER TABLE (customer_id, ingredient_id, 'delivery').
-- Run:  psql -U postgres -d restaurant -f schema.sql
-- The script is re-runnable: it drops and recreates both schemas.
-- WARNING: all data in mvp/final is lost on every run (dev/test use only).
-- =====================================================================

DROP SCHEMA IF EXISTS final CASCADE;
DROP SCHEMA IF EXISTS mvp CASCADE;
CREATE SCHEMA mvp;
CREATE SCHEMA final;

-- =====================================================================
-- PART A. MVP (independent of the final schema)
-- =====================================================================

-- MVP: restaurant locations of the chain
CREATE TABLE mvp.locations (
    location_id     SERIAL PRIMARY KEY,
    name            VARCHAR(100) NOT NULL UNIQUE,
    address         VARCHAR(255) NOT NULL,
    contacts        VARCHAR(100),
    number_of_seats INT CHECK (number_of_seats >= 0),
    status          VARCHAR(20) NOT NULL DEFAULT 'open'
                    CHECK (status IN ('open', 'closed', 'renovation'))
);

-- MVP: menu items (shared menu for the whole chain)
CREATE TABLE mvp.menu_items (
    menu_item_id      SERIAL PRIMARY KEY,
    name              VARCHAR(100) NOT NULL UNIQUE,
    category          VARCHAR(30)  NOT NULL
                      CHECK (category IN ('appetizer', 'main', 'dessert', 'drink')),
    price             NUMERIC(8,2) NOT NULL CHECK (price > 0),  -- current price
    prep_time_minutes INT CHECK (prep_time_minutes > 0)
);

-- MVP: staff, each person works at one location
CREATE TABLE mvp.staff (
    staff_id    SERIAL PRIMARY KEY,
    name        VARCHAR(100) NOT NULL,
    position    VARCHAR(30)  NOT NULL
                CHECK (position IN ('chef', 'server', 'manager')),
    location_id INT NOT NULL REFERENCES mvp.locations(location_id),
    -- target for composite FKs: "this staff member works at this location"
    UNIQUE (staff_id, location_id)
);

-- MVP: stock per location (ingredient_id is added in Part B)
CREATE TABLE mvp.basic_inventory (
    basic_inventory_id SERIAL PRIMARY KEY,
    location_id        INT NOT NULL REFERENCES mvp.locations(location_id),
    name               VARCHAR(100) NOT NULL,
    quantity           NUMERIC(10,2) NOT NULL CHECK (quantity >= 0),
    unit               VARCHAR(10) NOT NULL CHECK (unit IN ('kg', 'l', 'pcs')),
    UNIQUE (location_id, name)
);

-- MVP: orders (customer_id and 'delivery' type are added in Part B)
CREATE TABLE mvp.orders (
    order_id    SERIAL PRIMARY KEY,
    location_id INT NOT NULL REFERENCES mvp.locations(location_id),
    staff_id    INT,  -- NULL = not assigned yet
    type        VARCHAR(20) NOT NULL,
    status      VARCHAR(20) NOT NULL DEFAULT 'new'
                CHECK (status IN ('new', 'cooking', 'served', 'paid', 'cancelled')),
    order_time  TIMESTAMP NOT NULL DEFAULT now(),
    CONSTRAINT orders_type_check CHECK (type IN ('dine_in', 'takeaway')),
    -- staff must work at the same location as the order;
    -- MATCH SIMPLE (default) skips the check when staff_id IS NULL
    CONSTRAINT orders_staff_location_fk FOREIGN KEY (staff_id, location_id)
        REFERENCES mvp.staff (staff_id, location_id)
);

-- MVP: order lines — junction table orders M:N menu_items
CREATE TABLE mvp.order_items (
    order_item_id SERIAL PRIMARY KEY,
    order_id      INT NOT NULL REFERENCES mvp.orders(order_id) ON DELETE CASCADE,
    menu_item_id  INT NOT NULL REFERENCES mvp.menu_items(menu_item_id),
    quantity      INT NOT NULL DEFAULT 1 CHECK (quantity > 0),
    -- price at the moment of order: a copy on purpose, the menu price can change later
    price         NUMERIC(8,2) NOT NULL CHECK (price > 0),
    UNIQUE (order_id, menu_item_id)  -- one line per dish, several portions = quantity
);

-- =====================================================================
-- PART B. FINAL VERSION
-- =====================================================================

-- FINAL: customers (needed for reservations, feedback, delivery)
CREATE TABLE final.customers (
    customer_id SERIAL PRIMARY KEY,
    name        VARCHAR(100) NOT NULL,
    phone       VARCHAR(20)  UNIQUE,
    email       VARCHAR(100) UNIQUE CHECK (email LIKE '%_@_%'),
    CHECK (phone IS NOT NULL OR email IS NOT NULL)  -- at least one contact
);

-- FINAL: ingredient suppliers
CREATE TABLE final.suppliers (
    supplier_id SERIAL PRIMARY KEY,
    name        VARCHAR(100) NOT NULL UNIQUE,
    phone       VARCHAR(20),
    email       VARCHAR(100),
    address     VARCHAR(255)
);

-- FINAL: ingredients dictionary
CREATE TABLE final.ingredients (
    ingredient_id SERIAL PRIMARY KEY,
    name          VARCHAR(100) NOT NULL UNIQUE,
    unit          VARCHAR(10)  NOT NULL CHECK (unit IN ('kg', 'l', 'pcs')),
    supplier_id   INT REFERENCES final.suppliers(supplier_id) ON DELETE SET NULL
);

-- FINAL: recipes — junction table menu_items M:N ingredients
CREATE TABLE final.menu_item_ingredients (
    menu_item_id  INT NOT NULL REFERENCES mvp.menu_items(menu_item_id) ON DELETE CASCADE,
    ingredient_id INT NOT NULL REFERENCES final.ingredients(ingredient_id),
    amount        NUMERIC(8,3) NOT NULL CHECK (amount > 0),  -- per 1 portion
    PRIMARY KEY (menu_item_id, ingredient_id)
);

-- FINAL: extend MVP tables (MVP -> Final migration)
ALTER TABLE mvp.orders
    ADD COLUMN customer_id INT REFERENCES final.customers(customer_id);  -- NULL = anonymous guest
ALTER TABLE mvp.orders DROP CONSTRAINT orders_type_check;
ALTER TABLE mvp.orders ADD CONSTRAINT orders_type_check
    CHECK (type IN ('dine_in', 'takeaway', 'delivery'));
-- delivery needs an address; other order types must not have one
ALTER TABLE mvp.orders ADD COLUMN delivery_address VARCHAR(255);
ALTER TABLE mvp.orders ADD CONSTRAINT orders_delivery_address_check
    CHECK ((type = 'delivery') = (delivery_address IS NOT NULL));

ALTER TABLE mvp.basic_inventory
    ADD COLUMN ingredient_id INT REFERENCES final.ingredients(ingredient_id);  -- link to dictionary
-- name stays for MVP rows without a dictionary link; one stock line per ingredient per location
ALTER TABLE mvp.basic_inventory
    ADD CONSTRAINT basic_inventory_location_ingredient_key UNIQUE (location_id, ingredient_id);

-- FINAL: table reservations
CREATE TABLE final.reservations (
    reservation_id   SERIAL PRIMARY KEY,
    location_id      INT NOT NULL REFERENCES mvp.locations(location_id),
    customer_id      INT NOT NULL REFERENCES final.customers(customer_id),
    table_number     INT NOT NULL CHECK (table_number > 0),
    reservation_time TIMESTAMP NOT NULL,
    party_size       INT NOT NULL CHECK (party_size BETWEEN 1 AND 20),
    status           VARCHAR(20) NOT NULL DEFAULT 'booked'
                     CHECK (status IN ('booked', 'seated', 'cancelled', 'no_show'))
);
-- no double booking, but only among ACTIVE reservations:
-- a cancelled / no_show row keeps its history and does not block the slot
CREATE UNIQUE INDEX idx_reservations_active_slot
    ON final.reservations (location_id, table_number, reservation_time)
    WHERE status IN ('booked', 'seated');

-- FINAL: one feedback per order
CREATE TABLE final.customer_feedback (
    feedback_id SERIAL PRIMARY KEY,
    order_id    INT NOT NULL UNIQUE REFERENCES mvp.orders(order_id) ON DELETE CASCADE,
    customer_id INT REFERENCES final.customers(customer_id),
    rating      INT NOT NULL CHECK (rating BETWEEN 1 AND 5),
    comment     TEXT,
    created_at  TIMESTAMP NOT NULL DEFAULT now()
);

-- FINAL: staff shifts, one shift per person per day
CREATE TABLE final.shift_schedules (
    shift_id    SERIAL PRIMARY KEY,
    staff_id    INT NOT NULL,
    location_id INT NOT NULL,  -- checked by the composite FK below (staff -> location)
    shift_date  DATE NOT NULL,
    start_time  TIME NOT NULL,
    end_time    TIME NOT NULL,
    CHECK (end_time > start_time),
    UNIQUE (staff_id, shift_date),
    -- shift must be at the location where the person works
    FOREIGN KEY (staff_id, location_id)
        REFERENCES mvp.staff (staff_id, location_id) ON DELETE CASCADE
);

-- =====================================================================
-- INDEXES
-- PostgreSQL indexes PRIMARY KEY and UNIQUE automatically,
-- but NOT foreign keys — so FK columns used in JOINs get indexes here.
-- (order_items.order_id is covered by UNIQUE (order_id, menu_item_id))
-- =====================================================================
CREATE INDEX idx_staff_location            ON mvp.staff (location_id);
CREATE INDEX idx_orders_location           ON mvp.orders (location_id);
CREATE INDEX idx_orders_staff              ON mvp.orders (staff_id);
CREATE INDEX idx_orders_customer           ON mvp.orders (customer_id);
CREATE INDEX idx_orders_time               ON mvp.orders (order_time);        -- daily revenue reports
CREATE INDEX idx_order_items_menu_item     ON mvp.order_items (menu_item_id);
CREATE INDEX idx_inventory_ingredient      ON mvp.basic_inventory (ingredient_id);
CREATE INDEX idx_ingredients_supplier      ON final.ingredients (supplier_id);
CREATE INDEX idx_recipe_ingredient         ON final.menu_item_ingredients (ingredient_id);
CREATE INDEX idx_reservations_customer     ON final.reservations (customer_id);
CREATE INDEX idx_reservations_time         ON final.reservations (reservation_time);
CREATE INDEX idx_feedback_customer         ON final.customer_feedback (customer_id);
CREATE INDEX idx_shifts_location_date      ON final.shift_schedules (location_id, shift_date);
