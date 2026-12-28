-- =====================================================================
-- Restaurant Management System — DML (PostgreSQL 14+)
-- Variant 3. Author: Andrii Voitovych (solo project)
-- Run AFTER schema.sql:
--   psql -U postgres -d restaurant -f dml.sql
-- Re-run: run schema.sql again first. It drops and recreates both schemas,
-- so dml.sql always starts from empty tables and the fixed ids below are valid.
-- Protection against a re-run without schema.sql: ON_ERROR_STOP makes psql
-- stop at the first error (the first INSERT hits a UNIQUE key and fails),
-- so sections 4-5 (price +10%, stock write-off) are NOT applied twice.
-- All personal data is fictional (example.com emails, fake phones).
-- =====================================================================

\set ON_ERROR_STOP on

-- all literal times below are local time of the chain
SET timezone = 'Europe/Kyiv';

BEGIN;

-- =====================================================================
-- 1. REFERENCE DATA
-- =====================================================================

INSERT INTO mvp.locations (name, address, phone, email, status) VALUES
  ('Kyiv Center',      'Khreshchatyk St 1, Kyiv',        '+380440000001', 'kyiv.center@restaurant.example.com', 'open'),
  ('Kyiv Podil',       'Sahaidachnoho St 12, Kyiv',      '+380440000002', 'kyiv.podil@restaurant.example.com',  'open'),
  ('Lviv Old Town',    'Rynok Sq 5, Lviv',               '+380320000001', 'lviv.old@restaurant.example.com',    'open'),
  ('Lviv Railway',     'Dvirtseva Sq 1, Lviv',           '+380320000002', NULL,                                 'open'),
  ('Odesa Port',       'Derybasivska St 10, Odesa',      '+380480000001', 'odesa@restaurant.example.com',       'open'),
  ('Kharkiv Center',   'Sumska St 20, Kharkiv',          '+380570000001', 'kharkiv@restaurant.example.com',     'renovation'),
  ('Dnipro Embankment','Naberezhna St 7, Dnipro',        '+380560000001', 'dnipro@restaurant.example.com',      'open'),
  ('Vinnytsia Square', 'Soborna St 33, Vinnytsia',       '+380430000001', NULL,                                 'open'),
  ('Ivano-Frankivsk',  'Nezalezhnosti St 4, I-Frankivsk','+380340000001', 'if@restaurant.example.com',          'open'),
  ('Uzhhorod Castle',  'Kapitulna St 2, Uzhhorod',       '+380310000001', NULL,                                 'closed');

-- one shared menu for the whole chain (conscious design choice, see DBML)
INSERT INTO mvp.menu_items (name, category, price, prep_time_minutes) VALUES
  ('Borscht',          'main',      180.00, 15),
  ('Varenyky',         'main',      150.00, 12),
  ('Holubtsi',         'main',      170.00, 20),
  ('Chicken Kyiv',     'main',      240.00, 25),
  ('Salo with bread',  'appetizer',  90.00,  5),
  ('Herring salad',    'appetizer', 110.00,  7),
  ('Deruny',           'appetizer', 120.00, 15),
  ('Syrnyky',          'dessert',   120.00, 10),
  ('Honey cake',       'dessert',   130.00,  3),
  ('Uzvar',            'drink',      50.00,  2),
  ('Kvass',            'drink',      60.00,  1);

INSERT INTO final.customers (name, phone, email) VALUES
  ('Customer A. One',   '+380500000001', 'c1@example.com'),
  ('Customer B. Two',   '+380500000002', NULL),
  ('Customer C. Three', NULL,            'c3@example.com'),
  ('Customer D. Four',  '+380500000004', 'c4@example.com'),
  ('Customer E. Five',  '+380500000005', NULL),
  ('Customer F. Six',   '+380500000006', 'c6@example.com'),
  ('Customer G. Seven', NULL,            'c7@example.com'),
  ('Customer H. Eight', '+380500000008', 'c8@example.com'),
  ('Customer I. Nine',  '+380500000009', NULL),
  ('Customer J. Ten',   '+380500000010', 'c10@example.com');

