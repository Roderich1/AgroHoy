# AgroHoy — Phase 12
Objective: field UX, PDF typography, behavior-preserving refactoring, and Android build preparation.
Delivery: Codex, local working tree, no commits, credentials, remote deployment, or Play Store upload. Verification: focused checks, `flutter analyze --no-pub`, `flutter test --no-pub` and local Android builds when available.

## Specs

- S1 — “Botón de acción rápida (Speed Dial / accesos directos) en Inicio para las 4 tareas más frecuentes: Escanear/Cargar Nota, Nueva Fumigada, Registrar Venta y Anotar Movimiento de Caja.”
- S2 — “Teclado numérico regional optimizado (sin peleas con . y ,) y autocompletado inteligente de últimos precios/dosis usados.”
- S3 — “Revisión de contraste en modo claro (badges, totales y alertas), tipografía tabular (fontFeatures: [FontFeature.tabularFigures()]) para alinear columnas de montos y botones ≥ 48 dp en toda la app.”
- S4 — “Incrustar fuente TTF (ej. Roboto o NotoSans) en PdfExportService para garantizar tildes, ñ y símbolos limpios en todos los dispositivos Android/iOS.”
- S5 — “Modularizar gradualmente seed_treatments_sheet.dart, campaign_close_wizard_sheet.dart, purchase_form_sheet.dart, compras_repository.dart y application_form_sheet.dart en subcomponentes y casos de uso más pequeños sin alterar el comportamiento probado.”
- S6 — “Firma de producción automatizada, compilación --split-per-abi (APKs de ~20–25 MB) / App Bundle (.aab) para Play Store y pruebas en dispositivo real (cámara, permisos, rotación, restauración de backup externo y persistencia).”

## Tasks

- [x] T1 S1/S3 (local scope) — Inline: real purchase, scan, field application and sale flows use the selected campaign; closed campaigns cannot enter writes. Cash action is explicitly disabled, pending Phase 11. Stronger light-mode contrast, tabular digits and measured 48 dp targets for the updated controls.
- [x] T2 S2/S5 — Codex parallel: dot/comma input and explicit editable suggestions for purchase prices and application doses. Extracted line editors and private repository models; no save/schema changes. Focused checks: 31 tests passed.
- [x] T3 S4 — Codex parallel: licensed Roboto Regular/Bold embedded offline. Independent render and extraction preserved Spanish text and observed symbols; broader scripts and physical-device viewers were not tested.
- [x] T4 S5 — Inline: split seed detail, form and editors; extract campaign-close summary and UI parts. Existing end-to-end tests remained green. Refactoring is incremental; some files remain over 1,000 lines.
- [x] T5 S6 (configuration) — Codex parallel: explicit release signing source (environment or file), no debug fallback, and device QA instructions. Risk items 2 and 5. Real certificates and publication are not authorized.
- [ ] T6 S1–S6 — Full local Flutter, eight signing fixture checks and a three-ABI Android debug build passed. Phase 11 cash integration, signed production APK/AAB and physical acceptance remain open.

## Log

L1 — “quiero que me hagas la fase 12 ahora realizalo bien”

L2 — Earlier Phase 11 has exact proration but no operational cash ledger. The quick-action surface cannot pretend to record cash or route it to the inventory financial bridge. Phase 10 production integration is still off. Local implementation can proceed independently of those limitations. Engram mirror pending.

L3 — Test-first failures confirmed the missing shortcut, weak light-mode contrast and a 40 dp notice action. The 48 dp sync control changes the initial viewport on narrow displays; the existing physical-count test now reveals the lazy producer section before checking it and still exercises unobstructed repeated entry. No mocks were substituted for Home write forms. `flutter analyze --no-pub` reported no issues; `flutter test --no-pub --reporter expanded` passed 180 tests, including the test that measures and dismisses the physical-count notice.

L4 — Gradle in the real Android project (offline) rejected `:app:verifyReleaseSigning` with no explicit signing source. Independent isolated Kotlin/Gradle probes confirmed malformed signing values block direct APK packaging and bundle signing; the cases are retained in `scripts/test-android-signing.ps1`. RDD was off, and no tracked Git base was available for native diff assessment. No commits, APK installs, live secrets, or remote publishing were performed.

L5 — The eight isolated signing checks passed. `:app:assembleDebug` ran offline with ABI splitting and produced `armeabi-v7a`, `arm64-v8a` and `x86_64` in `build/app/outputs/flutter-apk/`. `apksigner verify` passed for all three; each contains only its target native ABI and both Roboto font assets. These are debug builds, not signed production deliverables, and their sizes do not validate the release target. Older release files in the build cache did not come from this phase and are not evidence. No camera, rotation, backup restore or persistence was tested on physical Android/iOS hardware in this phase.
