\c postgres
DROP DATABASE IF EXISTS kinetika WITH (FORCE);
CREATE DATABASE kinetika;
\c kinetika

CREATE SCHEMA org;
CREATE SCHEMA commerce;
CREATE SCHEMA training;
CREATE SCHEMA staging;
CREATE SCHEMA audit;

CREATE TYPE org.branch_status AS ENUM ('ACTIVA', 'EN_REMODELACION', 'CERRADA');
CREATE TYPE org.employee_role AS ENUM ('ENTRENADOR', 'RECEPCIONISTA', 'ADMINISTRADOR', 'TECNICO');
CREATE TYPE org.equipment_category AS ENUM ('CARDIO', 'FUERZA', 'FUNCIONAL');
CREATE TYPE org.equipment_status AS ENUM ('OPERATIVO', 'EN_MANTENIMIENTO', 'DADO_DE_BAJA');
CREATE TYPE commerce.member_status AS ENUM ('ACTIVO', 'CONGELADO', 'RETIRADO');
CREATE TYPE commerce.membership_status AS ENUM ('VIGENTE', 'VENCIDA', 'CANCELADA', 'CONGELADA');
CREATE TYPE commerce.payment_method AS ENUM ('EFECTIVO', 'TARJETA', 'TRANSFERENCIA', 'PSE');
CREATE TYPE training.intensity_level AS ENUM ('BAJA', 'MEDIA', 'ALTA');
CREATE TYPE training.session_status AS ENUM ('PROGRAMADA', 'REALIZADA', 'CANCELADA');
CREATE TYPE training.booking_status AS ENUM ('RESERVADA', 'ASISTIO', 'NO_ASISTIO', 'CANCELADA');
CREATE TYPE training.goal_type AS ENUM ('PERDER_PESO', 'GANAR_MASA', 'RESISTENCIA', 'MOVILIDAD');

CREATE TABLE org.cities (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name VARCHAR(60) NOT NULL,
    department VARCHAR(60) NOT NULL,
    UNIQUE (name, department)
);

CREATE TABLE org.branches (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name VARCHAR(80) NOT NULL UNIQUE,
    address VARCHAR(120) NOT NULL,
    opened_on DATE NOT NULL,
    max_capacity INT NOT NULL,
    status org.branch_status NOT NULL DEFAULT 'ACTIVA',
    amenities TEXT[] NOT NULL DEFAULT '{}',
    city_id BIGINT NOT NULL,
    FOREIGN KEY (city_id) REFERENCES org.cities(id),
    CHECK (max_capacity > 0)
);

CREATE TABLE org.employees (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    document_number VARCHAR(20) NOT NULL UNIQUE,
    full_name VARCHAR(100) NOT NULL,
    email VARCHAR(100) NOT NULL UNIQUE,
    role org.employee_role NOT NULL,
    hired_on DATE NOT NULL,
    monthly_salary NUMERIC(12,2) NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    photo BYTEA,
    branch_id BIGINT NOT NULL,
    FOREIGN KEY (branch_id) REFERENCES org.branches(id),
    CHECK (monthly_salary > 0)
);

CREATE TABLE org.rooms (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name VARCHAR(60) NOT NULL,
    capacity INT NOT NULL,
    branch_id BIGINT NOT NULL,
    FOREIGN KEY (branch_id) REFERENCES org.branches(id),
    UNIQUE (branch_id, name),
    CHECK (capacity > 0)
);

CREATE TABLE org.equipment (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    serial_number VARCHAR(30) NOT NULL UNIQUE,
    name VARCHAR(80) NOT NULL,
    category org.equipment_category NOT NULL,
    purchased_on DATE NOT NULL,
    purchase_cost NUMERIC(12,2) NOT NULL,
    status org.equipment_status NOT NULL DEFAULT 'OPERATIVO',
    branch_id BIGINT NOT NULL,
    FOREIGN KEY (branch_id) REFERENCES org.branches(id),
    CHECK (purchase_cost > 0)
);

CREATE TABLE org.maintenance_orders (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    description VARCHAR(200) NOT NULL,
    opened_at TIMESTAMP NOT NULL,
    closed_at TIMESTAMP,
    cost NUMERIC(12,2) NOT NULL DEFAULT 0,
    equipment_id BIGINT NOT NULL,
    technician_id BIGINT NOT NULL,
    FOREIGN KEY (equipment_id) REFERENCES org.equipment(id),
    FOREIGN KEY (technician_id) REFERENCES org.employees(id),
    CHECK (closed_at IS NULL OR closed_at >= opened_at),
    CHECK (cost >= 0)
);

CREATE TABLE commerce.plans (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name VARCHAR(60) NOT NULL UNIQUE,
    duration_days INT NOT NULL,
    price NUMERIC(12,2) NOT NULL,
    includes_classes BOOLEAN NOT NULL DEFAULT FALSE,
    max_classes_per_week INT,
    is_multi_branch BOOLEAN NOT NULL DEFAULT FALSE,
    CHECK (duration_days > 0),
    CHECK (price > 0),
    CHECK (max_classes_per_week IS NULL OR max_classes_per_week > 0)
);