INSERT INTO final.suppliers (name, phone, email, address) VALUES
  ('Farm Fresh LLC',     '+380441000001', 'sales@farmfresh.example.com',  'Kyiv region'),
  ('Dairy West',         '+380321000001', 'orders@dairywest.example.com', 'Lviv region'),
  ('Meat Market UA',     '+380441000002', 'meat@market.example.com',      'Kyiv'),
  ('Black Sea Fish',     '+380481000001', 'fish@blacksea.example.com',    'Odesa'),
  ('Mill & Grain',       '+380561000001', 'mill@grain.example.com',       'Dnipro'),
  ('Green Garden',       '+380431000001', 'green@garden.example.com',     'Vinnytsia'),
  ('Bee Honey Co',       '+380341000001', 'bee@honey.example.com',        'Ivano-Frankivsk'),
  ('Spice Route',        '+380571000001', 'spice@route.example.com',      'Kharkiv'),
  ('Fruit Valley',       '+380311000001', 'fruit@valley.example.com',     'Uzhhorod'),
  ('Oil Press',          '+380441000003', 'oil@press.example.com',        'Poltava');

-- =====================================================================
-- 2. CORE ENTITIES
-- =====================================================================

INSERT INTO mvp.staff (name, position, location_id) VALUES
  ('Staff Manager 1', 'manager', 1),
  ('Staff Chef 1',    'chef',    1),
  ('Staff Server 1',  'server',  1),
  ('Staff Server 2',  'server',  1),
  ('Staff Manager 2', 'manager', 2),
  ('Staff Chef 2',    'chef',    2),
  ('Staff Server 3',  'server',  2),
  ('Staff Manager 3', 'manager', 3),
  ('Staff Chef 3',    'chef',    3),
  ('Staff Server 4',  'server',  3),
  ('Staff Chef 4',    'chef',    5),
  ('Staff Server 5',  'server',  5);

INSERT INTO final.ingredients (name, unit) VALUES
  ('Beetroot',        'kg'),
  ('Cabbage',         'kg'),
  ('Potatoes',        'kg'),
  ('Flour',           'kg'),
  ('Cottage cheese',  'kg'),
  ('Milk',            'l'),
  ('Pork',            'kg'),
  ('Chicken fillet',  'kg'),
  ('Herring',         'kg'),
  ('Honey',           'kg'),
  ('Eggs',            'pcs'),
  ('Dried fruit',     'kg'),
  ('Pork fat (salo)', 'kg'),
  ('Rye bread',       'kg');

-- one ingredient can be bought from several suppliers at different prices (M:N)
INSERT INTO final.supplier_ingredients (supplier_id, ingredient_id, unit_price) VALUES
  (1, 1,  12.50), (6, 1,  11.80),   -- Beetroot: two suppliers
  (1, 2,   9.00), (6, 2,   8.50),   -- Cabbage: two suppliers
  (6, 3,   8.00),
  (5, 4,  15.00), (10, 4, 14.20),   -- Flour: two suppliers
  (2, 5, 120.00),
  (2, 6,  32.00),
  (3, 7, 180.00),
  (3, 8, 160.00),
  (4, 9, 140.00),
  (7, 10, 250.00),
  (1, 11,   4.50), (2, 11,  4.20),  -- Eggs: two suppliers
  (9, 12,  95.00),
  (3, 13, 150.00),
  (5, 14,  40.00);

-- stock lines linked to the dictionary: name and unit come from final.ingredients
INSERT INTO mvp.basic_inventory (location_id, ingredient_id, quantity) VALUES
  (1, 1,   25.00),
  (1, 2,   18.00),
  (1, 4,   40.00),
  (1, 11, 120.00),
  (2, 3,   30.00),
  (2, 8,   12.00),
  (3, 1,    8.50),
  (3, 6,   12.00),
  (3, 5,    6.00),
  (5, 9,    7.00),
  (5, 10,   4.00);
-- a stock item that is not an ingredient: described by its own name + unit
INSERT INTO mvp.basic_inventory (location_id, name, quantity, unit) VALUES
  (2, 'Paper napkins', 500, 'pcs');

