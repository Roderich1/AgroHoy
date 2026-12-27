import 'dart:convert';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/aplicaciones/data/seed_treatment_repository.dart';
import 'package:agrohoy/features/apuntes/data/field_notes_repository.dart';
import 'package:agrohoy/features/asistente/data/campaign_detail_retriever.dart';
import 'package:agrohoy/features/asistente/data/campaign_snapshot_builder.dart';
import 'package:agrohoy/features/asistente/domain/campaign_assistant_models.dart';
import 'package:agrohoy/features/asistente/presentation/campaign_assistant_providers.dart';
import 'package:agrohoy/features/asistente/presentation/campaign_assistant_sheet.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/data/third_party_payments_repository.dart';
import 'package:agrohoy/features/costos_operativos/data/operating_costs_repository.dart';
import 'package:agrohoy/features/costos_operativos/domain/operating_cost_models.dart';
import 'package:agrohoy/features/exportacion/data/file_share_service.dart';
import 'package:agrohoy/features/exportacion/presentation/exportacion_providers.dart';
import 'package:agrohoy/features/ventas/data/ventas_repository.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final class _FakeShareService extends FileShareService {
  String? lastSharedText;
  String? lastSharedSubject;

  @override
  Future<void> shareText(String text, {String? subject}) async {
    lastSharedText = text;
    lastSharedSubject = subject;
  }
}

void _setCompactViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> _settleShort(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
}

