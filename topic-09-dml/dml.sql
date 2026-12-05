-- =====================================================================
-- Restaurant Management System — DML (PostgreSQL 14+)
-- Variant 3. Author: Andrii Voitovych (solo project)
-- Run AFTER schema.sql:
--   psql -U postgres -d restaurant -f dml.sql
-- Re-run: run schema.sql again first. It drops and recreates both schemas,
-- so dml.sql always starts from empty tables and the fixed ids below are valid.
-- =====================================================================

BEGIN;

-- =====================================================================
-- 1. REFERENCE DATA
-- =====================================================================

INSERT INTO mvp.locations (name, address, contacts, number_of_seats, status) VALUES
  ('Kyiv Center',      'Khreshchatyk St 1, Kyiv',       '+380440000001', 60, 'open'),
  ('Kyiv Podil',       'Sahaidachnoho St 12, Kyiv',     '+380440000002', 45, 'open'),
  ('Lviv Old Town',    'Rynok Sq 5, Lviv',              '+380320000001', 40, 'open'),
  ('Lviv Railway',     'Dvirtseva Sq 1, Lviv',          '+380320000002', 30, 'open'),
  ('Odesa Port',       'Derybasivska St 10, Odesa',     '+380480000001', 70, 'open'),
  ('Kharkiv Center',   'Sumska St 20, Kharkiv',         '+380570000001', 50, 'renovation'),
  ('Dnipro Embankment','Naberezhna St 7, Dnipro',       '+380560000001', 55, 'open'),
  ('Vinnytsia Square', 'Soborna St 33, Vinnytsia',      '+380430000001', 35, 'open'),
  ('Ivano-Frankivsk',  'Nezalezhnosti St 4, I-Frankivsk','+380340000001', 25, 'open'),
  ('Uzhhorod Castle',  'Kapitulna St 2, Uzhhorod',      '+380310000001', 20, 'closed');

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

INSERT INTO final.ingredients (name, unit, supplier_id) VALUES
  ('Beetroot',        'kg',  1),
  ('Cabbage',         'kg',  1),
  ('Potatoes',        'kg',  6),
  ('Flour',           'kg',  5),
  ('Cottage cheese',  'kg',  2),
  ('Milk',            'l',   2),
  ('Pork',            'kg',  3),
  ('Chicken fillet',  'kg',  3),
  ('Herring',         'kg',  4),
  ('Honey',           'kg',  7),
  ('Eggs',            'pcs', 1),
  ('Dried fruit',     'kg',  9);

INSERT INTO mvp.basic_inventory (location_id, ingredient_id, name, quantity, unit) VALUES
  (1, 1,  'Beetroot',       25.00, 'kg'),
  (1, 2,  'Cabbage',        18.00, 'kg'),
  (1, 4,  'Flour',          40.00, 'kg'),
  (1, 11, 'Eggs',          120.00, 'pcs'),
  (2, 3,  'Potatoes',       30.00, 'kg'),
  (2, 8,  'Chicken fillet', 12.00, 'kg'),
  (3, 1,  'Beetroot',        8.50, 'kg'),
  (3, 6,  'Milk',           12.00, 'l'),
  (3, 5,  'Cottage cheese',  6.00, 'kg'),
  (5, 9,  'Herring',         7.00, 'kg'),
  (5, 10, 'Honey',           4.00, 'kg');

INSERT INTO final.menu_item_ingredients (menu_item_id, ingredient_id, amount) VALUES
  (1, 1, 0.150), (1, 2, 0.100), (1, 3, 0.080),   -- Borscht
  (2, 4, 0.120), (2, 3, 0.100),                  -- Varenyky
  (3, 2, 0.200), (3, 7, 0.100),                  -- Holubtsi
  (4, 8, 0.200), (4, 11, 1.000),                 -- Chicken Kyiv
  (6, 9, 0.080),                                 -- Herring salad
  (7, 3, 0.250), (7, 11, 1.000),                 -- Deruny
  (8, 5, 0.150), (8, 4, 0.030),                  -- Syrnyky
  (9, 10, 0.040), (9, 4, 0.060),                 -- Honey cake
  (10, 12, 0.050);                               -- Uzvar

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

