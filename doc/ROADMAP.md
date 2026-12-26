# ROADMAP — AgroHoy (App Móvil Flutter Offline-First)

Plan maestro desde las funciones offline verificadas hasta el lanzamiento en Android/iOS y la sincronización en la nube.

> **Última fase cerrada:** Fase 8, con [117 pruebas aprobadas](../odd/tasks/agrohoy-phase-8.md) y APK release generado (`67.1 MB`). Git está inicializado sin commits.

---

## Fases Completadas

### Fase 1 — Fundación, Esquema Drift y Motor FIFO/Prepagado ✅
- Scaffold Flutter Android/iOS, Feature-First + Clean Architecture, Riverpod, GoRouter (5 pestañas) y Material 3.
- Espejo SQLite (`lib/core/database/schema.drift`) con UUID v4, `PRAGMA foreign_keys = ON`, `sync_status` y `updated_at`.
- `ScaledDecimal` (escalas 2/4/6 sin `double`), `StockAllocationService` (multi-precio + prioridad prepagado propio → prepagado común → comprado FIFO + Kardex atómico) y `AplicacionCloneService` (`DOSIS_HA` / `CANTIDAD_FIJA`).
- CRUD offline de Campañas, Productores, Lotes y Catálogo de Productos con Alias.

### Fase 2 — Refuerzos del Motor, Compras y Bodega Offline ✅
- Operaciones de ajuste en `StockAllocationService`: `reassignConsumption`, `reverseItem`, `settlePendingShortage` y consulta de faltantes `PENDIENTE_FACTURA`.
- `ComprasRepository` con conversión exacta `USD -> BOB`, alerta no bloqueante `> 0,50 Bs`, clasificación por línea (`CAMPANA_ACTUAL`, `CAMPANA_FUTURA`, `TERCERO_POR_COBRAR`, `SIEMBRA_INOCULANTE`), flujo `POR_RECOGER -> RECIBIDO`, devoluciones parciales/totales (`DEVOLUCION_SIN_LOTE` si aún no se recibió) y fotos locales persistentes vía `image_picker`.
- `InventarioRepository` y UI completa de **Compras** (Notas, Por Recoger, Devoluciones, Terceros, Proveedores) y **Bodega** (capas `lotes_stock`, Saldos Iniciales/Prepagados, Kardex filtrable y alerta de faltantes).

---

### Fase 3 — Correcciones de Integridad + Módulo Completo de Aplicaciones ✅
**Objetivo:** Blindar los bugs de vistas/esquema detectados y reemplazar la pantalla base de Aplicaciones por el flujo completo de campo.

1. **Higiene y Migraciones:**
   - Repositorio Git inicializado y `.gitignore` verificado. No se creó un commit de base por instrucción del usuario.
   - Implementar estrategia de migración versionada en `AppDatabase` (`schemaVersion` incremental + tests de migración) y mantener sincronizados `database/schema.sql` y `lib/core/database/schema.drift`.
2. **Correcciones de Esquema y Vistas:**
   - `v_cuadre_fisico_campana`: calcular `total_aplicado` desde `SUM(aplicacion_item_consumos.cantidad_consumida)`, agregar `total_devuelto` desde devoluciones con lote y calcular `compras_netas`. Nunca derivar `total_aplicado` como `cantidad_inicial - cantidad_disponible`.
   - `v_auditoria_notas_compra`: separar `total_bruto_calculado_bs` (antes de devoluciones, comparado contra `total_declarado_bs`) de `total_neto_calculado_bs` (tras devoluciones).
   - `lotes_stock`: agregar `CHECK (es_prepagado = 1 OR propietario_productor_id IS NULL)`.
   - `aplicacion_items`: agregar columna `estado` (`ACTIVO` | `ANULADO`, default `ACTIVO`) y actualizarla dentro de `reverseItem`; excluir ítems `ANULADO` en listados y clonaciones.
   - `ScaledDecimal`: agregar helper de entrada para locale ES/BO (evitar fallos si se pega `1.484,82` o `1,484.82`).
