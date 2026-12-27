# AgroHoy Release `v1.9.0+30` — Copiloto de Campaña con Acceso Total en 2 Capas

## Estado
- **Esquema Drift:** `AppDatabase.currentSchemaVersion = 12` (sin cambios)
- **Dependencias nuevas (`pubspec.yaml` / Gradle / `server/ocr_proxy.mjs`):** `0`
- **Modo:** 100% offline (`--no-pub`), sin `git commit`, sin despliegue remoto
- **Firma release:** `:app:verifyReleaseSigning` intacto (**8/8 PASS**)

## Bloques

### Bloque 1 — Gateway `POST /v1/assistant/ask` con `requestScopes` (`server/ocr_proxy.mjs`)
- [x] Exportar `assistantDetailScopes` (9 ámbitos permitidos)
- [x] Ampliar límites (`640 KiB` body, `512 KiB` snapshot, `800` chars pregunta, `8` turnos / `800` chars historial, `4096` output tokens, `4000` answer, `10` highlights, `4` followUps)
- [x] Agregar `requestScopes` opcional en `geminiAssistantSchema`, `normalizeAssistantAnswer` (omitido cuando vacío), `isValidAssistantAnswer` y `buildAssistantPrompt`
- [x] Mantener intactos `defaultThinkingBudgetForModel(model)` y `fieldViolations` logging
- [x] Actualizar `server/README.md` y ampliar `server/ocr_proxy.test.mjs` (**19/19 PASS**)

### Bloque 2 — Capa Base Completa + `CampaignDetailRetriever` (9 Scopes)
- [x] Agregar `AssistantDetailScopes`, `requestScopes` en `CampaignAssistantAnswer` y `otherCampaignsCount` en `CampaignSnapshotSummary`
- [x] Enriquecer `CampaignSnapshotBuilder` (lotes, proveedores, bodega completa con promedio ponderado exacto `BigInt`, desgloses de caja/costos, terceros, apuntes completos, `otherCampaignsSummary`, `loadedScopes`/`availableScopes`)
- [x] Crear `lib/features/asistente/data/campaign_detail_retriever.dart` (detección determinista por keywords/entidades, carga one-shot de los 9 scopes y guardia UTF-8 de `480 KiB`)

### Bloque 3 — Orquestación en 2 Pasos y UX en `CampaignAssistantSheet`
- [x] Actualizar `HttpInvoiceScannerService.askAssistant` (`800` chars, últimos `8` turnos, timeout `45 s`)
- [x] Exponer `campaignDetailRetrieverProvider` en `campaign_assistant_providers.dart`
- [x] Orquestar 2 pasos automáticos (`requestScopes`, máx. 1 ronda extra), historial de `8` turnos, `Limpiar conversación`, 2 chips nuevos, `'Datos consultados: ...'`, `Copiar` y `Compartir`

### Bloque 4 — Pruebas, Documentación y APKs QA `v1.9.0+30`
- [x] Actualizar `pubspec.yaml` (`1.9.0+30`), `README.md`, `server/README.md` y `doc/GUIA_PRUEBA_APP.md`
- [x] Crear `test/release_v1_9_0_copilot_full_data_test.dart` (`360×800`, claro y oscuro) — **3/3 PASS** (`1s`)
- [x] `flutter analyze --no-pub` — `No issues found! (ran in 3.4s)` (`exit 0`)
- [x] `flutter test --no-pub` — **398/398 All tests passed!** (`exit 0`, `1m02s`)
- [x] `node --test server/ocr_proxy.test.mjs` — **19/19 PASS** (`exit 0`, `334.7872ms`)
- [x] `flutter build apk --debug --split-per-abi --no-pub` (`40.8s`) + `flutter build apk --debug --no-pub` (`7.3s`)
- [x] Copia y verificación `apksigner verify --print-certs` (V2 Android Debug `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`):
  - `build/qa/AgroHoy-qa-v1.9.0-arm64.apk` · `109 910 469` bytes · SHA-256 `a7240beeea96a4bebe901d61205fceba1117ab8f5cc8a8c30c3a0ea6b93d51b9`
  - `build/qa/AgroHoy-qa-v1.9.0-universal.apk` · `186 778 196` bytes · SHA-256 `8b229e08472b106f5652c88b3bd4f9f908b5bb0de604f6dac7bd0761c7777933`
- [x] `scripts/test-android-signing.ps1` (`-GradleHome` cached 9.3.1, `-JavaHome jdk-21.0.10`) — **8/8 PASS** (`43s`)
