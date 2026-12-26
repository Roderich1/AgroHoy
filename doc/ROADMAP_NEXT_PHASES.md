AgroHoy — Roadmap de Siguientes Fases (v2.0)

Plan de evolución posterior a la Fase 8.5 (Hotfix Pre-Producción) para llevar AgroHoy de una app offline de agroquímicos/ventas a una plataforma completa de campo, multi-dispositivo y con escaneo inteligente de comprobantes.

Fase 9 — Escaneo Inteligente de Comprobantes (OCR Real + Cola Offline)

Estado: implementada y verificada localmente. La aceptación en producción queda pendiente de un endpoint autenticado, fotos reales anonimizadas y la prueba en dispositivo con modo avión. Véase [bitácora](../odd/tasks/agrohoy-phase-9.md) y [configuración del proxy](../server/README.md).

Objetivo: Eliminar la carga manual repetitiva de notas de venta manuscritas, facturas impresas y liquidaciones de grano, manteniendo siempre la confirmación humana antes de afectar inventario o caja.

Alcance técnico y funcional

Pre-procesamiento local en el teléfono:

Captura multi-página (1..N fotos por comprobante).

Auto-rotación (EXIF + giro manual 90°), recorte de bordes/perspectiva, mejora leve de contraste y compresión controlada (~1600 px lado mayor) para ahorrar datos en campo.

Hash SHA-256 local para detectar fotos duplicadas antes de procesar.

Cola persistente offline (scan_jobs en Drift v5):

Estados: PENDIENTE_RED, PROCESANDO, LISTO_REVISION, CONFIRMADO, ERROR.

Permite sacar fotos en el galpón sin señal y procesarlas automáticamente al recuperar conexión.

Backend Proxy Seguro + Extracción Estructurada (HttpInvoiceScannerService):

Reemplazar OfflineInvoiceScannerService por un cliente HTTP (dio/http) apuntando a un endpoint autenticado propio (POST /v1/scan/extract), sin API keys en el APK.

Modelo multimodal con salida JSON estricta capaz de leer:

Notas de compra manuscritas e impresas (tachaduras 420 → 390, moneda mixta USD/BOB, tipo de cambio al pie × 6,96, notas al margen como "por recoger", "Para Verano 26/27", "debo").

Liquidaciones de grano (Prolega, Gravetal, correcciones en bolígrafo sobre tablas impresas y etiquetas de productor en los bordes).

Auditoría determinista en Dart + Pantalla de Revisión Lado a Lado:

Parseo estricto con ScaledDecimal (cero double) y chequeo automático de cantidad × precio == subtotal y SUM(subtotales) == total.

UX de revisión dividida: foto con zoom/paneo arriba y formulario editable abajo, resaltando en amarillo/rojo solo los campos con confianza baja o diferencia aritmética.

Botón rápido para vincular productos desconocidos guardando el nuevo alias en producto_alias para futuros escaneos.

Criterio de cierre:

Golden Test Set con fotos reales anonimizadas (nota USD con TC, nota con tachaduras/devolución, ítem de tercero, campaña futura, error aritmético en papel y boleta rotada).

Prueba completa en modo avión → encolado → reconexión → confirmación atómica.

Fase 10 — Sincronización Cloud Multi-Dispositivo (Supabase / PostgreSQL)

Estado: iniciada en local. Ya están el transporte autenticado por revisiones, el SQL de sincronización por organización y campaña, y la protección contra borrados del Kardex. La app sigue sin activar el transporte cloud: faltan el aislamiento de datos locales por cuenta/campaña, la aplicación de cambios en Drift y la prueba de fotos y permisos entre dos dispositivos. Seguimiento: [Fase 10](../odd/tasks/agrohoy-phase-10.md).

Objetivo: Permitir que varios socios o encargados trabajen sobre la misma campaña desde distintos teléfonos sin perder la experiencia 100% offline-first.

Alcance técnico y funcional

Adaptador real de RemoteSyncGateway:

Reemplazar OfflineRemoteSyncGateway por un cliente autenticado contra PostgreSQL/Supabase con control de acceso por organización/campaña (admin, operador, productor_lectura).

Corrección del flujo de fotos en SyncEngine:

Subir fotos a Object Storage y mapear local_path ↔ remote_key en el payload sincronizado para que el dispositivo B descargue y cachee las imágenes locales automáticamente.

Resolución robusta de conflictos:

Reemplazar la comparación por reloj local (DateTime.now()) por timestamps asignados por el servidor o reloj híbrido (HLC) para evitar que un teléfono con hora desfasada pise cambios válidos.

