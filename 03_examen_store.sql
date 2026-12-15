/* 1. DML */

-- Llegada del proveedor. La lista temporal sirve para comparar los mismos cuatro SKU.
BEGIN;
CREATE TEMP TABLE llegada (
    sede TEXT NOT NULL,
    sku TEXT NOT NULL,
    unidades INT NOT NULL,
    PRIMARY KEY (sede, sku)
) ON COMMIT DROP;

INSERT INTO llegada VALUES
    ('Kinetika Cabecera', 'SUP-WHEY-1K', 10),
    ('Kinetika El Poblado', 'BEB-PROT-330', 12),
    ('Kinetika El Poblado', 'ROP-CAMI-DRY', 6),
    ('Kinetika Cañaveral', 'SUP-PRE-300', 4);

SELECT
    l.sede,
    l.sku,
    bs.quantity AS unidades_antes,
    l.unidades AS recibidas
FROM llegada l
JOIN org.branches b ON b.name = l.sede
JOIN store.products p ON p.sku = l.sku
LEFT JOIN store.branch_stock bs ON bs.branch_id = b.id AND bs.product_id = p.id
ORDER BY l.sede, l.sku;

WITH recibidos AS (
    SELECT
        b.id AS branch_id,
        p.id AS product_id,
        l.unidades
    FROM llegada l
    JOIN org.branches b ON b.name = l.sede
    JOIN store.products p ON p.sku = l.sku
), actualizado AS (
    INSERT INTO store.branch_stock AS bs (branch_id, product_id, quantity)
    SELECT
        r.branch_id,
        r.product_id,
        r.unidades
    FROM recibidos r
    ON CONFLICT (branch_id, product_id)
    DO UPDATE SET quantity = bs.quantity + EXCLUDED.quantity
    RETURNING bs.id, bs.branch_id, bs.product_id
)
INSERT INTO store.stock_movements (moved_at, movement_type, quantity, reason, branch_stock_id)
SELECT
    TIMESTAMP '2026-11-30 07:00',
    'REABASTECIMIENTO',
    r.unidades,
    'Llegada del proveedor',
    a.id
FROM actualizado a
JOIN recibidos r ON r.branch_id = a.branch_id AND r.product_id = a.product_id;

SELECT
    l.sede,
    l.sku,
    bs.quantity AS unidades_despues
FROM llegada l
JOIN org.branches b ON b.name = l.sede
JOIN store.products p ON p.sku = l.sku
JOIN store.branch_stock bs ON bs.branch_id = b.id AND bs.product_id = p.id
ORDER BY l.sede, l.sku;

SELECT
    o.order_number AS pedido,
    o.status AS estado_antes
FROM store.orders o
WHERE o.order_number = 'KS-1058';

UPDATE store.orders o
SET status = 'CANCELADO'
WHERE o.order_number = 'KS-1058' AND o.status = 'PENDIENTE';

SELECT
    o.order_number AS pedido,
    o.status AS estado_despues
FROM store.orders o
WHERE o.order_number = 'KS-1058';
COMMIT;

-- Pruebas individuales de las restricciones (ejecutar por separado).
-- ERROR: new row for relation "orders" violates check constraint "orders_check"
-- UPDATE store.orders SET delivered_at = NULL WHERE order_number = 'KS-1001';
-- ERROR: duplicate key value violates unique constraint "branch_stock_branch_id_product_id_key"
-- INSERT INTO store.branch_stock (quantity, branch_id, product_id)
-- SELECT bs.quantity, bs.branch_id, bs.product_id FROM store.branch_stock bs ORDER BY bs.id LIMIT 1;

SELECT 'products' AS tabla, COUNT(*) AS filas FROM store.products
UNION ALL SELECT 'branch_stock', COUNT(*) FROM store.branch_stock
UNION ALL SELECT 'orders', COUNT(*) FROM store.orders
UNION ALL SELECT 'order_items', COUNT(*) FROM store.order_items
UNION ALL SELECT 'stock_movements', COUNT(*) FROM store.stock_movements;