Future<({String campaignId, Campana campaign, String closedCampaignId})>
_seedRichCampaign(AppDatabase db) async {
  final campRepo = CampanasRepository(db);
  final catRepo = CatalogoRepository(db);
  final comprasRepo = ComprasRepository(db);
  final thirdRepo = ThirdPartyPaymentsRepository(db);
  final appRepo = AplicacionesRepository(db);
  final seedRepo = SeedTreatmentRepository(db);
  final ventasRepo = VentasRepository(db);
  final cashRepo = CashLedgerRepository(db);
  final costsRepo = OperatingCostsRepository(db);
  final notesRepo = FieldNotesRepository(db);

  final closedId = await campRepo.createCampana(
    nombre: 'Invierno 2025',
    estado: CampanaEstados.activa,
    fechaInicio: '2025-05-01',
    fechaFin: '2025-09-30',
  );
  final campaignId = await campRepo.createCampana(
    nombre: 'Verano 2026',
    estado: CampanaEstados.activa,
    fechaInicio: '2026-01-10',
  );

  final anaId = await campRepo.createProductor(nombre: 'Ana Perez');
  final brunoId = await campRepo.createProductor(nombre: 'Bruno Lopez');

  final closedPlotId = await campRepo.createLote(
    campanaId: closedId,
    productorId: anaId,
    nombreLote: 'Viejo',
    hectareasScale2: 2000, // 20 ha
  );
  final anaPlotId = await campRepo.createLote(
    campanaId: campaignId,
    productorId: anaId,
    nombreLote: 'Norte',
    hectareasScale2: 1000, // 10 ha
  );
  await campRepo.createLote(
    campanaId: campaignId,
    productorId: brunoId,
    nombreLote: 'Sur',
    hectareasScale2: 1000, // 10 ha
  );

  // Add a grain sale to the closed campaign for comparison.
  await ventasRepo.createLiquidation(
    SaleLiquidationDraft(
      campaignId: closedId,
      industry: 'Fino',
      paymentDate: '2025-09-20',
      paymentState: SalePaymentStates.pagada,
      pricePerTonneScale4: 21000000, // Bs 2100/TN
      printedTotalCents: 10500000, // Bs 105000.00
      items: [
        GrainDeliveryItemDraft(
          plotId: closedPlotId,
          guideNumber: 'G-OLD',
          plate: 'OLD-999',
          entryDate: '2025-09-10',
          netWeightKgScale4: 500000000, // 50 TN
          discountKgScale4: 0,
        ),
      ],
    ),
  );
  await (db.update(db.campanas)..where((t) => t.id.equals(closedId))).write(
    const CampanasCompanion(estado: Value(CampanaEstados.cerrada)),
  );

  final supplierId = await comprasRepo.createSupplier(
    name: 'AgroCentro',
    phone: '70012345',
  );
  final glifoId = await catRepo.createProducto(
    nombreCanonico: 'Glifosato 75%',
    unidad: 'L',
    categoria: 'HERBICIDA',
  );
  await catRepo.createAlias(productoId: glifoId, alias: 'Roundup Max');
  final inocId = await catRepo.createProducto(
    nombreCanonico: 'Inoculante Turbo',
    unidad: 'L',
    categoria: 'INOCULANTE',
  );

  // Mixed BOB + USD + third-party purchase note.
  final noteResult = await comprasRepo.createPurchaseNote(
    PurchaseDraft(
      campaignId: campaignId,
      supplierId: supplierId,
      number: 'NV-404',
      date: '2026-01-15',
      currency: PurchaseCurrencies.bob,
      exchangeRate: 69600, // 6.96
      declaredCents: 219200, // Bs 1000 + Bs 696 + Bs 496 = Bs 2192.00
      lines: [
        PurchaseLineDraft(
          productId: glifoId,
          quantity: 100000, // 10 L
          unitPriceOriginal: 1000000, // Bs 100/L = Bs 1000.00
          currency: PurchaseCurrencies.bob,
          destination: PurchaseDestinations.campanaActual,
          deliveryState: PurchaseDeliveryStates.recibido,
        ),
        PurchaseLineDraft(
          productId: inocId,
          quantity: 100000, // 10 L
          unitPriceOriginal: 100000, // USD 10/L -> Bs 69.60/L = Bs 696.00
          currency: PurchaseCurrencies.usd,
          destination: PurchaseDestinations.siembraInoculante,
          deliveryState: PurchaseDeliveryStates.recibido,
        ),
        PurchaseLineDraft(
          productId: glifoId,
          quantity: 40000, // 4 L
          unitPriceOriginal: 1240000, // Bs 124/L = Bs 496.00
          currency: PurchaseCurrencies.bob,
          destination: PurchaseDestinations.terceroPorCobrar,
          thirdPartyName: 'Carlos Tercero',
          deliveryState: PurchaseDeliveryStates.recibido,
        ),
      ],
    ),
  );
  final thirdPartyItem = await (db.select(db.notaCompraItems)
        ..where(
          (t) =>
              t.notaCompraId.equals(noteResult.noteId) &
              t.destino.equals(PurchaseDestinations.terceroPorCobrar),
        ))
      .getSingle();
  await thirdRepo.recordPayment(
    itemId: thirdPartyItem.id,
    date: '2026-01-20',
    amountCents: 20000, // Bs 200.00
    notes: 'Abono parcial',
  );

  // Foliar application (4 L Glifosato).
  await appRepo.createApplication(
    ApplicationDraft(
      campaignId: campaignId,
      plotId: anaPlotId,
      stageOrder: 2,
      stageName: 'Herbicida',
      area: 1000,
      date: '2026-01-22',
      items: [
        ApplicationItemDraft(
          productId: glifoId,
          value: 40000, // 4 L
          mode: ApplicationCalculationModes.cantidadFija,
        ),
      ],
    ),
  );

  // Seed treatment (20 bags x 40 kg = 0.8 TN, 1 L fixed Inoculante).
  await seedRepo.createTreatment(
    SeedTreatmentDraft(
      campaignId: campaignId,
      plotId: anaPlotId,
      date: '2026-01-16',
      bagCount: 20,
      bagWeightKg: 400000, // 40 kg
      lines: [
        SeedTreatmentLineDraft(
          productId: inocId,
          mode: SeedTreatmentCalculationModes.cantidadFija,
          quantityScale4: 10000, // 1 L
        ),
      ],
    ),
  );

  // Grain sale with guide & plate.
  await ventasRepo.createLiquidation(
    SaleLiquidationDraft(
      campaignId: campaignId,
      industry: 'Gravetal',
      paymentDate: '2026-04-01',
      paymentState: SalePaymentStates.pagada,
      pricePerTonneScale4: 20000000, // Bs 2000/TN
      printedTotalCents: 5000000, // Bs 50000.00
      items: [
        GrainDeliveryItemDraft(
          plotId: anaPlotId,
          guideNumber: 'G-778',
          plate: '4521XYZ',
          entryDate: '2026-03-25',
          netWeightKgScale4: 250000000, // 25 TN
          discountKgScale4: 0,
        ),
      ],
    ),
  );

  // Cash movement + verification + partner compensation.
  await cashRepo.recordMovement(
    campaignId: campaignId,
    category: CashCategory.openingBalance,
    date: '2026-01-11',
    description: 'Caja apertura',
    grossCents: 300000, // Bs 3000.00
  );
  await cashRepo.recordVerification(
    campaignId: campaignId,
    date: '2026-01-25',
    observedCents: 299500,
    reference: 'Arqueo #1',
  );
  await cashRepo.recordCompensation(
    campaignId: campaignId,
    date: '2026-01-26',
    fromProducerId: anaId,
    toProducerId: brunoId,
    amountCents: 15000,
    description: 'Cruce gasoil',
  );

  // Operating cost with producer allocation.
  await costsRepo.save(
    OperatingCostDraft(
      campaignId: campaignId,
      date: '2026-01-28',
      kind: OperatingCostKind.grainFreight,
      detail: 'Flete soya Gravetal',
      recordingMode: OperatingCostRecordingMode.directAmount,
      originalUnitPriceScale4: 6000000, // Bs 600.00
      allocationBasis: OperatingAllocationBasis.equal,
      producerIds: {anaId, brunoId},
    ),
  );

  // Physical count row.
  final nowMicros = AppDatabase.nowMicros();
  await db.into(db.conteosFisicos).insert(
        ConteosFisicosCompanion.insert(
          id: AppDatabase.newId(),
          campanaId: campaignId,
          productoId: glifoId,
          fechaConteo: '2026-04-02',
          cantidadTeorica: 60000, // 6 L
          cantidadFisica: 58000, // 5.8 L
          valorUnitRefBs: const Value(1000000),
          observaciones: const Value('Merma mínima'),
          createdAt: Value(nowMicros),
          updatedAt: Value(nowMicros),
        ),
      );

  // Pending field note with full text.
  await notesRepo.createNote(
    campaignId: campaignId,
    date: '2026-04-03',
    note: 'Revisar factura de flete con chofer Marcos',
    estimatedAmountCents: 45000,
  );

  final campaign = await (db.select(
    db.campanas,
  )..where((t) => t.id.equals(campaignId))).getSingle();
  return (
    campaignId: campaignId,
    campaign: campaign,
    closedCampaignId: closedId,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Full base snapshot + CampaignDetailRetriever cover all 9 scopes with exact ScaledDecimal and byte guard',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      try {
        final seeded = await _seedRichCampaign(db);
        final summary = await CampaignSnapshotBuilder(db).build(
          seeded.campaignId,
          now: DateTime(2026, 4, 15),
        );
        final baseJson = summary.toBoundedJson();

        // Base layer enrichments.
        expect(summary.otherCampaignsCount, 1);
        expect(baseJson['loadedScopes'], isEmpty);
        expect(
          baseJson['availableScopes'],
          equals(AssistantDetailScopes.all),
        );
        final pendingNotes = baseJson['fieldNotes'] as List<Object?>;
        expect(pendingNotes, hasLength(1));
        expect(
          (pendingNotes.first as Map<String, Object?>)['note'],
          'Revisar factura de flete con chofer Marcos',
        );
        final suppliers = baseJson['suppliers'] as List<Object?>;
        expect(suppliers, hasLength(1));
        expect(
          (suppliers.first as Map<String, Object?>)['name'],
          'AgroCentro',
        );
        final thirdParties = baseJson['thirdParties'] as List<Object?>;
        expect(thirdParties, hasLength(1));
        expect(
          (thirdParties.first as Map<String, Object?>)['balanceBs'],
          'Bs 296.00',
        );
        final cash = baseJson['cash'] as Map<String, Object?>;
        expect(cash['byCategory'], isNotEmpty);
        expect(cash['latestVerification'], isNotNull);
        expect(cash['compensationsTotalBs'], 'Bs 150.00');
        final operatingByCat =
            baseJson['operatingCostsByCategory'] as List<Object?>;
        expect(operatingByCat, hasLength(1));
        final otherSummary =
            baseJson['otherCampaignsSummary'] as List<Object?>;
        expect(otherSummary, hasLength(1));
        expect(
          (otherSummary.first as Map<String, Object?>)['name'],
          'Invierno 2025',
        );

        // Scope detection across all 9 intents.
        final retriever = CampaignDetailRetriever(db);
        final entities = await retriever.loadEntityNames(seeded.campaignId);
        expect(
          retriever.detectScopesForQuestion(
            'Detalle de la nota NV-404 de AgroCentro en USD',
            supplierNames: entities.supplierNames,
          ),
          contains(AssistantDetailScopes.purchasesFull),
        );
        expect(
          retriever.detectScopesForQuestion(
            '¿Qué dosis aplicamos en la fumigada del lote Norte?',
            plotNames: entities.plotNames,
          ),
          contains(AssistantDetailScopes.applicationsFull),
        );
        expect(
          retriever.detectScopesForQuestion(
            '¿Cuánto inoculante se usó en las bolsas de semilla?',
          ),
          contains(AssistantDetailScopes.seedTreatments),
        );
        expect(
          retriever.detectScopesForQuestion(
            '¿Qué camión y guía G-778 entregó la soya?',
          ),
          contains(AssistantDetailScopes.grainSalesFull),
        );
        expect(
          retriever.detectScopesForQuestion(
            'Muéstrame el arqueo de caja y las compensaciones',
          ),
          contains(AssistantDetailScopes.cashLedgerFull),
        );
        expect(
          retriever.detectScopesForQuestion(
            '¿Cómo se repartió el flete?',
          ),
          contains(AssistantDetailScopes.operatingCostsFull),
        );
        expect(
          retriever.detectScopesForQuestion(
            '¿Dónde se aplicó Roundup Max?',
            productNamesAndAliases: entities.productNamesAndAliases,
          ),
          containsAll([
            AssistantDetailScopes.warehouseKardex,
            AssistantDetailScopes.applicationsFull,
          ]),
        );
        expect(
          retriever.detectScopesForQuestion(
            '¿Qué abonos hizo el tercero y qué apuntes pendientes hay?',
          ),
          contains(AssistantDetailScopes.thirdPartiesAndNotes),
        );
        expect(
          retriever.detectScopesForQuestion(
            'Comparar con la campaña anterior de invierno',
          ),
          contains(AssistantDetailScopes.otherCampaigns),
        );

        // Load all 9 scopes and verify exact ScaledDecimal values.
        final details = await retriever.loadScopes(
          seeded.campaignId,
          AssistantDetailScopes.all.toSet(),
        );
        expect(details.keys.toSet(), AssistantDetailScopes.all.toSet());

        final purchases = details[AssistantDetailScopes.purchasesFull]!
            as Map<String, Object?>;
        final noteItems = ((purchases['notes']! as List<Object?>).first
                as Map<String, Object?>)['items']!
            as List<Object?>;
        expect(noteItems, hasLength(3));

        final sales = details[AssistantDetailScopes.grainSalesFull]!
            as Map<String, Object?>;
        final trip = (((sales['liquidations']! as List<Object?>).first
                    as Map<String, Object?>)['trips']!
                as List<Object?>)
            .first as Map<String, Object?>;
        expect(trip['guide'], 'G-778');
        expect(trip['plate'], '4521XYZ');

        final cashDetails = details[AssistantDetailScopes.cashLedgerFull]!
            as Map<String, Object?>;
        expect((cashDetails['verifications']! as List<Object?>), hasLength(1));
        expect((cashDetails['compensations']! as List<Object?>), hasLength(1));

        final costsDetails = details[AssistantDetailScopes.operatingCostsFull]!
            as Map<String, Object?>;
        final splits = ((costsDetails['costs']! as List<Object?>).first
                as Map<String, Object?>)['splits']!
            as List<Object?>;
        expect(splits, hasLength(2));

        final whDetails = details[AssistantDetailScopes.warehouseKardex]!
            as Map<String, Object?>;
        expect((whDetails['physicalCounts']! as List<Object?>), hasLength(1));
        expect((whDetails['kardexMovements']! as List<Object?>), isNotEmpty);

        final tpDetails = details[AssistantDetailScopes.thirdPartiesAndNotes]!
            as Map<String, Object?>;
        final payments = ((tpDetails['thirdPartyAccounts']! as List<Object?>)
                .first as Map<String, Object?>)['payments']!
            as List<Object?>;
        expect(payments, hasLength(1));

        final otherDetails = details[AssistantDetailScopes.otherCampaigns]!
            as Map<String, Object?>;
        expect((otherDetails['campaigns']! as List<Object?>), hasLength(1));

        // Verify byte guard trims deterministically under 480 KiB.
        final hugeDetails = <String, Object?>{
          AssistantDetailScopes.warehouseKardex: <String, Object?>{
            'kardexMovements': List<Map<String, Object?>>.generate(
              1500,
              (i) => <String, Object?>{
                'reference': 'Movimiento #$i ${'x' * 400}',
              },
            ),
          },
        };
        final trimmed = retriever.buildEnrichedPayload(
          basePayload: baseJson,
          loadedDetails: hugeDetails,
        );
        final trimmedBytes = utf8.encode(jsonEncode(trimmed)).length;
        expect(trimmedBytes, lessThanOrEqualTo(480 * 1024));
        expect(
          ((trimmed['details']! as Map<String, Object?>)[AssistantDetailScopes
                  .warehouseKardex]!
              as Map<String, Object?>)['truncated'],
          isTrue,
        );
      } finally {
        await db.close();
      }
    },
  );

  testWidgets(
    'CampaignAssistantSheet resolves requestScopes transparently in 2 steps without looping',
    timeout: const Timeout(Duration(seconds: 30)),
    (tester) async {
      _setCompactViewport(tester);
      final db = AppDatabase(NativeDatabase.memory());
      late Campana campaign;
      await tester.runAsync(() async {
        campaign = (await _seedRichCampaign(db)).campaign;
      });

      final seenSnapshots = <Map<String, Object?>>[];
      var callCount = 0;

      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              campaignAssistantAskProvider.overrideWithValue(({
                required String question,
                required Map<String, Object?> snapshot,
                List<AssistantChatTurn> history = const <AssistantChatTurn>[],
              }) async {
                callCount++;
                seenSnapshots.add(snapshot);
                if (callCount == 1) {
                  return const CampaignAssistantAnswer(
                    answer: 'Voy a revisar las ventas detalladas.',
                    dataSufficient: false,
                    requestScopes: [AssistantDetailScopes.grainSalesFull],
                  );
                }
                return const CampaignAssistantAnswer(
                  answer: 'La guía G-778 fue entregada en placa 4521XYZ.',
                  highlights: ['Guía G-778 · Placa 4521XYZ · 25 TN'],
                  dataSufficient: true,
                  requestScopes: [AssistantDetailScopes.grainSalesFull],
                );
              }),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(body: CampaignAssistantSheet(campaign: campaign)),
            ),
          ),
        );
        await _settleShort(tester);

        await tester.enterText(
          find.byKey(const ValueKey<String>('assistant-question-input')),
          'Dame ese dato puntual',
        );
        await tester.tap(find.byTooltip('Enviar pregunta'));
        await _settleShort(tester);

        expect(callCount, 2);
        expect(seenSnapshots[0]['loadedScopes'], isEmpty);
        expect(
          seenSnapshots[1]['loadedScopes'],
          contains(AssistantDetailScopes.grainSalesFull),
        );
        final secondDetails =
            seenSnapshots[1]['details']! as Map<String, Object?>;
        expect(
          secondDetails.containsKey(AssistantDetailScopes.grainSalesFull),
          isTrue,
        );
        expect(
          find.text('La guía G-778 fue entregada en placa 4521XYZ.'),
          findsOneWidget,
        );
        expect(find.text('Datos consultados: Ventas'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await _settleShort(tester);
        await tester.runAsync(db.close);
      }
    },
  );

  testWidgets(
    'CampaignAssistantSheet supports Copy, Share, and Clear in light and dark modes at 360x800',
    timeout: const Timeout(Duration(seconds: 30)),
    (tester) async {
      _setCompactViewport(tester);
      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      final fakeShare = _FakeShareService();
      final db = AppDatabase(NativeDatabase.memory());
      late Campana campaign;
      await tester.runAsync(() async {
        campaign = (await _seedRichCampaign(db)).campaign;
      });

      try {
        for (final entry in <(String, ThemeData)>[
          ('scope-light', AppTheme.light()),
          ('scope-dark', AppTheme.dark()),
        ]) {
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey(entry.$1),
              overrides: [
                appDatabaseProvider.overrideWithValue(db),
                fileShareServiceProvider.overrideWithValue(fakeShare),
                campaignAssistantAskProvider.overrideWithValue(({
                  required String question,
                  required Map<String, Object?> snapshot,
                  List<AssistantChatTurn> history = const <AssistantChatTurn>[],
                }) async {
                  return const CampaignAssistantAnswer(
                    answer: 'Hay Bs 3000.00 disponibles en caja.',
                    highlights: ['Caja: Bs 3000.00'],
                    followUps: ['Ver arqueo'],
                    dataSufficient: true,
                  );
                }),
              ],
              child: MaterialApp(
                theme: entry.$2,
                home: Scaffold(
                  body: CampaignAssistantSheet(campaign: campaign),
                ),
              ),
            ),
          );
          await _settleShort(tester);

          // Compare chip visible because a second campaign exists.
          expect(find.text('Comparar con otras campañas'), findsOneWidget);
          expect(find.text('Detalle de compras y proveedores'), findsOneWidget);

          await tester.tap(find.text('Resumen de caja y por cobrar'));
          await _settleShort(tester);

          expect(
            find.text('Hay Bs 3000.00 disponibles en caja.'),
            findsOneWidget,
          );

          await tester.tap(find.text('Copiar'));
          await _settleShort(tester);
          expect(copiedText, contains('Hay Bs 3000.00 disponibles en caja.'));
          expect(find.text('Respuesta copiada.'), findsOneWidget);

          await tester.tap(find.text('Compartir'));
          await _settleShort(tester);
          expect(
            fakeShare.lastSharedText,
            contains('Hay Bs 3000.00 disponibles en caja.'),
          );
          expect(fakeShare.lastSharedSubject, contains('Verano 2026'));

          await tester.tap(find.byTooltip('Limpiar conversación'));
          await _settleShort(tester);
          expect(find.text('Resumen de caja y por cobrar'), findsOneWidget);
          expect(
            find.text('Hay Bs 3000.00 disponibles en caja.'),
            findsNothing,
          );
          expect(tester.takeException(), isNull);
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await _settleShort(tester);
        await tester.runAsync(db.close);
      }
    },
  );
}
