# AGENTS.md — Reglas Maestras del Proyecto

## Identidad del Proyecto
Aplicación móvil en **Flutter** (offline-first) para gestionar compras centralizadas de agroquímicos, control de inventario por capas de costo (FIFO), registro de aplicaciones agrícolas por productor/hectárea y conciliación financiera automática de campañas compartidas.

## Documentación Obligatoria antes de Escribir Código
1. `doc/PROJECT_CONTEXT.md` — Problema real, flujo operativo y casos de borde reales.
2. `doc/DOMAIN_RULES.md` — Invariantes contables y reglas del motor de inventario/precios.
3. `database/schema.sql` — Fuente de verdad del modelo de datos.

## Invariantes Críticos (NUNCA ROMPER)
1. **Separar hecho agronómico de desglose financiero:** Un `AplicacionItem` es UNA sola fila (ej. 44 L aplicados), pero puede consumir de 1 o N `LoteStock` con precios distintos (ej. 20 L de Factura A + 24 L de Factura B) mediante `AplicacionItemConsumo`.
2. **Stock Prepagado nunca borra historial técnico:** Un lote con `es_prepagado = true` suma al `costo_bruto_bs` (trazabilidad de costo real del cultivo) pero aporta `0.00 Bs` al `costo_neto_cobrar_bs`.
3. **Clasificación por línea de factura, no por cabecera:** Una misma nota de venta puede contener insumos de `CAMPANA_ACTUAL`, `CAMPANA_FUTURA` y `TERCERO_POR_COBRAR` simultáneamente.
4. **Cero pérdida de precisión:** Usar tipos decimales exactos o centavos/milésimas en cálculos monetarios y de dosis; redondear únicamente en presentación (UI/PDF/Excel).
5. **Escalable a N productores:** Prohibido hardcodear productores, etapas fijas o columnas por persona. Todo se agrupa dinámicamente por `campana_lote_id` y `productor_id`.
6. **Offline-first obligatorio:** El usuario trabaja en campo/galpón sin señal. Toda escritura debe persistir primero en base local (Drift/SQLite) con UUID v4 generado en cliente y sincronizarse luego.

## Convenciones de Ingeniería (Flutter)
- Arquitectura **Feature-First + Clean Architecture** (`data`, `domain`, `presentation`).
- Gestión de estado: **Riverpod** (o Bloc, mantener consistencia en todo el repo).
- Persistencia local: **Drift (SQLite)** espejando `database/schema.sql`.
- Toda operación que modifique `lotes_stock.cantidad_disponible` y cree `aplicacion_item_consumos` + `movimientos_kardex` debe ejecutarse dentro de una **transacción atómica**.
- Escribir pruebas unitarias obligatorias para el motor FIFO, cálculo de prepagados y validaciones de totales de factura.
