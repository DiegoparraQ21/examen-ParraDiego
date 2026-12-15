# Kinetika Store

La tienda registra los productos que cada sede tiene en su vitrina y los que los socios pidieron para recoger. El inventario permite saber cuánto queda disponible y el kárdex identifica cada entrada de mercancía y cada salida por entrega.

## Ejecución

**El primer bloque de `01_ddl_store.sql` elimina por completo la base `kinetika` y la crea de nuevo.** Para reproducir todo el examen desde cero, usa una instancia de pruebas. Si ya trabajas en una base `kinetika` con datos que quieres conservar, conéctate a ella y ejecuta únicamente desde el comentario **FIN DEL DDL BASE DE KINETIKA**. Ese bloque reconstruye el esquema `store` y elimina los datos anteriores de la tienda.

| Orden | Archivo | Qué hace |
|---|---|---|
| 1 | `01_ddl_store.sql` | Contiene el DDL original seguido de los tres tipos y las cinco tablas de la tienda. |
| 2 | `02_dml_examen.sql` | Carga la semilla oficial del profesor. La última consulta debe mostrar ocho filas con `OK`. |
| 3 | `03_examen_store.sql` | Registra el reabastecimiento y la cancelación, ejecuta las cinco consultas y la bonificación, y finalmente crea y prueba la función, el procedimiento y el trigger. |

Desde la carpeta `examen`, para una **instancia de pruebas** con PostgreSQL 18, abre SQL Shell (`psql`) o la terminal de VS Code con `psql` conectado y ejecuta:

```text
\set ON_ERROR_STOP on
\encoding UTF8
\i 01_ddl_store.sql
\i 02_dml_examen.sql
\i 03_examen_store.sql
```

El bloque original utiliza `\c`, un comando de `psql`. Los ejercicios de noviembre consultan las ventas antes de las pruebas de entrega y mostrador. Para repetir el ejercicio con los mismos datos, vuelve a ejecutar el bloque de `store` del primer archivo, el segundo archivo y luego el tercero.

## Diagrama entidad-relación

Las entidades de la tienda pertenecen a `store`. Las dos entidades externas son `org.branches` y `commerce.members`.

```mermaid
erDiagram
    branches ||--o{ branch_stock : almacena
    products ||--o{ branch_stock : tiene
    branches ||--o{ orders : entrega
    members ||--o{ orders : solicita
    orders ||--o{ order_items : contiene
    products ||--o{ order_items : aparece
    branch_stock ||--o{ stock_movements : registra
    orders o|--o{ stock_movements : origina
```

| Clave foránea externa | Destino |
|---|---|
| `store.branch_stock.branch_id` | `org.branches.id` |
| `store.orders.branch_id` | `org.branches.id` |
| `store.orders.member_id` | `commerce.members.id` |

Los pedidos reutilizan el tipo `commerce.payment_method`. La consulta de bonificación relaciona cada comprador con su rutina más reciente en `training.routines`.

## Precio de catálogo y precio cobrado

`products.price` guarda el precio vigente. Cada renglón conserva en `order_items.unit_price` el valor cobrado en ese pedido. Así, un cupón o un cambio posterior de catálogo respeta el importe histórico de la venta. Los reportes multiplican el precio del renglón por su cantidad.

## Reglas del negocio

| Regla | Dónde se cumple |
|---|---|
| RT-01 y RT-02. Catálogo e inventario | SKU único, categoría enumerada, precio positivo y estado activo obligatorio. Cada sede tiene un único saldo por producto y el saldo admite cero. |
| RT-03 a RT-06. Pedido, pago y origen | El número del pedido es único. Las FK identifican socio y sede. El estado inicial es pendiente. Los controles vinculan entrega con estado, verifican su fecha y exigen una referencia única para pagos electrónicos. En efectivo la referencia queda vacía. La web carece de versión y en mostrador se omiten sistema, versión y cupón. |
| RT-07 y RT-08. Renglones y movimientos | El par pedido–producto es único. Cantidad y precio del renglón son positivos. El kárdex exige tipo, motivo, cantidad positiva e inventario de origen. Únicamente una venta lleva pedido y toda venta debe llevarlo. |
| RT-09. Disponibilidad | La función resta al stock físico las cantidades pendientes de esa sede. El trigger valida estado del pedido, producto activo y disponibilidad cuando agrega un renglón. |
| RT-10. Entrega completa | El procedimiento bloquea el pedido y sus existencias, valida todos los renglones contra el inventario físico y después descuenta, genera movimientos y marca la entrega. Un error revierte la llamada entera. |
| RT-11. Ventas | Para el recaudo se usa la fecha de entrega y el estado entregado. Los pedidos cancelados quedan fuera de las ventas, la demanda y el stock comprometido. |
| RT-12. Identificadores | Las cinco tablas generan el ID mediante `GENERATED ALWAYS AS IDENTITY`. |

### Por qué la función es STABLE

`store.fn_stock_disponible` lee inventario, pedidos y renglones. Para los mismos parámetros usa la misma instantánea dentro de una consulta. Una entrega, una cancelación o una reposición pueden cambiar su respuesta en una sentencia posterior. Devuelve `NULL` si la sede o el producto no existen. Para una combinación válida sin inventario parte de cero y descuenta lo pendiente.

### Por qué el trigger es BEFORE INSERT

El trigger examina y modifica `NEW` antes de guardar el renglón. Así puede completar un precio omitido con el de catálogo antes de comprobar `NOT NULL`, conservar un precio explícito y rechazar una reserva que exceda el stock disponible.

## Comprobaciones con la semilla oficial

| Momento | Resultado |
|---|---|
| Carga del archivo 02 | Ocho controles correctos. En la tienda hay 16 productos, 55 inventarios, 60 pedidos, 105 renglones y 53 movimientos. |
| Después del DML del día | Hay 57 inventarios y 57 movimientos. De los 60 pedidos, quedan 5 pendientes, 51 entregados y 4 cancelados. |
| Entrega de KS-1055 | ACC-SHAKER pasa de 15 a 14 y SUP-WHEY-1K de 18 a 17. Se registran dos ventas a las 10:00 del 30 de noviembre. |
| Rechazo de KS-1056 | Falta SUP-PRE-300. El pedido sigue pendiente. Sus dos saldos conservan las 5 unidades de SUP-CREA-300 y las 2 de SUP-PRE-300. |
| Mostrador KS-CAJA-0001 | La creatina recibe el precio de catálogo de 119.900 y las dos bebidas conservan el precio indicado de 6.900 por unidad. |
