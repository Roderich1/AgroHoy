import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/apuntes/data/field_notes_repository.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/data/producer_notebook_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/campanas/domain/producer_notebook_summary.dart';
import 'package:agrohoy/features/campanas/presentation/producer_notebook_page.dart';
import 'package:agrohoy/features/costos_operativos/data/operating_costs_repository.dart';
import 'package:agrohoy/features/costos_operativos/domain/operating_cost_models.dart';
import 'package:agrohoy/features/exportacion/data/file_share_service.dart';
import 'package:agrohoy/features/exportacion/presentation/exportacion_providers.dart';
import 'package:agrohoy/features/ventas/data/ventas_repository.dart';
import 'package:agrohoy/main.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeShareService extends FileShareService {
  final List<({String text, String? subject})> sharedTexts = [];

  @override
  Future<void> shareText(String text, {String? subject}) async {
    sharedTexts.add((text: text, subject: subject));
  }
}

void main() {
  testWidgets(
    'Hoy screen renders wallet, 2x2 grid, pending inbox and closing hub in light & dark mode at 360px',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          final campaigns = CampanasRepository(db);
          final campId = await campaigns.createCampana(
            nombre: 'Invierno 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final prodId = await campaigns.createProductor(nombre: 'Ana');
          await campaigns.createLote(
            campanaId: campId,
            productorId: prodId,
            nombreLote: 'Norte',
            hectareasScale2: 1000,
          );
          await CashLedgerRepository(db).recordMovement(
            campaignId: campId,
            category: CashCategory.openingBalance,
            date: '2026-05-01',
            description: 'Saldo inicial',
            grossCents: 150000,
          );
          await FieldNotesRepository(db).createNote(
            campaignId: campId,
            date: '2026-05-02',
            note: 'Revisar factura flete',
          );
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: const AgroHoyApp(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Hoy'), findsOneWidget);
        expect(find.text('Caja disponible'), findsOneWidget);
        expect(find.text('Por cobrar'), findsOneWidget);
        expect(find.text('Bs 1500.00'), findsOneWidget);
        expect(find.text('Foto de Nota'), findsOneWidget);
        expect(find.text('Anotar Fumigada'), findsOneWidget);
        expect(find.text('Anotar Plata'), findsOneWidget);
        expect(find.text('Camión de Soya'), findsOneWidget);
        expect(find.text('+ Apunte rápido (5 seg)'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('1 apunte por ordenar'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Te falta resolver'), findsOneWidget);
        expect(find.text('1 apunte por ordenar'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey<String>('theme-mode-toggle')),
          -250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.byKey(const ValueKey<String>('theme-mode-toggle')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey<String>('theme-mode-toggle')));
        await tester.pumpAndSettle();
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
    'ProducerNotebookPage matches exact cents across 4 blocks and shares WhatsApp text',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());
      final fakeShare = _FakeShareService();

      try {
        late String campId;
        late String anaId;
        await tester.runAsync(() async {
          final campaigns = CampanasRepository(db);
          campId = await campaigns.createCampana(
            nombre: 'Invierno 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          anaId = await campaigns.createProductor(nombre: 'Ana Pérez');
          final betoId = await campaigns.createProductor(nombre: 'Beto');
          final anaPlot = await campaigns.createLote(
            campanaId: campId,
            productorId: anaId,
            nombreLote: 'Norte',
            hectareasScale2: 1000,
          );
          await campaigns.createLote(
            campanaId: campId,
            productorId: betoId,
            nombreLote: 'Sur',
            hectareasScale2: 1000,
          );

          await VentasRepository(db).createLiquidation(
            SaleLiquidationDraft(
              campaignId: campId,
              industry: 'Prolega',
              pricePerTonneScale4: 20000000,
              printedTotalCents: 200000,
              items: [
                GrainDeliveryItemDraft(
                  plotId: anaPlot,
                  producerId: anaId,
                  entryDate: '2026-07-01',
                  guideNumber: 'G-01',
                  netWeightKgScale4: 10000000,
                  discountKgScale4: 0,
                ),
              ],
            ),
          );

          await OperatingCostsRepository(db).save(
            OperatingCostDraft(
              campaignId: campId,
              date: '2026-07-02',
              kind: OperatingCostKind.grainFreight,
              detail: 'Flete soya',
              recordingMode: OperatingCostRecordingMode.directAmount,
              originalUnitPriceScale4: 5000000,
              allocationBasis: OperatingAllocationBasis.direct,
              producerIds: {anaId},
            ),
          );

          final cash = CashLedgerRepository(db);
          await cash.recordMovement(
            campaignId: campId,
            category: CashCategory.partnerWithdrawalAdvance,
            date: '2026-07-03',
            description: 'Anticipo Ana',
            grossCents: 30000,
            partnerId: anaId,
          );
          await cash.recordCompensation(
            campaignId: campId,
            date: '2026-07-04',
            fromProducerId: betoId,
            toProducerId: anaId,
            amountCents: 10000,
            description: 'Cruce interno',
          );
        });

        late ProducerNotebookSummary summary;
        await tester.runAsync(() async {
          summary = await ProducerNotebookRepository(db).loadSummary(
            campaignId: campId,
            producerId: anaId,
          );
        });
        expect(summary.grossRevenueCents, 200000);
        expect(summary.operatingCostCents, 50000);
        expect(summary.partnerAccountNetCents, -20000);
        expect(summary.realNetMarginCents, 150000);
        expect(summary.netPayableTodayCents, 130000);

        final whatsAppText = buildProducerWhatsAppSummary(summary);
        expect(whatsAppText, contains('Socio: Ana Pérez'));
        expect(whatsAppText, contains('Bs 1500.00'));
        expect(whatsAppText, contains('Bs 1300.00'));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              fileShareServiceProvider.overrideWithValue(fakeShare),
              producerNotebookSummaryProvider((
                campaignId: campId,
                producerId: anaId,
              )).overrideWith((_) async => summary),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: ProducerNotebookPage(
                producerId: anaId,
                initialCampaignId: campId,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Ana Pérez'), findsOneWidget);
        expect(find.text('Soya vendida'), findsOneWidget);
        expect(find.text('Insumos (Venenos e Inoculantes)'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Trabajos y Costos'),
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Trabajos y Costos'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Anticipos, Arrastres y Cruces'),
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Anticipos, Arrastres y Cruces'), findsOneWidget);
        expect(
          find.text('Margen técnico del cultivo: Bs 1500.00'),
          findsOneWidget,
        );
        expect(find.text('Bs 1300.00'), findsWidgets);

        await tester.tap(
          find.widgetWithText(FilledButton, 'Compartir resumen (WhatsApp)'),
        );
        await tester.pumpAndSettle();
        expect(find.text('Vista previa para WhatsApp'), findsOneWidget);
        expect(find.text('Copiar'), findsOneWidget);
        expect(find.text('Enviar'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Enviar'));
        await tester.pumpAndSettle();
        expect(fakeShare.sharedTexts, hasLength(1));
        expect(fakeShare.sharedTexts.single.text, contains('Bs 1300.00'));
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
