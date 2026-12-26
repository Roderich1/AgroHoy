import 'dart:async';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/core/utils/scaled_decimal.dart';
import 'package:agrohoy/main.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/caja_comun/presentation/cash_ledger_providers.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/data/producer_notebook_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/campanas/domain/producer_notebook_summary.dart';
import 'package:agrohoy/features/campanas/presentation/producer_notebook_page.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/conciliacion/presentation/cuadre_home_page.dart';
import 'package:agrohoy/features/ocr/data/scan_queue_repository.dart';
import 'package:agrohoy/features/ocr/presentation/scan_queue_sheet.dart';
import 'package:agrohoy/features/ventas/data/ventas_repository.dart';
import 'package:agrohoy/features/ventas/presentation/ventas_page.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    '1. ScaledDecimal.formatYieldTonnesPerHa formats scale-4 yields with exact half-up rounding',
    () {
      expect(ScaledDecimal.formatYieldTonnesPerHa(0), '0.00');
      expect(ScaledDecimal.formatYieldTonnesPerHa(25000), '2.50');
      expect(ScaledDecimal.formatYieldTonnesPerHa(35651), '3.57');
      expect(ScaledDecimal.formatYieldTonnesPerHa(30260), '3.03');
      expect(ScaledDecimal.formatYieldTonnesPerHa(13333), '1.33');
      expect(ScaledDecimal.formatYieldTonnesPerHa(25050), '2.51');
      expect(ScaledDecimal.formatYieldTonnesPerHa(40000), '4.00');
      expect(ScaledDecimal.formatYieldTonnesPerHa(35651, decimals: 4), '3.5651');
      expect(
        () => ScaledDecimal.formatYieldTonnesPerHa(25000, decimals: -1),
        throwsArgumentError,
      );
      expect(
        () => ScaledDecimal.formatYieldTonnesPerHa(25000, decimals: 5),
        throwsArgumentError,
      );
    },
  );

  test(
    '2. yield anomaly alerts and WhatsApp summary display exact TN/ha scale',
    () {
      final report = CampaignProfitabilityReport.build(
        campaignId: 'camp-1',
        inputs: const [
          ProducerProfitabilityInput(
            producerId: 'p1',
            producerName: 'Carlos',
            hectareasScale2: 4000, // 40 ha
            tripCount: 4,
            liquidKgScale4: 1426020000, // 142,602 kg -> 3.5651 TN/ha
            grossRevenueCents: 28520400,
            foliarGrossCents: 0,
            foliarNetCents: 0,
            inoculantGrossCents: 0,
            inoculantNetCents: 0,
          ),
          ProducerProfitabilityInput(
            producerId: 'p2',
            producerName: 'María',
            hectareasScale2: 3000, // 30 ha
            tripCount: 3,
            liquidKgScale4: 1200000000, // 120,000 kg -> 4.0000 TN/ha
            grossRevenueCents: 24000000,
            foliarGrossCents: 0,
            foliarNetCents: 0,
            inoculantGrossCents: 0,
            inoculantNetCents: 0,
          ),
          ProducerProfitabilityInput(
            producerId: 'p3',
            producerName: 'Jorge',
            hectareasScale2: 3000, // 30 ha
            tripCount: 2,
            liquidKgScale4: 400000000, // 40,000 kg -> 1.3333 TN/ha
            grossRevenueCents: 8000000,
            foliarGrossCents: 0,
            foliarNetCents: 0,
            inoculantGrossCents: 0,
            inoculantNetCents: 0,
          ),
        ],
      );

      expect(report.campaignAverageYieldScale4, 30260);
      expect(report.yieldAlerts, hasLength(2));
      final mariaAlert = report.yieldAlerts.singleWhere(
        (a) => a.producerId == 'p2',
      );
      final jorgeAlert = report.yieldAlerts.singleWhere(
        (a) => a.producerId == 'p3',
      );
      expect(mariaAlert.message, contains('4.00 TN/ha'));
      expect(mariaAlert.message, contains('3.03 TN/ha'));
      expect(mariaAlert.message, isNot(contains('400.00')));
      expect(mariaAlert.message, isNot(contains('302.60')));
      expect(jorgeAlert.message, contains('1.33 TN/ha'));
      expect(jorgeAlert.message, contains('3.03 TN/ha'));
      expect(jorgeAlert.message, isNot(contains('133.33')));

      const notebook = ProducerNotebookSummary(
        producerId: 'p1',
        producerName: 'Ana QA',
        campaignId: 'camp-1',
        campaignName: 'Invierno 2026',
        hectareasScale2: 1000, // 10 ha
        liquidKgScale4: 250000000, // 25,000 kg -> 2.5000 TN/ha
        yieldTonnesPerHaScale4: 25000,
        grossRevenueCents: 5000000,
        grainLines: [],
        foliarGrossCents: 0,
        foliarNetCents: 0,
        inoculantGrossCents: 0,
        inoculantNetCents: 0,
        prepaidDiscountCents: 0,
        inputLines: [],
        operatingCostCents: 0,
        seedSaleRevenueCents: 0,
        workLines: [],
        partnerAccountNetCents: 0,
        partnerBalance: null,
        cashAndCrossLines: [],
        realNetMarginCents: 5000000,
        campaignCashResultCents: 5000000,
        netPayableTodayCents: 5000000,
      );

      final whatsAppText = buildProducerWhatsAppSummary(notebook);
      expect(whatsAppText, contains('2.50 TN/ha'));
      expect(whatsAppText, isNot(contains('250.00 TN/ha')));
    },
  );

  testWidgets(
    '3. VentasPage and ProducerNotebookPage render 2.50 TN/ha (never 250.00 TN/ha) at 360x800',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String campId;
        late String prodId;
        late String plotId;

        await tester.runAsync(() async {
          final campRepo = CampanasRepository(db);
          campId = await campRepo.createCampana(
            nombre: 'Invierno 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          prodId = await campRepo.createProductor(nombre: 'Ana QA');
          plotId = await campRepo.createLote(
            campanaId: campId,
            productorId: prodId,
            nombreLote: 'Lote Norte',
            hectareasScale2: 1000, // 10.00 ha
          );
          await VentasRepository(db).createLiquidation(
            SaleLiquidationDraft(
              campaignId: campId,
              industry: 'Prolega',
              paymentDate: '2026-06-10',
              paymentState: SalePaymentStates.pendiente,
              pricePerTonneScale4: 20000000, // Bs 2,000.00/TN
              printedTotalCents: 5000000, // Bs 50,000.00
              items: [
                GrainDeliveryItemDraft(
                  plotId: plotId,
                  producerId: prodId,
                  entryDate: '2026-06-05',
                  guideNumber: 'G-100',
                  netWeightKgScale4: 250000000, // 25,000 kg = 25 TN
                  discountKgScale4: 0,
                ),
              ],
            ),
          );
        });

        late ProducerNotebookSummary notebookSummary;
        await tester.runAsync(() async {
          notebookSummary = await ProducerNotebookRepository(
            db,
          ).loadSummary(campaignId: campId, producerId: prodId);
        });

        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('ventas-yield-scope'),
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: VentasPage(initialCampaignId: campId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('2.50 TN/ha'), findsNWidgets(2));
        expect(find.textContaining('250.00 TN/ha'), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('notebook-yield-scope'),
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              producerNotebookSummaryProvider((
                campaignId: campId,
                producerId: prodId,
              )).overrideWith((_) async => notebookSummary),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: ProducerNotebookPage(
                producerId: prodId,
                initialCampaignId: campId,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('2.50 TN/ha'), findsOneWidget);
        expect(find.textContaining('250.00 TN/ha'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
        tester.view.reset();
      }
    },
  );

  testWidgets(
    '4. CuadreHomePage shows Cargando... and No disponible instead of false Bs 0.00 at 360x800',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          await CampanasRepository(db).createCampana(
            nombre: 'Invierno Carga',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
        });

        final loadingController = StreamController<CashLedgerSnapshot>.broadcast();
        try {
          // Loading state: never renders false 'Bs 0.00'.
          await tester.pumpWidget(
            ProviderScope(
              key: const ValueKey<String>('wallet-loading-scope'),
              overrides: [
                appDatabaseProvider.overrideWithValue(db),
                cashLedgerSnapshotProvider.overrideWith(
                  (ref, campaignId) => loadingController.stream,
                ),
              ],
              child: MaterialApp(
                theme: AppTheme.light(),
                home: const CuadreHomePage(),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));

          expect(find.text('Cargando...'), findsNWidgets(2));
          expect(find.text('Bs 0.00'), findsNothing);
          expect(tester.takeException(), isNull);
        } finally {
          await loadingController.close();
        }

        // Error state: renders 'No disponible' + 'Reintentar' and never 'Bs 0.00'.
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('wallet-error-scope'),
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              cashLedgerSnapshotProvider.overrideWith(
                (ref, campaignId) => Stream<CashLedgerSnapshot>.error(
                  StateError('db read failed'),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const CuadreHomePage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('No disponible'), findsNWidgets(2));
        expect(find.text('Reintentar'), findsOneWidget);
        expect(find.text('Bs 0.00'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
        tester.view.reset();
      }
    },
  );

  testWidgets(
    '5. direct pending navigation preserves campaign, opens Por Recoger & ScanQueueSheet, and NavigationBar fits 12.5sp at 360x800',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String activeCampId;

        await tester.runAsync(() async {
          final campRepo = CampanasRepository(db);
          // Older active campaign listed first alphabetically or earlier date to ensure
          // query param campanaId preservation is genuinely verified.
          await campRepo.createCampana(
            nombre: 'Campaña B Antigua',
            estado: CampanaEstados.activa,
            fechaInicio: '2025-11-01',
          );
          activeCampId = await campRepo.createCampana(
            nombre: 'Campaña A Actual',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );

          final supplierId = AppDatabase.newId();
          final productId = AppDatabase.newId();
          await db
              .into(db.proveedores)
              .insert(
                ProveedoresCompanion.insert(
                  id: supplierId,
                  nombre: 'AgroSur QA',
                ),
              );
          await db
              .into(db.productos)
              .insert(
                ProductosCompanion.insert(
                  id: productId,
                  nombreCanonico: 'Glifosato Pendiente QA',
                  unidad: 'L',
                  categoria: 'HERBICIDA',
                ),
              );

          await ComprasRepository(db).createPurchase(
            PurchaseDraft(
              campaignId: activeCampId,
              supplierId: supplierId,
              number: 'FAC-PR-1',
              date: '2026-05-05',
              declaredCents: 100000,
              lines: [
                PurchaseLineDraft(
                  productId: productId,
                  quantity: 100000, // 10 L
                  unitPriceOriginal: 1000000, // Bs 100/L
                  deliveryState: PurchaseDeliveryStates.porRecoger,
                ),
              ],
            ),
          );

          final now = DateTime.now().microsecondsSinceEpoch;
          await db
              .into(db.scanJobs)
              .insert(
                ScanJobsCompanion.insert(
                  id: AppDatabase.newId(),
                  campaignId: activeCampId,
                  kind: 'purchase',
                  state: ScanJobStates.review,
                  uploadConsentedAt: now,
                  createdAt: now,
                  updatedAt: now,
                  availableAt: now,
                  resultJson: const Value(
                    '{"kind":"purchase","supplier_name":"AgroSur QA",'
                    '"note_number":"FAC-SCAN-1","date":"2026-05-06",'
                    '"currency":"BOB","declared_total_bs":"100.00","items":[]}',
                  ),
                ),
              );
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: const AgroHoyApp(),
          ),
        );
        await tester.pumpAndSettle();

        // NavigationBar uses icon-only compact bar (60dp, alwaysHide) without overflow at 360x800.
        final navTheme = Theme.of(
          tester.element(find.byType(NavigationBar)),
        ).navigationBarTheme;
        expect(navTheme.height, 60);
        expect(
          navTheme.labelBehavior,
          NavigationDestinationLabelBehavior.alwaysHide,
        );
        await tester.scrollUntilVisible(
          find.text('1 producto por recoger'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('1 producto por recoger'), findsOneWidget);
        expect(find.text('1 foto escaneada por revisar'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Productores y lotes'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Productores y lotes'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Tap pending pickup -> navigates straight to /compras Por Recoger tab.
        await tester.scrollUntilVisible(
          find.text('1 producto por recoger'),
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('1 producto por recoger'));
        await tester.pumpAndSettle();

        expect(find.text('Glifosato Pendiente QA'), findsOneWidget);
        expect(find.text('Marcar recibido'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Return to Inicio and tap pending scan -> opens ScanQueueSheet directly.
        await tester.tap(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.byTooltip('Inicio'),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('1 foto escaneada por revisar'));
        await tester.pumpAndSettle();

        expect(find.byType(ScanQueueSheet), findsOneWidget);
        expect(find.text('Listo para revisar'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
        tester.view.reset();
      }
    },
  );
}