INSERT INTO final.menu_item_ingredients (menu_item_id, ingredient_id, amount) VALUES
  (1, 1, 0.150), (1, 2, 0.100), (1, 3, 0.080),   -- Borscht
  (2, 4, 0.120), (2, 3, 0.100),                  -- Varenyky
  (3, 2, 0.200), (3, 7, 0.100),                  -- Holubtsi
  (4, 8, 0.200), (4, 11, 1.000),                 -- Chicken Kyiv
  (6, 9, 0.080),                                 -- Herring salad
  (7, 3, 0.250), (7, 11, 1.000),                 -- Deruny
  (8, 5, 0.150), (8, 4, 0.030),                  -- Syrnyky
  (9, 10, 0.040), (9, 4, 0.060),                 -- Honey cake
  (10, 12, 0.050),                               -- Uzvar
  (5, 13, 0.080), (5, 14, 0.050),                -- Salo with bread
  (11, 14, 0.030), (11, 10, 0.005);              -- Kvass (rye bread + honey)

-- physical tables of each location
INSERT INTO final.restaurant_tables (location_id, table_number, seats) VALUES
  (1, 1, 2), (1, 2, 2), (1, 5, 4), (1, 8, 6),
  (2, 1, 2), (2, 7, 6),
  (3, 1, 4), (3, 4, 4),
  (5, 3, 2), (5, 10, 8),
  (7, 6, 12),
  (8, 3, 4);

-- =====================================================================
-- 3. TRANSACTIONAL DATA
-- =====================================================================

INSERT INTO mvp.orders (location_id, staff_id, customer_id, type, status, order_time, delivery_address) VALUES
  (1, 3,    1,    'dine_in',  'paid',      '2026-11-20 12:15', NULL),
  (1, 4,    NULL, 'takeaway', 'paid',      '2026-11-20 13:05', NULL),
  (1, 3,    4,    'dine_in',  'paid',      '2026-11-21 19:30', NULL),
  (2, 7,    2,    'dine_in',  'paid',      '2026-11-21 20:10', NULL),
  (2, NULL, 5,    'delivery', 'paid',      '2026-11-22 18:45', 'Shevchenka Ave 3, Kyiv'),
  (3, 10,   3,    'dine_in',  'served',    '2026-11-22 14:00', NULL),
  (3, 10,   NULL, 'takeaway', 'cancelled', '2026-11-23 09:20', NULL),
  (5, 12,   6,    'dine_in',  'paid',      '2026-11-23 21:00', NULL),
  (5, NULL, 7,    'delivery', 'cooking',   '2026-11-24 12:40', 'Frantsuzkyi Blvd 15, Odesa'),
  (1, 4,    8,    'dine_in',  'new',       '2026-11-24 13:10', NULL),
  (2, 7,    NULL, 'takeaway', 'paid',      '2026-11-24 16:55', NULL),
  (3, 10,   9,    'dine_in',  'paid',      '2026-11-25 19:15', NULL);

-- price is copied from the menu at the moment of order
INSERT INTO mvp.order_items (order_id, menu_item_id, quantity, price) VALUES
  (1, 1, 2, 180.00), (1, 10, 2, 50.00),
  (2, 2, 1, 150.00),
  (3, 4, 1, 240.00), (3, 5, 1, 90.00), (3, 11, 2, 60.00),
  (4, 1, 1, 180.00), (4, 8, 1, 120.00),
  (5, 3, 2, 170.00),
  (6, 7, 1, 120.00), (6, 9, 1, 130.00),
  (7, 2, 1, 150.00),
  (8, 6, 2, 110.00), (8, 1, 2, 180.00),
  (9, 4, 1, 240.00),
  (10, 8, 3, 120.00), (10, 10, 1, 50.00),
  (11, 9, 2, 130.00),
  (12, 3, 1, 170.00), (12, 10, 1, 50.00);