INSERT INTO final.reservations (location_id, customer_id, table_number, reservation_time, party_size, status) VALUES
  (1, 1,  5, '2026-12-05 19:00', 4,  'booked'),
  (1, 4,  2, '2026-12-05 19:00', 2,  'booked'),
  (2, 2,  7, '2026-12-06 18:30', 6,  'booked'),
  (3, 3,  1, '2026-12-06 20:00', 2,  'booked'),
  (3, 6,  4, '2026-11-22 13:30', 3,  'seated'),
  (5, 7, 10, '2026-12-07 21:00', 8,  'booked'),
  (5, 8,  3, '2026-11-23 20:30', 2,  'no_show'),
  (1, 9,  8, '2026-12-08 12:00', 5,  'booked'),
  (2, 10, 1, '2026-12-08 13:00', 2,  'cancelled'),
  (7, 5,  6, '2026-12-09 19:30', 12, 'booked'),
  (8, 1,  3, '2026-12-10 18:00', 4,  'booked');

INSERT INTO final.customer_feedback (order_id, customer_id, rating, comment) VALUES
  (1,  1,    5, 'Best borscht in town'),
  (2,  NULL, 4, 'Quick takeaway'),
  (3,  4,    5, 'Chicken Kyiv was perfect'),
  (4,  2,    4, 'Cozy place'),
  (5,  5,    3, 'Delivery was 20 minutes late'),
  (6,  3,    4, NULL),
  (7,  NULL, 1, 'Order was cancelled without explanation'),
  (8,  6,    5, 'Great herring salad'),
  (9,  7,    2, 'Food arrived cold'),
  (11, NULL, 4, 'Honey cake is great'),
  (12, 9,    5, 'Holubtsi like at grandma''s');

INSERT INTO final.shift_schedules (staff_id, location_id, shift_date, start_time, end_time) VALUES
  (1,  1, '2026-12-01', '09:00', '18:00'),
  (2,  1, '2026-12-01', '08:00', '16:00'),
  (3,  1, '2026-12-01', '12:00', '22:00'),
  (4,  1, '2026-12-02', '12:00', '22:00'),
  (5,  2, '2026-12-01', '09:00', '18:00'),
  (6,  2, '2026-12-01', '08:00', '16:00'),
  (7,  2, '2026-12-01', '14:00', '23:00'),
  (8,  3, '2026-12-01', '09:00', '18:00'),
  (9,  3, '2026-12-01', '08:00', '16:00'),
  (10, 3, '2026-12-01', '12:00', '22:00'),
  (11, 5, '2026-12-01', '10:00', '20:00'),
  (12, 5, '2026-12-01', '12:00', '23:00');

COMMIT;

-- =====================================================================
-- 4. UPDATE SCENARIOS
-- =====================================================================

-- Order lifecycle: delivery order 9 left the kitchen
UPDATE mvp.orders SET status = 'served' WHERE order_id = 9 AND status = 'cooking';

-- Price change in the menu: old orders keep their price in order_items
UPDATE mvp.menu_items SET price = price * 1.10 WHERE name = 'Borscht';
-- check: menu price is now 198.00, order lines still show 180.00
SELECT m.name, m.price AS menu_price, oi.order_id, oi.price AS order_price
FROM mvp.order_items oi JOIN mvp.menu_items m USING (menu_item_id)
WHERE m.name = 'Borscht';

-- Kitchen used ingredients: decrease stock
UPDATE mvp.basic_inventory SET quantity = quantity - 2.5
WHERE location_id = 1 AND name = 'Beetroot';

-- Location reopened after renovation
UPDATE mvp.locations SET status = 'open' WHERE name = 'Kharkiv Center';

-- Guest arrived: reservation is now seated
UPDATE final.reservations SET status = 'seated'
WHERE location_id = 1 AND table_number = 5 AND reservation_time = '2026-12-05 19:00';

-- Customer cancelled a reservation: the row stays for history,
-- and the same table/time can be booked again (partial unique index)
UPDATE final.reservations SET status = 'cancelled'
WHERE location_id = 3 AND table_number = 1 AND reservation_time = '2026-12-06 20:00';
INSERT INTO final.reservations (location_id, customer_id, table_number, reservation_time, party_size, status)
VALUES (3, 2, 1, '2026-12-06 20:00', 3, 'booked');