CREATE TABLE commerce.members (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    document_number VARCHAR(20) NOT NULL UNIQUE,
    first_name VARCHAR(60) NOT NULL,
    last_name VARCHAR(60) NOT NULL,
    email VARCHAR(100) UNIQUE,
    phone VARCHAR(20),
    birth_date DATE NOT NULL,
    joined_on DATE NOT NULL,
    status commerce.member_status NOT NULL DEFAULT 'ACTIVO',
    home_branch_id BIGINT NOT NULL,
    referred_by_id BIGINT,
    FOREIGN KEY (home_branch_id) REFERENCES org.branches(id),
    FOREIGN KEY (referred_by_id) REFERENCES commerce.members(id),
    CHECK (joined_on > birth_date)
);

CREATE TABLE commerce.memberships (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    start_date DATE NOT NULL,
    end_date DATE NOT NULL,
    price_paid NUMERIC(12,2) NOT NULL,
    status commerce.membership_status NOT NULL DEFAULT 'VIGENTE',
    member_id BIGINT NOT NULL,
    plan_id BIGINT NOT NULL,
    sold_by_id BIGINT NOT NULL,
    FOREIGN KEY (member_id) REFERENCES commerce.members(id),
    FOREIGN KEY (plan_id) REFERENCES commerce.plans(id),
    FOREIGN KEY (sold_by_id) REFERENCES org.employees(id),
    CHECK (end_date > start_date),
    CHECK (price_paid >= 0)
);

CREATE TABLE commerce.payments (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    paid_at TIMESTAMP NOT NULL,
    amount NUMERIC(12,2) NOT NULL,
    method commerce.payment_method NOT NULL,
    reference VARCHAR(40) UNIQUE,
    membership_id BIGINT NOT NULL,
    FOREIGN KEY (membership_id) REFERENCES commerce.memberships(id),
    CHECK (amount > 0)
);

CREATE TABLE commerce.invoices (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    invoice_number VARCHAR(20) NOT NULL UNIQUE,
    issued_at TIMESTAMP NOT NULL,
    subtotal NUMERIC(12,2) NOT NULL,
    tax NUMERIC(12,2) NOT NULL,
    total NUMERIC(12,2) NOT NULL,
    xml_document XML,
    membership_id BIGINT NOT NULL UNIQUE,
    FOREIGN KEY (membership_id) REFERENCES commerce.memberships(id),
    CHECK (subtotal >= 0 AND tax >= 0),
    CHECK (total = subtotal + tax)
);

CREATE TABLE training.class_types (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name VARCHAR(60) NOT NULL UNIQUE,
    intensity training.intensity_level NOT NULL,
    duration_minutes INT NOT NULL,
    description TEXT,
    CHECK (duration_minutes BETWEEN 15 AND 120)
);

CREATE TABLE training.trainer_specialties (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    certified_on DATE NOT NULL,
    employee_id BIGINT NOT NULL,
    class_type_id BIGINT NOT NULL,
    FOREIGN KEY (employee_id) REFERENCES org.employees(id),
    FOREIGN KEY (class_type_id) REFERENCES training.class_types(id),
    UNIQUE (employee_id, class_type_id)
);

CREATE TABLE training.class_sessions (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    starts_at TIMESTAMP NOT NULL,
    capacity INT NOT NULL,
    status training.session_status NOT NULL DEFAULT 'PROGRAMADA',
    class_type_id BIGINT NOT NULL,
    room_id BIGINT NOT NULL,
    trainer_id BIGINT NOT NULL,
    FOREIGN KEY (class_type_id) REFERENCES training.class_types(id),
    FOREIGN KEY (room_id) REFERENCES org.rooms(id),
    FOREIGN KEY (trainer_id) REFERENCES org.employees(id),
    UNIQUE (room_id, starts_at),
    CHECK (capacity > 0)
);

CREATE TABLE training.bookings (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    booked_at TIMESTAMP NOT NULL,
    status training.booking_status NOT NULL DEFAULT 'RESERVADA',
    session_id BIGINT NOT NULL,
    member_id BIGINT NOT NULL,
    FOREIGN KEY (session_id) REFERENCES training.class_sessions(id),
    FOREIGN KEY (member_id) REFERENCES commerce.members(id),
    UNIQUE (session_id, member_id)
);

CREATE TABLE training.check_ins (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    checked_in_at TIMESTAMP NOT NULL,
    checked_out_at TIMESTAMP,
    member_id BIGINT NOT NULL,
    branch_id BIGINT NOT NULL,
    FOREIGN KEY (member_id) REFERENCES commerce.members(id),
    FOREIGN KEY (branch_id) REFERENCES org.branches(id),
    CHECK (checked_out_at IS NULL OR checked_out_at > checked_in_at)
);

CREATE TABLE training.routines (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    assigned_on DATE NOT NULL,
    goal training.goal_type NOT NULL,
    notes TEXT,
    exercises JSONB,
    member_id BIGINT NOT NULL,
    trainer_id BIGINT NOT NULL,
    FOREIGN KEY (member_id) REFERENCES commerce.members(id),
    FOREIGN KEY (trainer_id) REFERENCES org.employees(id)
);