SELECT
    o.status AS estado,
    COUNT(*) AS pedidos
FROM store.orders o
GROUP BY o.status
ORDER BY o.status;

/* 2. DQL */

-- 1. Ventas por sede. LEFT JOIN conserva las sedes sin entregas y DISTINCT cuenta cada pedido una vez.
SELECT
    b.name AS sede,
    COUNT(DISTINCT o.id) AS pedidos_entregados,
    COALESCE(SUM(oi.quantity), 0) AS unidades_vendidas,
    ROUND(COALESCE(SUM(oi.quantity * oi.unit_price), 0), 2) AS total_vendido
FROM org.branches b
LEFT JOIN store.orders o ON o.branch_id = b.id AND o.status = 'ENTREGADO'
                        AND o.delivered_at >= DATE '2026-11-01' AND o.delivered_at < DATE '2026-12-01'
LEFT JOIN store.order_items oi ON oi.order_id = o.id
GROUP BY b.id
ORDER BY total_vendido DESC, b.name;

-- 2. Líderes por categoría. Una CTE suma ventas y dos ventanas calculan puesto y participación en dinero.
WITH ventas AS (
    SELECT
        p.category AS categoria,
        p.sku,
        p.name AS producto,
        SUM(oi.quantity) AS unidades,
        SUM(oi.quantity * oi.unit_price) AS importe
    FROM store.orders o
    JOIN store.order_items oi ON oi.order_id = o.id
    JOIN store.products p ON p.id = oi.product_id
    WHERE o.status = 'ENTREGADO'
      AND o.delivered_at >= DATE '2026-11-01' AND o.delivered_at < DATE '2026-12-01'
    GROUP BY p.id
)
SELECT
    v.categoria,
    DENSE_RANK() OVER (PARTITION BY v.categoria ORDER BY v.unidades DESC) AS puesto,
    v.sku,
    v.producto,
    v.unidades,
    ROUND(v.importe, 2) AS total_vendido,
    ROUND(100 * v.importe / SUM(v.importe) OVER (PARTITION BY v.categoria), 2) AS participacion_pct
FROM ventas v
ORDER BY v.categoria, puesto, v.sku;

-- 3. Reposición. Se agrupan primero las reservas de todos los pedidos pendientes de la sede.
WITH reservas AS (
    SELECT
        o.branch_id,
        oi.product_id,
        SUM(oi.quantity) AS unidades
    FROM store.orders o
    JOIN store.order_items oi ON oi.order_id = o.id
    WHERE o.status = 'PENDIENTE'
    GROUP BY o.branch_id, oi.product_id
)
SELECT
    b.name AS sede,
    p.sku,
    p.name AS producto,
    bs.quantity AS stock_actual,
    COALESCE(r.unidades, 0) AS comprometido,
    bs.quantity - COALESCE(r.unidades, 0) AS disponible
FROM store.branch_stock bs
JOIN org.branches b ON b.id = bs.branch_id
JOIN store.products p ON p.id = bs.product_id
LEFT JOIN reservas r ON r.branch_id = bs.branch_id AND r.product_id = bs.product_id
WHERE p.is_active AND bs.quantity - COALESCE(r.unidades, 0) < 3
ORDER BY disponible, b.name, p.sku;

-- 4. Uso de la app. Se obtiene una fila por pedido antes de agrupar por sistema y versión.
WITH importes AS (
    SELECT
        o.id,
        o.app_os,
        o.app_version,
        o.coupon_code,
        COALESCE(SUM(oi.quantity * oi.unit_price), 0) AS importe
    FROM store.orders o
    LEFT JOIN store.order_items oi ON oi.order_id = o.id
    WHERE o.status <> 'CANCELADO'
      AND o.ordered_at >= DATE '2026-11-01' AND o.ordered_at < DATE '2026-12-01'
    GROUP BY o.id
)
SELECT
    i.app_os AS sistema,
    i.app_version AS version_app,
    COUNT(i.id) AS pedidos,
    COUNT(i.coupon_code) AS con_cupon,
    ROUND(SUM(i.importe), 2) AS valor_pedidos