-- Shift extended by 2 hours
UPDATE final.shift_schedules SET end_time = '20:00'
WHERE staff_id = 1 AND shift_date = '2026-12-01';

-- Customer added an email
UPDATE final.customers SET email = 'c2@example.com' WHERE phone = '+380500000002';

-- =====================================================================
-- 5. DELETE SCENARIOS
-- =====================================================================

-- Guest removed one item from an order that is not cooked yet
-- (order 10 is still 'new' and keeps its other line, Uzvar)
DELETE FROM mvp.order_items
WHERE order_id = 10 AND menu_item_id = 8
  AND order_id IN (SELECT order_id FROM mvp.orders WHERE status = 'new');

-- Remove cancelled reservations (archive cleanup)
DELETE FROM final.reservations WHERE status = 'cancelled';

-- Remove an empty stock line
INSERT INTO mvp.basic_inventory (location_id, name, quantity, unit) VALUES (4, 'Salt', 0, 'kg');
DELETE FROM mvp.basic_inventory WHERE quantity = 0;

-- Delete a cancelled order: its order_items and feedback are removed by ON DELETE CASCADE
SELECT 'before' AS step,
       (SELECT COUNT(*) FROM mvp.order_items      WHERE order_id = 7) AS order_items_of_7,
       (SELECT COUNT(*) FROM final.customer_feedback WHERE order_id = 7) AS feedback_of_7;
DELETE FROM mvp.orders WHERE status = 'cancelled';
SELECT 'after' AS step,
       (SELECT COUNT(*) FROM mvp.order_items      WHERE order_id = 7) AS order_items_of_7,
       (SELECT COUNT(*) FROM final.customer_feedback WHERE order_id = 7) AS feedback_of_7;

-- Not deleted on purpose:
--   locations, staff, menu_items, customers, suppliers, ingredients — referenced by
--   historical orders/recipes; in real life they are deactivated (status), not deleted.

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
  INSERT INTO final.shift_schedules (staff_id, location_id, shift_date, start_time, end_time)
  VALUES (2, 1, '2026-12-03', '18:00', '09:00');
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'OK rejected: shift ends before it starts';
END $$;

DO $$ BEGIN
  INSERT INTO final.reservations (location_id, customer_id, table_number, reservation_time, party_size)
  VALUES (1, 2, 2, '2026-12-05 19:00', 2);
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN unique_violation THEN RAISE NOTICE 'OK rejected: table already booked';
END $$;

DO $$ BEGIN
  INSERT INTO final.customers (name) VALUES ('No Contacts');
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN check_violation THEN RAISE NOTICE 'OK rejected: customer without phone and email';
END $$;

DO $$ BEGIN
  INSERT INTO mvp.orders (location_id, staff_id, type) VALUES (2, 3, 'dine_in');  -- staff 3 works at location 1
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'OK rejected: staff from another location';
END $$;

DO $$ BEGIN
  INSERT INTO final.shift_schedules (staff_id, location_id, shift_date, start_time, end_time)
  VALUES (3, 2, '2026-12-03', '09:00', '18:00');  -- staff 3 works at location 1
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
  INSERT INTO mvp.orders (location_id, type) VALUES (999, 'dine_in');
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'OK rejected: location does not exist';
END $$;

DO $$ BEGIN
  DELETE FROM mvp.locations WHERE location_id = 1;
  RAISE EXCEPTION 'NOT REJECTED';
EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'OK rejected: location with staff/orders cannot be deleted';
END $$;

-- =====================================================================
-- 7. CHECK RESULT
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
UNION ALL SELECT 'menu_item_ingredients', COUNT(*) FROM final.menu_item_ingredients
UNION ALL SELECT 'reservations',          COUNT(*) FROM final.reservations
UNION ALL SELECT 'customer_feedback',     COUNT(*) FROM final.customer_feedback
UNION ALL SELECT 'shift_schedules',       COUNT(*) FROM final.shift_schedules;