-- a reservation is an interval: from .. to (usually 2 hours)
INSERT INTO final.reservations (location_id, table_number, customer_id, reserved_from, reserved_to, party_size, status) VALUES
  (1, 5,  1,  '2026-12-05 19:00', '2026-12-05 21:00', 4,  'booked'),
  (1, 2,  4,  '2026-12-05 19:00', '2026-12-05 21:00', 2,  'booked'),
  (2, 7,  2,  '2026-12-06 18:30', '2026-12-06 20:30', 6,  'booked'),
  (3, 1,  3,  '2026-12-06 20:00', '2026-12-06 22:00', 2,  'booked'),
  (3, 4,  6,  '2026-11-22 13:30', '2026-11-22 15:00', 3,  'seated'),
  (5, 10, 7,  '2026-12-07 21:00', '2026-12-07 23:00', 8,  'booked'),
  (5, 3,  8,  '2026-11-23 20:30', '2026-11-23 22:00', 2,  'no_show'),
  (1, 8,  9,  '2026-12-08 12:00', '2026-12-08 14:00', 5,  'booked'),
  (2, 1,  10, '2026-12-08 13:00', '2026-12-08 14:30', 2,  'cancelled'),
  (7, 6,  5,  '2026-12-09 19:30', '2026-12-09 22:30', 12, 'booked'),
  (8, 3,  1,  '2026-12-10 18:00', '2026-12-10 20:00', 4,  'booked');

-- the customer of a feedback is taken from its order (JOIN), not stored twice.
-- created_at is set explicitly: a feedback is written some time AFTER its
-- order, not at the moment this script runs (the DEFAULT now() is for the app).
-- Order 9 is still 'cooking' here, so its feedback is added in section 4,
-- after the order is delivered. Order 10 is 'new' and has no feedback yet.
INSERT INTO final.customer_feedback (order_id, rating, comment, created_at) VALUES
  (1,  5, 'Best borscht in town',                    '2026-11-20 14:00'),
  (2,  4, 'Quick takeaway',                          '2026-11-20 15:30'),
  (3,  5, 'Chicken Kyiv was perfect',                '2026-11-21 22:10'),
  (4,  4, 'Cozy place',                              '2026-11-22 10:00'),
  (5,  3, 'Delivery was 20 minutes late',            '2026-11-22 20:30'),
  (6,  4, NULL,                                      '2026-11-22 16:00'),
  (7,  1, 'Order was cancelled without explanation', '2026-11-23 10:00'),
  (8,  5, 'Great herring salad',                     '2026-11-23 23:15'),
  (11, 4, 'Honey cake is great',                     '2026-11-24 18:00'),
  (12, 5, 'Holubtsi like at grandma''s',             '2026-11-25 21:40');

-- shifts are full start/end timestamps, so a night shift is allowed
INSERT INTO final.shift_schedules (staff_id, location_id, shift_start, shift_end) VALUES
  (1,  1, '2026-12-01 09:00', '2026-12-01 18:00'),
  (2,  1, '2026-12-01 08:00', '2026-12-01 16:00'),
  (3,  1, '2026-12-01 12:00', '2026-12-01 22:00'),
  (4,  1, '2026-12-02 12:00', '2026-12-02 22:00'),
  (5,  2, '2026-12-01 09:00', '2026-12-01 18:00'),
  (6,  2, '2026-12-01 08:00', '2026-12-01 16:00'),
  (7,  2, '2026-12-01 14:00', '2026-12-01 23:00'),
  (7,  2, '2026-12-02 18:00', '2026-12-03 02:00'),   -- night shift across midnight
  (8,  3, '2026-12-01 09:00', '2026-12-01 18:00'),
  (9,  3, '2026-12-01 08:00', '2026-12-01 16:00'),
  (10, 3, '2026-12-01 12:00', '2026-12-01 22:00'),
  (11, 5, '2026-12-01 10:00', '2026-12-01 20:00'),
  (12, 5, '2026-12-01 12:00', '2026-12-01 23:00');

COMMIT;

-- =====================================================================
-- 4. UPDATE SCENARIOS
-- =====================================================================

-- Order lifecycle: delivery order 9 left the kitchen and reached the guest
UPDATE mvp.orders SET status = 'served' WHERE order_id = 9 AND status = 'cooking';
-- only now the guest can rate it
INSERT INTO final.customer_feedback (order_id, rating, comment, created_at)
VALUES (9, 2, 'Food arrived cold', '2026-11-24 13:50');