3. **UI y Flujos de Aplicaciones (`lib/features/aplicaciones/`):**
   - Listado de fumigadas por campaña, productor y etapa (`1. Herbicida`, `2. Primer Fungicida`, etc.), mostrando costo bruto, descuento prepagado, neto a cobrar y costo/ha.
   - Formulario rápido de alta con búsqueda de producto por nombre canónico o alias, selector `DOSIS_HA` / `CANTIDAD_FIJA`, vista previa de lotes y política `block` vs. `pendingInvoice`. Los ajustes de una aplicación registrada se realizan desde el detalle mediante reasignación o anulación de ítems.
   - **Asistente de Clonación:** elegir una fumigada base, seleccionar N lotes/productores destino, activar/desactivar productos puntuales (`includedItemIds`), ajustar fecha (`fechaAplicacion`) y hectáreas (`targetAreaOverrides`), y previsualizar totales antes de confirmar en bloque atómico.
   - **Detalle expandible de consumo multi-lote:** ver exactamente de qué factura/lote salió cada parte (ej. `20 L @ 80 Bs + 24 L @ 92 Bs`), botón para **reasignar lote** (`reassignConsumption`) y botón para **anular ítem** (`reverseItem`) con confirmación.
   - Desde **Bodega**, conectar acción directa en cada alerta `PENDIENTE_FACTURA` para ejecutar `settlePendingShortage` eligiendo un lote real.
4. **Criterio de Cierre:**
   - Tests unitarios para `v_cuadre_fisico_campana` con devolución post-recepción, `v_auditoria_notas_compra` bruto vs. neto y `estado = ANULADO`.
   - Widget tests de alta de aplicación multi-precio, clonación con filtro de ítems, reasignación de lote y anulación.
   - `dart run build_runner build`, `flutter analyze` y `flutter test` exit 0.

---

### Fase 4 — Tratamiento de Semilla (Inoculantes) y Módulo de Cierre / Conciliación ✅
Seguimiento y evidencia: [bitácora de la Fase 4](../odd/tasks/agrohoy-phase-4.md).
1. **Tratamiento de Semilla / Inoculantes (`DOSIS_TN_SEMILLA`):**
   - Tablas `siembra_tratamientos` y `siembra_tratamiento_items` (migración v3) con cálculo exacto de toneladas desde `bolsas_semilla` × `peso_bolsa_kg` usando las mismas capas `lotes_stock`, devoluciones y conciliación automática separando subtotal foliar vs. subtotal inoculantes.
2. **Conciliación, Conteo Físico y Puente Financiero (`lib/features/conciliacion/`):**
   - Registro de conteos físicos inmutables (`conteos_fisicos`) distinguiendo explícitamente `0` contado de «sin contar», cálculo de desvío (`físico - teórico`) y valoración con semáforo de alertas.
   - Tablero en vivo en `CuadreHomePage` con Cuadre Físico, Puente Financiero (Caja) y Pendientes Operativos (`POR_RECOGER`, `PENDIENTE_FACTURA`, `CAMPANA_FUTURA`, `TERCERO_POR_COBRAR` con abonos en BOB).
3. **Cierre y Arrastre Transaccional de Campaña:**
   - `CampaignCloseService` y asistente de 4 pasos (`CampaignCloseWizardSheet`) desde `CuadreHomePage`: valida conteos completos y sin `PENDIENTE_FACTURA`, exige asignación/valoración manual por lote/propietario ante desvíos (con pre-llenado a un toque para lote común único), registra movimientos `AJUSTE_CONTEO`, bloquea escrituras sobre la campaña cerrada (`estado = CERRADA`) en todos los repositorios, traslada saldos disponibles como `lotes_stock` iniciales (`es_prepagado = 1`, `SALDO_INICIAL`), enlaza `conteos_fisicos.traspasado_campana_id` y traslada ítems `CAMPANA_FUTURA` recibidos (`es_prepagado = 0`, `COMPRA`) a la nueva campaña `ACTIVA`.