FROM importes i
GROUP BY i.app_os, i.app_version
ORDER BY i.app_os, i.app_version;

-- 5. Productos sin pedidos. NOT EXISTS descarta los que se pidieron en noviembre y siguen contando.
SELECT
    p.sku,
    p.name AS producto,
    p.category AS categoria,
    COALESCE(SUM(bs.quantity), 0) AS unidades_inventario
FROM store.products p
LEFT JOIN store.branch_stock bs ON bs.product_id = p.id
WHERE p.is_active AND NOT EXISTS (
    SELECT 1
    FROM store.order_items oi
    JOIN store.orders o ON o.id = oi.order_id
    WHERE oi.product_id = p.id AND o.status <> 'CANCELADO'
      AND o.ordered_at >= DATE '2026-11-01' AND o.ordered_at < DATE '2026-12-01'
)
GROUP BY p.id
ORDER BY p.sku;

-- 6. Bonificación. Ventanas para el gasto acumulado y el último suplemento; LATERAL para la rutina más reciente.
WITH suplementos AS (
    SELECT
        o.member_id,
        o.delivered_at,
        p.name AS suplemento,
        SUM(oi.quantity * oi.unit_price) OVER (PARTITION BY o.member_id) AS gasto,
        ROW_NUMBER() OVER (
            PARTITION BY o.member_id
            ORDER BY o.delivered_at DESC, oi.quantity * oi.unit_price DESC, p.sku, oi.id
        ) AS posicion
    FROM store.orders o
    JOIN store.order_items oi ON oi.order_id = o.id
    JOIN store.products p ON p.id = oi.product_id
    WHERE o.status = 'ENTREGADO' AND p.category = 'SUPLEMENTO'
)
SELECT
    m.document_number AS documento,
    CONCAT_WS(' ', m.first_name, m.last_name) AS socio,
    r.goal AS objetivo,
    s.suplemento AS ultimo_suplemento,
    s.delivered_at AS fecha_ultima_compra,
    ROUND(s.gasto, 2) AS total_suplementos
FROM suplementos s
JOIN commerce.members m ON m.id = s.member_id
JOIN LATERAL (
    SELECT rt.goal
    FROM training.routines rt
    WHERE rt.member_id = m.id
    ORDER BY rt.assigned_on DESC, rt.id DESC
    LIMIT 1
) r ON TRUE
WHERE s.posicion = 1
ORDER BY total_suplementos DESC, m.document_number;

/* 3. PL/pgSQL */

CREATE OR REPLACE FUNCTION store.fn_stock_disponible(p_branch_id BIGINT, p_product_id BIGINT)
RETURNS INT
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_actual INT;
    v_comprometido BIGINT;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM org.branches b WHERE b.id = p_branch_id)
       OR NOT EXISTS (SELECT 1 FROM store.products p WHERE p.id = p_product_id) THEN
        RETURN NULL;
    END IF;

    SELECT bs.quantity INTO v_actual
    FROM store.branch_stock bs
    WHERE bs.branch_id = p_branch_id AND bs.product_id = p_product_id;

    SELECT SUM(oi.quantity) INTO v_comprometido
    FROM store.order_items oi
    JOIN store.orders o ON o.id = oi.order_id
    WHERE o.branch_id = p_branch_id AND o.status = 'PENDIENTE' AND oi.product_id = p_product_id;

    RETURN COALESCE(v_actual, 0) - COALESCE(v_comprometido, 0);
END;
$$;