-- Guest at table asked for one more portion: order 10 is still 'new'
UPDATE mvp.order_items SET quantity = quantity + 1
WHERE order_id = 10 AND menu_item_id = 10
  AND order_id IN (SELECT order_id FROM mvp.orders WHERE status = 'new');

-- Chef changed the recipe: less beetroot in borscht
UPDATE final.menu_item_ingredients SET amount = 0.130
WHERE menu_item_id = 1 AND ingredient_id = 1;

-- Price change in the menu: old orders keep their price in order_items
UPDATE mvp.menu_items SET price = price * 1.10 WHERE name = 'Borscht';
-- check: menu price is now 198.00, order lines still show 180.00
SELECT m.name, m.price AS menu_price, oi.order_id, oi.price AS order_price
FROM mvp.order_items oi JOIN mvp.menu_items m USING (menu_item_id)
WHERE m.name = 'Borscht';

-- Kitchen used ingredients: decrease stock of beetroot at Kyiv Center
UPDATE mvp.basic_inventory SET quantity = quantity - 2.5
WHERE location_id = 1 AND ingredient_id = 1;

-- Supplier raised the price of beetroot
UPDATE final.supplier_ingredients SET unit_price = 13.20
WHERE supplier_id = 1 AND ingredient_id = 1;

-- Location reopened after renovation
UPDATE mvp.locations SET status = 'open' WHERE name = 'Kharkiv Center';

-- Guest arrived: reservation is now seated
UPDATE final.reservations SET status = 'seated'
WHERE location_id = 1 AND table_number = 5 AND reserved_from = '2026-12-05 19:00';

-- Customer cancelled a reservation: the row stays for history (until the
-- archive cleanup in section 5), and the same table/time can be booked again (exclusion ignores cancelled rows)
UPDATE final.reservations SET status = 'cancelled'
WHERE location_id = 3 AND table_number = 1 AND reserved_from = '2026-12-06 20:00';
INSERT INTO final.reservations (location_id, table_number, customer_id, reserved_from, reserved_to, party_size, status)
VALUES (3, 1, 2, '2026-12-06 20:00', '2026-12-06 22:00', 3, 'booked');

-- Shift extended by 2 hours
UPDATE final.shift_schedules SET shift_end = '2026-12-01 20:00'
WHERE staff_id = 1 AND shift_start = '2026-12-01 09:00';

-- Customer added an email
UPDATE final.customers SET email = 'c2@example.com' WHERE phone = '+380500000002';

-- A chef left the company: deactivated, not deleted (shift history stays)
UPDATE mvp.staff SET is_active = false WHERE staff_id = 11;

-- =====================================================================
-- 5. DELETE SCENARIOS
-- =====================================================================

-- Guest removed one item from an order that is not cooked yet
-- (order 10 is still 'new' and keeps its other line, Uzvar)
DELETE FROM mvp.order_items
WHERE order_id = 10 AND menu_item_id = 8
  AND order_id IN (SELECT order_id FROM mvp.orders WHERE status = 'new');

-- Archive cleanup: cancelled reservations are kept for history for some time,
-- then old ones are removed. Cut-off date: everything before 2026-12-07.
-- Removes the cancelled booking of 2026-12-06; the one of 2026-12-08 stays.
DELETE FROM final.reservations
WHERE status = 'cancelled' AND reserved_to < '2026-12-07';

-- Remove an empty stock line
INSERT INTO mvp.basic_inventory (location_id, name, quantity, unit) VALUES (4, 'Salt', 0, 'kg');
DELETE FROM mvp.basic_inventory WHERE quantity = 0;

-- Archive cleanup of old cancelled orders (before 2026-12-01): its order_items
-- and feedback are removed by ON DELETE CASCADE
SELECT 'before' AS step,
       (SELECT COUNT(*) FROM mvp.order_items         WHERE order_id = 7) AS order_items_of_7,
       (SELECT COUNT(*) FROM final.customer_feedback WHERE order_id = 7) AS feedback_of_7;
