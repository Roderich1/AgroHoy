# AgroHoy — Phase 9
Goal: Offline capture and strict, human-reviewed OCR for purchase notes and grain settlements.
Route: Codex only, local worktree, no commits/publishing; independent parallel units, then integration.
Checks: `dart run build_runner build`, `flutter analyze`, `flutter test`, and isolated proxy tests.

## Specs

- S1 — Roadmap: “Captura multi-página (1..N fotos por comprobante)”; “Auto-rotación (EXIF + giro manual 90°), recorte de bordes/perspectiva, mejora leve de contraste y compresión controlada (~1600 px lado mayor)”; “Hash SHA-256 local para detectar fotos duplicadas antes de procesar.”
- S2 — Roadmap: “Cola persistente offline (scan_jobs en Drift v5)”; “Estados: PENDIENTE_RED, PROCESANDO, LISTO_REVISION, CONFIRMADO, ERROR”; “procesarlas automáticamente al recuperar conexión.”
- S3 — Roadmap: “Backend Proxy Seguro + Extracción Estructurada (HttpInvoiceScannerService)”; “POST /v1/scan/extract”, “sin API keys en el APK”; accepts printed and handwritten purchase notes and grain settlements, preserving ambiguity for review.
- S4 — Roadmap: “Parseo estricto con ScaledDecimal (cero double)”; “foto con zoom/paneo arriba y formulario editable abajo”; “resaltando en amarillo/rojo solo los campos con confianza baja o diferencia aritmética”; “vincular productos desconocidos guardando el nuevo alias en producto_alias”.
- S5 — Roadmap: “Golden Test Set con fotos reales anonimizadas”; “Prueba completa en modo avión → encolado → reconexión → confirmación atómica.”
- S6 — User: “no hace falta que ocupes antigravity solo utiliza codex”.

## Tasks

- [x] T1 S1 — Parallel Codex: isolated JPEG preprocessing, EXIF/manual rotation, four-corner projective correction, downsize and source digest. Four focused tests passed.
- [x] T2 S2 — Parallel Codex: private additive Drift v5 queue, duplicate/lease checks and atomic confirmation. Migration and rollback tests passed. Risk items 1 and 4.
- [x] T3 S3/S4 — Parallel Codex: strict HTTP transport, exact decimal audit and authenticated reference proxy. 11 focused Flutter and five Node tests passed. Risk item 2.
- [x] T4 S1–S4 — Parent inline: purchase/grain entry points, zoomable evidence, edit/alias and atomic confirmation. 360 px widget and end-to-end simulated transport checks passed.
- [ ] T5 S5 — Local acceptance passed (150 Flutter and five Node tests), including independent probes. Production acceptance pending authenticated deployed endpoint, real anonymized golden photos, and Android/iOS airplane-mode exercise. No commits.

## Log

L1 — “muy ahora lo que quiero que me hagas las fasae 9 no hace falta que ocupes antigravity solo utiliza codex [ROADMAP_NEXT_PHASES.md](doc/ROADMAP_NEXT_PHASES.md)”

L2 — CodeGraph and read-only Codex exploration mapped the offline purchase stub, typed purchase/grain repositories and the v4 schema. Local test baseline previously recorded 121 tests. No existing authorized deployed OCR endpoint, operator session, or anonymized acceptance photos are supplied. Keep real network tests and document transfers out of scope until expressly authorized. Capture stores compressed bytes locally; the sync gateway must not send scan documents. Engram mirror pending.

L3 — Observed missing-module RED before T1–T3 and the end-to-end runner. Reused transitive cached image/http/crypto as direct dependencies. Retained the source digest through edits. Proof includes explicit v4→v5 plus pre-v4 migration paths, safe backup version match, callback rollback, and refusing duplicate confirmation. Backup contains the local SQLite pages; it is not automatic cloud sync.

L4 — Added foreground reconnect polling and session-only auth, with an explicit approved origin, no secrets logged or embedded and no documents sent during testing. HTTP extraction never saves business data. Mixed/unclear monetary suggestions are not imported into a mismatched currency field. On confirmation, the same DB transaction saves the receipt, selected aliases and scan record link. The first page is attached through the existing managed store; all pages remain in the scan.

L5 — Exact final local checks: dart run build_runner build (0), flutter analyze --no-pub (0 and no issues), flutter test --no-pub --reporter expanded (0, +148), node --test server/ocr_proxy.test.mjs (0, 5/5). RDD off; native read-only assessment reported unassessable on the unborn/untracked workspace. Independent Codex verification underway. No releases, external OCR calls, real receipts or commits.

L6 — Independent Codex review found no reproduced code blocker. Two probes passed in isolation and are now regression tests: wrong-kind/campaign rollback and simultaneous at-most-once confirmation, plus malformed authorization/redirect/error handling. Observed widget RED for the low-confidence palette; reused the app's adaptive amber/danger colors and passed the focused recheck. Final analyzer returned zero issues and the complete Flutter suite passed 150/150 (exit 0). The unchanged proxy had 5/5 passing; live production acceptance is still pending, not simulated as a pass.