-- Disponibles: Cabecera / SUP-WHEY-1K = 17; Chapinero / SUP-PRE-300 = -1;
-- Chapinero / ACC-SHAKER = 12; Provenza = 0; sede inexistente = NULL.
SELECT
    t.sede,
    t.sku,
    store.fn_stock_disponible(b.id, p.id) AS disponible
FROM (VALUES
    ('Kinetika Cabecera', 'SUP-WHEY-1K'),
    ('Kinetika Chapinero', 'SUP-PRE-300'),
    ('Kinetika Chapinero', 'ACC-SHAKER'),
    ('Kinetika Provenza', 'SUP-WHEY-1K')
) t(sede, sku)
JOIN org.branches b ON b.name = t.sede
JOIN store.products p ON p.sku = t.sku
ORDER BY t.sede, t.sku;

SELECT store.fn_stock_disponible(-1, p.id) AS sede_inexistente
FROM store.products p WHERE p.sku = 'SUP-WHEY-1K';

CREATE OR REPLACE PROCEDURE store.sp_entregar_pedido(p_order_number VARCHAR, p_delivered_at TIMESTAMP)
LANGUAGE plpgsql
AS $$
DECLARE
    v_pedido store.orders%ROWTYPE;
    v_sku VARCHAR;
BEGIN
    SELECT o.* INTO v_pedido
    FROM store.orders o WHERE o.order_number = p_order_number FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Pedido inexistente: %', p_order_number;
    END IF;
    IF v_pedido.status <> 'PENDIENTE' THEN
        RAISE EXCEPTION 'El pedido % no está pendiente', p_order_number;
    END IF;
    IF p_delivered_at IS NULL THEN
        RAISE EXCEPTION 'Falta la fecha de entrega de %', p_order_number;
    END IF;
    IF p_delivered_at < v_pedido.ordered_at THEN
        RAISE EXCEPTION 'La entrega de % es anterior al pedido', p_order_number;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM store.order_items oi WHERE oi.order_id = v_pedido.id) THEN
        RAISE EXCEPTION 'El pedido % no tiene productos', p_order_number;
    END IF;

    -- Dos entregas que comparten productos bloquean los renglones en el mismo orden.
    PERFORM bs.id
    FROM store.branch_stock bs
    JOIN store.order_items oi ON oi.product_id = bs.product_id
    WHERE oi.order_id = v_pedido.id AND bs.branch_id = v_pedido.branch_id
    ORDER BY bs.product_id FOR UPDATE OF bs;

    SELECT p.sku INTO v_sku
    FROM store.order_items oi
    JOIN store.products p ON p.id = oi.product_id
    LEFT JOIN store.branch_stock bs ON bs.product_id = oi.product_id AND bs.branch_id = v_pedido.branch_id
    WHERE oi.order_id = v_pedido.id AND COALESCE(bs.quantity, 0) < oi.quantity
    ORDER BY p.sku LIMIT 1;
    IF FOUND THEN
        RAISE EXCEPTION 'Inventario insuficiente para el SKU % en el pedido %', v_sku, p_order_number;
    END IF;

    UPDATE store.branch_stock bs
    SET quantity = bs.quantity - oi.quantity
    FROM store.order_items oi
    WHERE oi.order_id = v_pedido.id AND oi.product_id = bs.product_id AND bs.branch_id = v_pedido.branch_id;

    INSERT INTO store.stock_movements (moved_at, movement_type, quantity, reason, branch_stock_id, order_id)
    SELECT
        p_delivered_at,
        'VENTA',
        oi.quantity,
        'Entrega de ' || p_order_number,
        bs.id,
        oi.order_id
    FROM store.order_items oi
    JOIN store.branch_stock bs ON bs.product_id = oi.product_id AND bs.branch_id = v_pedido.branch_id
    WHERE oi.order_id = v_pedido.id;

    UPDATE store.orders o
    SET status = 'ENTREGADO', delivered_at = p_delivered_at
    WHERE o.id = v_pedido.id;