DELETE FROM mvp.orders WHERE status = 'cancelled' AND order_time < '2026-12-01';
SELECT 'after' AS step,
       (SELECT COUNT(*) FROM mvp.order_items         WHERE order_id = 7) AS order_items_of_7,
       (SELECT COUNT(*) FROM final.customer_feedback WHERE order_id = 7) AS feedback_of_7;

-- Not deleted on purpose:
--   locations, staff, menu_items, customers, suppliers, ingredients, restaurant_tables —
--   referenced by historical orders/recipes/reservations/shifts (the FKs block such a DELETE).
--   Only two of them have a flag for "switched off": locations.status
--   ('closed', 'renovation') and staff.is_active. The others are simply kept:
--   a dish, customer, supplier or ingredient is not removed while history uses it.
--   shift_schedules: a worked shift is payroll history, it is not deleted.
--   menu_item_ingredients: a recipe is changed by UPDATE of amount (see section 4);
--   its lines go away only together with the dish (ON DELETE CASCADE).
--
-- Not updated on purpose:
--   suppliers, ingredients — reference dictionaries; what changes in real life is
--   the price, and it lives in supplier_ingredients (updated in section 4).
--   customer_feedback — the guest's words are not edited by staff.

-- =====================================================================
-- 6. CONSTRAINT VALIDATION (each statement must be rejected)
-- Wrapped in DO blocks so the script keeps running and prints a NOTICE.
-- =====================================================================
DO $$ BEGIN
  INSERT INTO mvp.menu_items (name, category, price) VALUES ('Free soup', 'main', -5);
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'OK rejected: negative price';
END $$;

DO $$ BEGIN
  INSERT INTO final.customer_feedback (order_id, rating) VALUES (10, 7);
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'OK rejected: rating outside 1..5';
END $$;

DO $$ BEGIN
  INSERT INTO final.shift_schedules (staff_id, location_id, shift_start, shift_end)
  VALUES (2, 1, '2026-12-03 18:00', '2026-12-03 09:00');
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'OK rejected: shift ends before it starts';
END $$;

DO $$ BEGIN
  INSERT INTO final.shift_schedules (staff_id, location_id, shift_start, shift_end)
  VALUES (1, 1, '2026-12-01 17:00', '2026-12-01 21:00');  -- staff 1 works 09:00-20:00
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN exclusion_violation THEN RAISE NOTICE 'OK rejected: overlapping shifts of one person';
END $$;

DO $$ BEGIN
  -- table 2 at Kyiv Center is booked 19:00-21:00
  INSERT INTO final.reservations (location_id, table_number, customer_id, reserved_from, reserved_to, party_size)
  VALUES (1, 2, 2, '2026-12-05 19:30', '2026-12-05 21:30', 2);
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN exclusion_violation THEN RAISE NOTICE 'OK rejected: reservation overlaps 19:00-21:00';
END $$;

DO $$ BEGIN
  INSERT INTO final.reservations (location_id, table_number, customer_id, reserved_from, reserved_to, party_size)
  VALUES (1, 99, 2, '2026-12-20 19:00', '2026-12-20 21:00', 2);
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'OK rejected: table does not exist';
END $$;

DO $$ BEGIN
  INSERT INTO final.customers (name) VALUES ('No Contacts');
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'OK rejected: customer without phone and email';
END $$;

DO $$ BEGIN
  INSERT INTO final.customers (name, email) VALUES ('Bad Email', 'a@b');
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'OK rejected: email without domain zone';
END $$;

DO $$ BEGIN
  INSERT INTO mvp.orders (location_id, staff_id, type) VALUES (2, 3, 'dine_in');  -- staff 3 works at location 1
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'OK rejected: staff from another location';
END $$;

DO $$ BEGIN
  INSERT INTO final.shift_schedules (staff_id, location_id, shift_start, shift_end)
  VALUES (3, 2, '2026-12-03 09:00', '2026-12-03 18:00');  -- staff 3 works at location 1
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'OK rejected: shift at another location';
END $$;

DO $$ BEGIN
  INSERT INTO mvp.order_items (order_id, menu_item_id, quantity, price) VALUES (1, 1, 1, 180.00);
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN unique_violation THEN RAISE NOTICE 'OK rejected: duplicate dish line, use quantity';
END $$;

