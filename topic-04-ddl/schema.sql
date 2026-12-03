-- =====================================================================
-- Restaurant Management System — DDL (PostgreSQL 14+)
-- Variant 3. Author: Andrii Voitovych (solo project)
--
-- Schemas:
--   mvp   — MVP tables
--   final — Final version tables
-- Run:  psql -U postgres -d restaurant -f schema.sql
-- The script is re-runnable: it drops and recreates both schemas.
-- =====================================================================

DROP SCHEMA IF EXISTS final CASCADE;
DROP SCHEMA IF EXISTS mvp CASCADE;
CREATE SCHEMA mvp;
CREATE SCHEMA final;

-- =====================================================================
-- 1. REFERENCE TABLES (no foreign keys)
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
    price             NUMERIC(8,2) NOT NULL CHECK (price > 0),
    prep_time_minutes INT CHECK (prep_time_minutes > 0)
);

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

-- =====================================================================
-- 2. CORE ENTITIES
-- =====================================================================

-- MVP: staff, each person works at one location
CREATE TABLE mvp.staff (
    staff_id    SERIAL PRIMARY KEY,
    name        VARCHAR(100) NOT NULL,
    position    VARCHAR(30)  NOT NULL
                CHECK (position IN ('chef', 'server', 'manager')),
    location_id INT NOT NULL REFERENCES mvp.locations(location_id)
);

-- FINAL: ingredients dictionary
CREATE TABLE final.ingredients (
    ingredient_id SERIAL PRIMARY KEY,
    name          VARCHAR(100) NOT NULL UNIQUE,
    unit          VARCHAR(10)  NOT NULL CHECK (unit IN ('kg', 'l', 'pcs')),
    supplier_id   INT REFERENCES final.suppliers(supplier_id) ON DELETE SET NULL
);

-- MVP: stock per location (ingredient_id is a Final-version column)
CREATE TABLE mvp.basic_inventory (
    basic_inventory_id SERIAL PRIMARY KEY,
    location_id        INT NOT NULL REFERENCES mvp.locations(location_id),
    ingredient_id      INT REFERENCES final.ingredients(ingredient_id),  -- FINAL
    name               VARCHAR(100) NOT NULL,
    quantity           NUMERIC(10,2) NOT NULL CHECK (quantity >= 0),
    unit               VARCHAR(10) NOT NULL CHECK (unit IN ('kg', 'l', 'pcs')),
    UNIQUE (location_id, name)
);

-- FINAL: recipes — junction table menu_items M:N ingredients
CREATE TABLE final.menu_item_ingredients (
    menu_item_id  INT NOT NULL REFERENCES mvp.menu_items(menu_item_id) ON DELETE CASCADE,
    ingredient_id INT NOT NULL REFERENCES final.ingredients(ingredient_id),
    amount        NUMERIC(8,3) NOT NULL CHECK (amount > 0),  -- per 1 portion
    PRIMARY KEY (menu_item_id, ingredient_id)
);

-- =====================================================================
-- 3. TRANSACTIONAL TABLES
-- =====================================================================

-- MVP: orders (customer_id and 'delivery' type are Final-version features)
CREATE TABLE mvp.orders (
    order_id    SERIAL PRIMARY KEY,
    location_id INT NOT NULL REFERENCES mvp.locations(location_id),
    staff_id    INT REFERENCES mvp.staff(staff_id),
    customer_id INT REFERENCES final.customers(customer_id),  -- FINAL, NULL = anonymous guest
    type        VARCHAR(20) NOT NULL
                CHECK (type IN ('dine_in', 'takeaway', 'delivery')),
    status      VARCHAR(20) NOT NULL DEFAULT 'new'
                CHECK (status IN ('new', 'cooking', 'served', 'paid', 'cancelled')),
    order_time  TIMESTAMP NOT NULL DEFAULT now()
);

-- MVP: order lines — junction table orders M:N menu_items
CREATE TABLE mvp.order_items (
    order_item_id SERIAL PRIMARY KEY,
    order_id      INT NOT NULL REFERENCES mvp.orders(order_id) ON DELETE CASCADE,
    menu_item_id  INT NOT NULL REFERENCES mvp.menu_items(menu_item_id),
    quantity      INT NOT NULL DEFAULT 1 CHECK (quantity > 0),
    price         NUMERIC(8,2) NOT NULL CHECK (price > 0)  -- price at the moment of order
);

-- FINAL: table reservations
CREATE TABLE final.reservations (
    reservation_id   SERIAL PRIMARY KEY,
    location_id      INT NOT NULL REFERENCES mvp.locations(location_id),
    customer_id      INT NOT NULL REFERENCES final.customers(customer_id),
    table_number     INT NOT NULL CHECK (table_number > 0),
    reservation_time TIMESTAMP NOT NULL,
    party_size       INT NOT NULL CHECK (party_size BETWEEN 1 AND 20),
    status           VARCHAR(20) NOT NULL DEFAULT 'booked'
                     CHECK (status IN ('booked', 'seated', 'cancelled', 'no_show')),
    UNIQUE (location_id, table_number, reservation_time)  -- no double booking
);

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
    staff_id    INT NOT NULL REFERENCES mvp.staff(staff_id) ON DELETE CASCADE,
    location_id INT NOT NULL REFERENCES mvp.locations(location_id),
    shift_date  DATE NOT NULL,
    start_time  TIME NOT NULL,
    end_time    TIME NOT NULL,
    CHECK (end_time > start_time),
    UNIQUE (staff_id, shift_date)
);

-- =====================================================================
-- 4. INDEXES
-- PostgreSQL indexes PRIMARY KEY and UNIQUE automatically,
-- but NOT foreign keys — so FK columns used in JOINs get indexes here.
-- =====================================================================
CREATE INDEX idx_staff_location            ON mvp.staff (location_id);
CREATE INDEX idx_orders_location           ON mvp.orders (location_id);
CREATE INDEX idx_orders_staff              ON mvp.orders (staff_id);
CREATE INDEX idx_orders_customer           ON mvp.orders (customer_id);
CREATE INDEX idx_orders_time               ON mvp.orders (order_time);
CREATE INDEX idx_order_items_order         ON mvp.order_items (order_id);
CREATE INDEX idx_order_items_menu_item     ON mvp.order_items (menu_item_id);
CREATE INDEX idx_inventory_ingredient      ON mvp.basic_inventory (ingredient_id);
CREATE INDEX idx_ingredients_supplier      ON final.ingredients (supplier_id);
CREATE INDEX idx_recipe_ingredient         ON final.menu_item_ingredients (ingredient_id);
CREATE INDEX idx_reservations_customer     ON final.reservations (customer_id);
CREATE INDEX idx_reservations_time         ON final.reservations (reservation_time);
CREATE INDEX idx_feedback_customer         ON final.customer_feedback (customer_id);
CREATE INDEX idx_shifts_location_date      ON final.shift_schedules (location_id, shift_date);