4. **Criterio de Cierre:**
   - Pruebas unitarias, widget tests a `360px` y prueba E2E completa (`test/campaign_close_e2e_test.dart`) con 3 productores, compras mixtas BOB/USD, devoluciones, inoculantes por `L/TN`, aplicaciones multi-precio + clonación, prepagado parcial, desvío asignado manualmente y arrastre exacto al centavo; `dart run build_runner build`, `flutter analyze` y `flutter test` (92 pruebas) exit 0.

---

### Fase 5 — Venta de Soya / Cosecha y Rentabilidad por Productor ✅
Seguimiento y evidencia: [bitácora de la Fase 5](../odd/tasks/agrohoy-phase-5.md).
1. **Modelo de Datos (`ventas` — Esquema v4):**
   - Tablas `liquidaciones_venta` y `entrega_grano_items` (`lib/core/database/ventas.drift` y `database/schema.sql`, migración v1/v2/v3 → v4) con soporte para ajustes negativos independientes (`-450 kg`), `peso_liquido_auditado_kg` y fotos locales vía `SalePhotoStore`.
   - Auditoría automática (`SaleAudit`) de discrepancias entre peso líquido, ticket de balanza y total impreso, incluyendo detección exacta de inversión de dígitos adyacentes (`43.502` vs `43.052 kg`).
2. **UI y Reporte Ejecutivo (`lib/features/ventas/`):**
   - Flujo desde `CuadreHomePage` (`/inicio/ventas`) con `VentasPage`, `SaleLiquidationFormSheet` y `SaleLiquidationDetailSheet` (alta/edición de viajes y ajustes, actualización de estado de pago, foto de boleta y bloqueo en campañas `CERRADA`).
   - Tablero comparativo por productor (`CampaignProfitabilityReport`): **Hectáreas · TN líquidas · Rendimiento (TN/ha) · Ingreso Bruto · Agroquímicos (Bruto/Neto) · Inoculantes · Margen Bruto tras insumos** y alertas automáticas ante desvíos anómalos de rendimiento (`±20%`).
3. **Criterio de Cierre:**
   - Pruebas de migración v4, pruebas de repositorio con casos reales de Prolega (5 viajes) y Gravetal (8 viajes + ajuste `-450 kg` + inversión de dígitos `43.502` vs `43.052 kg`) con asignación multi-productor, y widget test a `360px`; `dart run build_runner build`, `flutter analyze` y `flutter test` (98 pruebas) exit 0.

### Fase 6 — Exportación Profesional (Excel / PDF) y Respaldo Local ✅
**Objetivo:** Entregar liquidaciones listas para compartir por WhatsApp/imprimir y proteger los datos contra pérdida del teléfono.

1. **Exportador Excel (`.xlsx` usando paquete `excel`):**
   - Libro por productor (`ExcelExportService`) con 3 hojas: *Planilla Detallada* (`Cant. Aplicada`, `Stock Prepagado`, `Cant. a Cobrar`, `Precio`, `Bruto`, `Neto`, desglose de lotes y sección *Inoculantes*), *Resumen* y *Anexo de Notas*.
   - Libro general de campaña con 4 hojas: *Cuadre Físico*, *Puente Financiero*, *Cuentas por Cobrar*, *Ventas de Soya y Márgenes*.
   - Fórmulas dinámicas (`FormulaCellValue`) sin omisiones de filas en subtotales.
2. **Exportador PDF (`pdf`):**
   - Comprobante de liquidación A4 por productor (`PdfExportService`) con fecha, totales, detalle de prepagados, inoculantes, márgenes de cosecha (si existen) y firmas, más compartido nativo (`FileShareService` con `share_plus`).
3. **Respaldo y Restauración Local (Offline):**
   - `LocalBackupService` para exportar/importar `.zip` con copia consistente SQLite (`VACUUM INTO`), `manifest.json` y carpetas `purchase_photos/` + `sale_photos/`.
   - Validación de `PRAGMA integrity_check`, versión de esquema (`1..4`), tablas requeridas y `PRAGMA foreign_key_check` antes de reemplazar datos locales, con rebase de rutas de fotos al restaurar.