END;
$$;

-- La misma vista temporal permite comparar pedido, inventario y ventas antes y después.
CREATE TEMP VIEW evidencia_entrega AS
SELECT
    o.order_number AS pedido,
    o.status AS estado,
    o.delivered_at AS entrega,
    p.sku,
    oi.quantity AS pedido_unidades,
    COALESCE(bs.quantity, 0) AS inventario,
    sm.moved_at AS fecha_venta,
    sm.quantity AS venta_unidades
FROM store.orders o
JOIN store.order_items oi ON oi.order_id = o.id
JOIN store.products p ON p.id = oi.product_id
LEFT JOIN store.branch_stock bs ON bs.branch_id = o.branch_id AND bs.product_id = p.id
LEFT JOIN store.stock_movements sm ON sm.branch_stock_id = bs.id AND sm.order_id = o.id
                                  AND sm.movement_type = 'VENTA'
WHERE o.order_number IN ('KS-1055', 'KS-1056');

SELECT e.* FROM evidencia_entrega e WHERE e.pedido = 'KS-1055' ORDER BY e.sku;
-- Resultado: ENTREGADO; ACC-SHAKER pasó de 15 a 14 y SUP-WHEY-1K de 18 a 17, con dos VENTA.
CALL store.sp_entregar_pedido('KS-1055', TIMESTAMP '2026-11-30 10:00');
SELECT e.* FROM evidencia_entrega e WHERE e.pedido = 'KS-1055' ORDER BY e.sku;

-- ERROR: Pedido inexistente: KS-9999
-- CALL store.sp_entregar_pedido('KS-9999', TIMESTAMP '2026-11-30 10:00');
-- ERROR: El pedido KS-1001 no está pendiente
-- CALL store.sp_entregar_pedido('KS-1001', TIMESTAMP '2026-11-30 10:00');
-- ERROR: La entrega de KS-1059 es anterior al pedido
-- CALL store.sp_entregar_pedido('KS-1059', TIMESTAMP '2026-11-01 12:00');

-- Tras el rechazo: SUP-CREA-300 conserva 5 y SUP-PRE-300 conserva 2, sin ventas del pedido.
CREATE TEMP TABLE antes_1056 AS
SELECT e.* FROM evidencia_entrega e WHERE e.pedido = 'KS-1056';

-- ERROR: Inventario insuficiente para el SKU SUP-PRE-300 en el pedido KS-1056
-- CALL store.sp_entregar_pedido('KS-1056', TIMESTAMP '2026-11-30 23:59');
-- En la ejecución completa la prueba negativa se aísla y comprueba la causa del rechazo.
DO $$
BEGIN
    BEGIN
        CALL store.sp_entregar_pedido('KS-1056', TIMESTAMP '2026-11-30 23:59');
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM NOT LIKE 'Inventario insuficiente para el SKU %' THEN RAISE; END IF;
        RAISE NOTICE '%', SQLERRM;
        RETURN;
    END;
    RAISE EXCEPTION 'KS-1056 se entregó pese al faltante';
END;
$$;

SELECT
    a.sku,
    a.inventario AS antes,
    e.inventario AS despues,
    a.inventario = e.inventario AS sin_cambios,
    e.estado,
    e.venta_unidades
FROM antes_1056 a
JOIN evidencia_entrega e ON e.pedido = a.pedido AND e.sku = a.sku
ORDER BY a.sku;

DROP VIEW pg_temp.evidencia_entrega;
DROP TABLE pg_temp.antes_1056;

CREATE OR REPLACE FUNCTION store.fn_validar_renglon_pedido()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_pedido store.orders%ROWTYPE;
    v_producto store.products%ROWTYPE;
    v_disponible INT;