DO $$ BEGIN
  INSERT INTO mvp.orders (location_id, type) VALUES (1, 'delivery');  -- no delivery_address
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'OK rejected: delivery without address';
END $$;

DO $$ BEGIN
  -- Milk (l) from the dictionary plus an own, contradicting name and unit
  INSERT INTO mvp.basic_inventory (location_id, ingredient_id, name, quantity, unit)
  VALUES (2, 6, 'Not milk', 5, 'pcs');
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'OK rejected: stock line with both ingredient_id and own name/unit';
END $$;

DO $$ BEGIN
  INSERT INTO mvp.orders (location_id, type) VALUES (999, 'dine_in');
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'OK rejected: location does not exist';
END $$;

DO $$ BEGIN
  DELETE FROM mvp.locations WHERE location_id = 1;
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'OK rejected: location with staff/orders cannot be deleted';
END $$;

DO $$ BEGIN
  DELETE FROM mvp.staff WHERE staff_id = 11;  -- has shifts, no orders
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'OK rejected: staff with shift history cannot be deleted (RESTRICT)';
END $$;

DO $$ BEGIN
  INSERT INTO mvp.locations (location_id, name, address) VALUES (100, 'Manual id', 'Somewhere');
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN generated_always THEN RAISE NOTICE 'OK rejected: manual id for GENERATED ALWAYS AS IDENTITY';
END $$;

-- =====================================================================
-- 7. DERIVED VALUES (computed, not stored)
-- =====================================================================

-- Dish cost from the recipe and the cheapest supplier of each ingredient
SELECT m.name,
       m.price                                  AS selling_price,
       ROUND(SUM(r.amount * best.unit_price), 2) AS cost_price
FROM mvp.menu_items m
JOIN final.menu_item_ingredients r USING (menu_item_id)
JOIN (SELECT ingredient_id, MIN(unit_price) AS unit_price
      FROM final.supplier_ingredients GROUP BY ingredient_id) best USING (ingredient_id)
GROUP BY m.menu_item_id, m.name, m.price
ORDER BY m.menu_item_id;

-- Seating capacity of a location = sum of its tables
SELECT l.name, SUM(t.seats) AS seats
FROM mvp.locations l JOIN final.restaurant_tables t USING (location_id)
GROUP BY l.location_id, l.name
ORDER BY l.location_id;

-- Customer of a feedback comes from its order
SELECT f.feedback_id, f.order_id, o.customer_id, f.rating
FROM final.customer_feedback f JOIN mvp.orders o USING (order_id)
ORDER BY f.feedback_id
LIMIT 3;

-- =====================================================================
-- 8. CHECK RESULT
-- =====================================================================
SELECT 'locations' AS table_name, COUNT(*) FROM mvp.locations
UNION ALL SELECT 'staff',                 COUNT(*) FROM mvp.staff
UNION ALL SELECT 'menu_items',            COUNT(*) FROM mvp.menu_items
UNION ALL SELECT 'orders',                COUNT(*) FROM mvp.orders
UNION ALL SELECT 'order_items',           COUNT(*) FROM mvp.order_items
UNION ALL SELECT 'basic_inventory',       COUNT(*) FROM mvp.basic_inventory
UNION ALL SELECT 'customers',             COUNT(*) FROM final.customers
UNION ALL SELECT 'suppliers',             COUNT(*) FROM final.suppliers
UNION ALL SELECT 'ingredients',           COUNT(*) FROM final.ingredients
UNION ALL SELECT 'supplier_ingredients',  COUNT(*) FROM final.supplier_ingredients
UNION ALL SELECT 'menu_item_ingredients', COUNT(*) FROM final.menu_item_ingredients
UNION ALL SELECT 'restaurant_tables',     COUNT(*) FROM final.restaurant_tables
UNION ALL SELECT 'reservations',          COUNT(*) FROM final.reservations
UNION ALL SELECT 'customer_feedback',     COUNT(*) FROM final.customer_feedback
UNION ALL SELECT 'shift_schedules',       COUNT(*) FROM final.shift_schedules;