CREATE TABLE staging.members_raw (
    line_no BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    document_number TEXT,
    first_name TEXT,
    last_name TEXT,
    email TEXT,
    phone TEXT,
    birth_date TEXT,
    joined_on TEXT,
    status TEXT,
    home_branch TEXT,
    referred_by_document TEXT
);

CREATE TABLE audit.change_log (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    table_name VARCHAR(63) NOT NULL,
    record_id BIGINT NOT NULL,
    operation VARCHAR(10) NOT NULL,
    old_value TEXT,
    new_value TEXT,
    changed_by VARCHAR(63) NOT NULL DEFAULT CURRENT_USER,
    changed_at TIMESTAMP NOT NULL DEFAULT LOCALTIMESTAMP
);

CREATE TABLE training.body_measurements (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    measured_at TIMESTAMP NOT NULL,
    data JSONB NOT NULL,
    member_id BIGINT NOT NULL,
    FOREIGN KEY (member_id) REFERENCES commerce.members(id)
);

SELECT table_schema AS esquema, COUNT(*) AS tablas FROM information_schema.tables WHERE table_schema IN ('org', 'commerce', 'training', 'staging', 'audit') AND table_type = 'BASE TABLE' GROUP BY table_schema ORDER BY table_schema;
SELECT COUNT(*) AS llaves_foraneas FROM information_schema.table_constraints WHERE table_schema IN ('org', 'commerce', 'training', 'staging', 'audit') AND constraint_type = 'FOREIGN KEY';

-- =====================================================================
-- EXAMEN - KINETIKA STORE 
-- =====================================================================

DROP SCHEMA IF EXISTS store CASCADE;
CREATE SCHEMA store;

CREATE TYPE store.product_category AS ENUM ('SUPLEMENTO', 'BEBIDA', 'ACCESORIO', 'ROPA');
CREATE TYPE store.order_status AS ENUM ('PENDIENTE', 'ENTREGADO', 'CANCELADO');
CREATE TYPE store.movement_type AS ENUM ('INVENTARIO_INICIAL', 'REABASTECIMIENTO', 'VENTA');

CREATE TABLE store.products (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sku VARCHAR(40) NOT NULL UNIQUE,
    name VARCHAR(120) NOT NULL,
    category store.product_category NOT NULL,
    price NUMERIC(12,2) NOT NULL CHECK (price > 0),
    is_active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE store.branch_stock (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    quantity INT NOT NULL CHECK (quantity >= 0),
    branch_id BIGINT NOT NULL,
    product_id BIGINT NOT NULL,
    UNIQUE (branch_id, product_id),
    FOREIGN KEY (branch_id) REFERENCES org.branches(id),
    FOREIGN KEY (product_id) REFERENCES store.products(id)
);

CREATE TABLE store.orders (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_number VARCHAR(40) NOT NULL UNIQUE,
    ordered_at TIMESTAMP NOT NULL,
    status store.order_status NOT NULL DEFAULT 'PENDIENTE',
    delivered_at TIMESTAMP,
    payment_method commerce.payment_method NOT NULL,
    payment_reference VARCHAR(100) UNIQUE CHECK (BTRIM(payment_reference) <> ''),
    app_os VARCHAR(10) CHECK (app_os IN ('android', 'ios', 'web')),
    app_version VARCHAR(40),
    coupon_code VARCHAR(80),
    member_id BIGINT NOT NULL,
    branch_id BIGINT NOT NULL,
    CHECK ((status = 'ENTREGADO') = (delivered_at IS NOT NULL)),
    CHECK (delivered_at >= ordered_at),
    CHECK ((payment_method = 'EFECTIVO') = (payment_reference IS NULL)),
    CHECK (app_os IS NOT NULL OR (app_version IS NULL AND coupon_code IS NULL)),
    CHECK (app_os <> 'web' OR app_version IS NULL),
    FOREIGN KEY (member_id) REFERENCES commerce.members(id),
    FOREIGN KEY (branch_id) REFERENCES org.branches(id)
);

CREATE TABLE store.order_items (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    quantity INT NOT NULL CHECK (quantity > 0),
    unit_price NUMERIC(12,2) NOT NULL CHECK (unit_price > 0),
    order_id BIGINT NOT NULL,
    product_id BIGINT NOT NULL,
    UNIQUE (order_id, product_id),
    FOREIGN KEY (order_id) REFERENCES store.orders(id),
    FOREIGN KEY (product_id) REFERENCES store.products(id)
);

CREATE TABLE store.stock_movements (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    moved_at TIMESTAMP NOT NULL,
    movement_type store.movement_type NOT NULL,
    quantity INT NOT NULL CHECK (quantity > 0),
    reason TEXT NOT NULL,
    branch_stock_id BIGINT NOT NULL,
    order_id BIGINT,
    CHECK ((movement_type = 'VENTA') = (order_id IS NOT NULL)),
    FOREIGN KEY (branch_stock_id) REFERENCES store.branch_stock(id),
    FOREIGN KEY (order_id) REFERENCES store.orders(id)
);