BEGIN
    SELECT o.* INTO v_pedido FROM store.orders o WHERE o.id = NEW.order_id FOR UPDATE;
    IF NOT FOUND OR v_pedido.status <> 'PENDIENTE' THEN
        RAISE EXCEPTION 'Solo se agregan productos a un pedido pendiente';
    END IF;
    SELECT p.* INTO v_producto FROM store.products p WHERE p.id = NEW.product_id FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'El producto % no existe', NEW.product_id;
    END IF;
    IF NOT v_producto.is_active THEN
        RAISE EXCEPTION 'Producto descontinuado: %', v_producto.sku;
    END IF;

    PERFORM bs.id FROM store.branch_stock bs
    WHERE bs.branch_id = v_pedido.branch_id AND bs.product_id = NEW.product_id FOR UPDATE;
    v_disponible := store.fn_stock_disponible(v_pedido.branch_id, NEW.product_id);
    IF NEW.quantity > v_disponible THEN
        RAISE EXCEPTION 'SKU %: disponibles %, solicitadas %', v_producto.sku, v_disponible, NEW.quantity;
    END IF;
    NEW.unit_price := COALESCE(NEW.unit_price, v_producto.price);
    RETURN NEW;
END;
$$;

CREATE OR REPLACE TRIGGER trg_order_items_before_insert
BEFORE INSERT ON store.order_items
FOR EACH ROW EXECUTE FUNCTION store.fn_validar_renglon_pedido();

BEGIN;
-- Resultado de mostrador: SUP-CREA-300 = 119900.00 y BEB-ISO-600 = 6900.00 por unidad.
INSERT INTO store.orders (order_number, ordered_at, payment_method, member_id, branch_id)
VALUES (
    'KS-CAJA-0001', TIMESTAMP '2026-11-30 09:00', 'EFECTIVO',
    (SELECT m.id FROM commerce.members m WHERE m.document_number = '72928699'),
    (SELECT b.id FROM org.branches b WHERE b.name = 'Kinetika Cabecera')
);

INSERT INTO store.order_items (quantity, order_id, product_id)
VALUES (1, (SELECT o.id FROM store.orders o WHERE o.order_number = 'KS-CAJA-0001'),
           (SELECT p.id FROM store.products p WHERE p.sku = 'SUP-CREA-300'));

INSERT INTO store.order_items (quantity, unit_price, order_id, product_id)
VALUES (2, 6900, (SELECT o.id FROM store.orders o WHERE o.order_number = 'KS-CAJA-0001'),
                 (SELECT p.id FROM store.products p WHERE p.sku = 'BEB-ISO-600'));
COMMIT;

SELECT
    o.order_number AS pedido,
    p.sku,
    oi.quantity AS cantidad,
    p.price AS precio_catalogo,
    oi.unit_price AS precio_cobrado
FROM store.orders o
JOIN store.order_items oi ON oi.order_id = o.id
JOIN store.products p ON p.id = oi.product_id
WHERE o.order_number = 'KS-CAJA-0001'
ORDER BY p.sku;

-- ERROR: Solo se agregan productos a un pedido pendiente
-- INSERT INTO store.order_items (order_id, product_id, quantity)
-- SELECT o.id, p.id, 1 FROM store.orders o CROSS JOIN store.products p
-- WHERE o.order_number = 'KS-1001' AND p.sku = 'ACC-TOALLA';

-- ERROR: Producto descontinuado: ACC-CINTURON
-- INSERT INTO store.order_items (order_id, product_id, quantity)
-- SELECT o.id, p.id, 1 FROM store.orders o CROSS JOIN store.products p
-- WHERE o.order_number = 'KS-1059' AND p.sku = 'ACC-CINTURON';

-- ERROR: SKU SUP-WHEY-2K: disponibles 3, solicitadas 5
-- INSERT INTO store.order_items (order_id, product_id, quantity)
-- SELECT o.id, p.id, 5 FROM store.orders o CROSS JOIN store.products p
-- WHERE o.order_number = 'KS-1059' AND p.sku = 'SUP-WHEY-2K';