4. **Criterio de Cierre:**
   - Pruebas automatizadas de Excel/PDF (`export_excel_pdf_test.dart`), ciclo completo export → limpiar DB → restore (`local_backup_restore_test.dart`) y navegación UI a `360px` (`export_backup_widget_test.dart`); `dart run build_runner build`, `flutter analyze` y `flutter test` (102 pruebas) exit 0.

### Fase 7 — Asistencia por Foto (OCR) y Sincronización Cloud (Cliente Offline-First) ✅
**Objetivo:** Reducir el tiempo de carga manual y permitir que varios socios/encargados trabajen sobre la misma campaña mediante contratos desacoplados listos para conectar un endpoint/Supabase real.

1. **Pre-llenado desde Foto de Nota (`InvoiceScannerService`):**
   - Contrato desacoplado (`InvoiceScannerService` + `OfflineInvoiceScannerService`) sin API keys hardcodeadas en el APK, conectado desde `PurchaseFormSheet` (`Pre-llenar OCR`).
   - Pantalla de revisión humana (`OcrReviewSheet`) y matching difuso (`ProductAliasMatcher`) contra `productos` + `producto_alias`; degradación limpia a captura manual con la foto adjunta cuando no hay conexión.
2. **Sincronización Offline-First (`SyncEngine` + `RemoteSyncGateway`):**
   - Infraestructura local (`SyncInfrastructure`: `sync_cursors`, `sync_tombstones`, `sync_apply_guard`, `sync_photo_uploads` y triggers de cambios/borrados en las 19 tablas) sin alterar el esquema v4.
   - Motor `SyncEngine` con cola (`sync_status = PENDING` → `SYNCED` / `ERROR`), comparación `updated_at` (LWW), idempotencia por UUID v4, `movimientos_kardex` append-only, prioridad del ledger Kardex al recalcular `lotes_stock.cantidad_disponible`, subida deduplicada de fotos e indicador discreto superior (`SyncStatusBanner`: *Sin conexión · N cambios pendientes · Sincronizado*) en `AppShell`.
   - *(Pendiente para despliegue multi-dispositivo real: conectar un adaptador `RemoteSyncGateway` contra PostgreSQL/Supabase con auth/RLS y un endpoint OCR HTTP).*
3. **Criterio de Cierre:**
   - Tests de idempotencia ante ACK perdido, convergencia concurrente multi-dispositivo por Kardex, lote sobrevendido, triggers/tombstones/LWW, matching difuso de alias, fallback offline y UI a `360px` (`sync_engine_test.dart`, `ocr_alias_matcher_test.dart`, `ocr_and_sync_widget_test.dart`); `dart run build_runner build`, `dart analyze` y `flutter test` (114 pruebas) exit 0.

### Fase 8 — Pulido de Campo, Builds Nativos y Lanzamiento Móvil ✅
**Objetivo:** Garantizar estabilidad real en teléfonos Android/iOS en condiciones de campo (sol, una mano, poca señal).

1. **UX de Campo y Rendimiento:**
   - `AppTheme` con `MaterialTapTargetSize.padded` y áreas táctiles ≥ 48 dp, feedback de errores en español y estados vacíos útiles.
   - Paginación incremental virtualizada (`PaginatedListView`) en Kardex, Compras y Aplicaciones, y compresión acotada de fotos (`1600×1600`, calidad `78`) en `PurchasePhotoStore` y `SalePhotoStore`.
2. **Verificación de Build y Seguridad:**
   - Auditoría de `AndroidManifest.xml`, `ios/Runner/Info.plist` y `android/app/build.gradle.kts` (sin keystore ni credenciales en el repo).
   - `flutter build apk --release` ejecutado con éxito (`build/app/outputs/flutter-apk/app-release.apk`, `67.1 MB`). *(Prueba manual en teléfono físico y firma con keystore de producción pendientes al distribuir).*
3. **Pruebas de Aceptación y Documentación:**
   - Smoke test E2E de aceptación (`phase8_smoke_e2e_test.dart`) y pruebas de paginación/compresión (`paginated_list_and_photo_test.dart`), más guía completa en `README.md`; `dart analyze` y `flutter test` (117 pruebas) exit 0.