Mantener el Kardex (movimientos_kardex) como fuente de verdad append-only para reconciliar lotes_stock.

UX de sincronización discreta:

Indicador claro en cabecera: Sin conexión · N cambios pendientes · Sincronizado, con pantalla de diagnóstico para resolver conflictos puntuales si aparecen.

Fase 11 — Liquidación Integral, Costos Operativos y Caja Común

Estado: completada y verificada localmente (offline). Costos operativos no agroquímicos integrados en `CampaignProfitabilityReport` y `VentasPage`, libro de caja común con cuentas de socios y verificaciones, exportaciones Excel/PDF de liquidación integral y cierre de caja común, rutas `/inicio/costos` y `/inicio/caja`, espejo PostgreSQL en `database/schema.sql` y registro en `SyncInfrastructure`. La integración cloud sigue fuera de alcance (Fase 10). Seguimiento: [Fase 11](../odd/tasks/agrohoy-phase-11.md).

Objetivo: Reemplazar por completo los Excels externos y el cuaderno de caja común, unificando todos los costos y movimientos de dinero de la campaña en una sola app.

Alcance técnico y funcional

Costos Operativos No-Agroquímicos por Productor:

Registro y prorrateo de: semilla en bolsas (y ventas de semilla a terceros), abono base, fletes de insumos y de grano (Bs/TN), cosecha por hectárea menos diésel, trabajos de tractor/maquinaria y turriles de diésel.

Integración directa en CampaignProfitabilityReport para mostrar Margen Neto Real (no solo tras agroquímicos).

Libro Diario / Caja Común:

Registro de ingresos (pagos de industria, devoluciones, intereses bancarios con RC-IVA 13%) y egresos clasificados por campaña y categoría, separando explícitamente gastos agrícolas de gastos personales/familiares y préstamos a terceros.

Saldo corrido verificable contra el saldo real de cuenta/caja.

Cuenta Corriente entre Socios y Arrastres:

Registro de anticipos en efectivo por socio, fondos de campañas anteriores (ej. saldo arrastrado de Invierno anterior) y compensaciones cruzadas entre socios (deudas internas o grano compartido).

Exportación Excel/PDF de la Liquidación Integral por Socio y el Cierre de Caja Común.

Fase 12 — Pulido UX de Campo, Refactorización y Publicación

Estado: mejoras locales implementadas y verificadas: accesos de campo, entrada decimal, sugerencias, contraste, PDF con fuente incrustada, refactorización gradual y configuración de firma Android. Compilaron tres APK de depuración por ABI, con la fuente incluida. El acceso de caja ya está habilitado y conectado a `CashMovementFormSheet` (Fase 11). El APK/AAB de producción firmado y la validación en dispositivos siguen pendientes. Ver [registro de Fase 12](../odd/tasks/agrohoy-phase-12.md) y [guía Android](ANDROID_RELEASE.md).

Objetivo: Hacer la app más rápida de operar con una sola mano bajo el sol, reducir la deuda técnica de archivos grandes y dejarla lista para distribución continua.

Mejoras de UX de Campo

Flujo rápido con una mano:

Botón de acción rápida (Speed Dial / accesos directos) en Inicio para las 4 tareas más frecuentes: Escanear/Cargar Nota, Nueva Fumigada, Registrar Venta y Anotar Movimiento de Caja.

Teclado numérico regional optimizado (sin peleas con . y ,) y autocompletado inteligente de últimos precios/dosis usados.

Legibilidad bajo luz solar directa:

Revisión de contraste en modo claro (badges, totales y alertas), tipografía tabular (fontFeatures: [FontFeature.tabularFigures()]) para alinear columnas de montos y botones ≥ 48 dp en toda la app.

PDF con soporte Unicode completo:

Incrustar fuente TTF (ej. Roboto o NotoSans) en PdfExportService para garantizar tildes, ñ y símbolos limpios en todos los dispositivos Android/iOS.

Refactorización y Release

División de archivos monolíticos (> 1.000 líneas):

Modularizar gradualmente seed_treatments_sheet.dart, campaign_close_wizard_sheet.dart, purchase_form_sheet.dart, compras_repository.dart y application_form_sheet.dart en subcomponentes y casos de uso más pequeños sin alterar el comportamiento probado.

Distribución móvil profesional:

Firma de producción automatizada, compilación --split-per-abi (APKs de ~20–25 MB) / App Bundle (.aab) para Play Store y pruebas en dispositivo real (cámara, permisos, rotación, restauración de backup externo y persistencia).
