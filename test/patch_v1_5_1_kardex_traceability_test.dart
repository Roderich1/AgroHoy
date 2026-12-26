import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/features/inventario/presentation/bodega_page.dart';
import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final RegExp _uuidPattern = RegExp(
  r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}',
);

Future<
  ({
    String campaignId,
    String productId,
    String producerId,
    String plotId,
    String appId,
    String purchaseNoteId,
  })
>
_seedTraceabilityScenario(AppDatabase db) async {
  final campanas = CampanasRepository(db);
  final campaignId = await campanas.createCampana(
    nombre: 'Invierno Trazable',
    estado: CampanaEstados.activa,
    fechaInicio: '2026-06-01',
  );
  final producerId = await campanas.createProductor(nombre: 'Marco');
  final plotId = await campanas.createLote(
    campanaId: campaignId,
    productorId: producerId,
    nombreLote: 'Lote Norte',
    hectareasScale2: 3000, // 30.00 ha
  );

  final productId = await CatalogoRepository(db).createProducto(
    nombreCanonico: 'Glifosato Trazable',
    unidad: 'L',
    categoria: 'HERBICIDA',
  );

  final compras = ComprasRepository(db);
  final supplierId = await compras.createSupplier(name: 'Agropecuaria Salinas');
  final purchaseResult = await compras.createPurchaseNote(
    PurchaseDraft(
      campaignId: campaignId,
      supplierId: supplierId,
      number: 'NV-55',
      date: '2026-06-02',
      currency: PurchaseCurrencies.bob,
      exchangeRate: 10000,
      declaredCents: 640000,
      lines: [
        PurchaseLineDraft(
          productId: productId,
          quantity: 800000, // 80 L
          unitPriceOriginal: 800000, // 80.00 Bs/L
          destination: PurchaseDestinations.campanaActual,
          deliveryState: PurchaseDeliveryStates.recibido,
        ),
      ],
    ),
  );
  final purchaseNoteId = purchaseResult.noteId;

  final inv = InventarioRepository(db);
  await inv.createInitialBalance(
    campaignId: campaignId,
    productId: productId,
    quantity: 200000, // 20 L
    unitCost: 750000, // 75.00 Bs/L
    date: '2026-06-03',
    ownerProducerId: producerId,
    notes: 'Saldo previo de Marco',
  );

  final lots = await (db.select(db.lotesStock)
        ..where(
          (t) =>
              t.campanaId.equals(campaignId) &
              t.productoId.equals(productId) &
              t.notaCompraItemId.isNotNull(),
        ))
      .get();
  final purchaseLotId = lots.single.id;

  final apps = AplicacionesRepository(db);
  final appId = await apps.createApplication(
    ApplicationDraft(
      campaignId: campaignId,
      plotId: plotId,
      stageOrder: 1,
      stageName: 'Herbicida',
      area: 3000,
      date: '2026-06-04',
      items: [
        ApplicationItemDraft(
          productId: productId,
          mode: ApplicationCalculationModes.cantidadFija,
          value: 300000, // 30 L from purchase lot NV-55
          manualAllocations: [
            ManualLotAllocation(lotId: purchaseLotId, quantityScale4: 300000),
          ],
        ),
      ],
    ),
  );

  // Create a second application and reverse its item to generate ANULACION_ITEM
  final reversedAppId = await apps.createApplication(
    ApplicationDraft(
      campaignId: campaignId,
      plotId: plotId,
      stageOrder: 2,
      stageName: 'Fungicida',
      area: 3000,
      date: '2026-06-05',
      items: [
        ApplicationItemDraft(
          productId: productId,
          mode: ApplicationCalculationModes.cantidadFija,
          value: 100000, // 10 L from purchase lot NV-55
          manualAllocations: [
            ManualLotAllocation(lotId: purchaseLotId, quantityScale4: 100000),
          ],
        ),
      ],
    ),
  );
  final reversedItem = await (db.select(
    db.aplicacionItems,
  )..where((t) => t.aplicacionId.equals(reversedAppId))).getSingle();
  await apps.reverseItem(reversedItem.id);

  return (
    campaignId: campaignId,
    productId: productId,
    producerId: producerId,
    plotId: plotId,
    appId: appId,
    purchaseNoteId: purchaseNoteId,
  );
}

void main() {
  const narrowSize = Size(360, 800);

  Future<void> disposeWidget(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(db.close);
    tester.view.reset();
  }

  test(
    '1. watchEnrichedKardex resolves purchase, initial balance, application, lot provenance, and reversed items without UUID leaks',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      try {
        final seeded = await _seedTraceabilityScenario(db);
        final inv = InventarioRepository(db);

        final visible = await inv
            .watchEnrichedKardex(seeded.campaignId)
            .first;
        expect(visible.every((d) => !d.isZeroTechnicalMarker), isTrue);

        final compra = visible.singleWhere(
          (d) => d.movement.tipo == KardexMovementTypes.compra,
        );
        expect(compra.purchaseNoteId, seeded.purchaseNoteId);
        expect(compra.purchaseNoteNumber, 'NV-55');
        expect(compra.supplierName, 'Agropecuaria Salinas');
        expect(compra.primaryContextLine, 'Nota NV-55 · Agropecuaria Salinas');
        expect(compra.canOpenOrigin, isTrue);

        final initial = visible.singleWhere(
          (d) => d.movement.tipo == KardexMovementTypes.saldoInicial,
        );
        expect(initial.lotOwnerName, 'Marco');
        expect(initial.primaryContextLine, contains('Prepagado de Marco'));
        expect(initial.canOpenOrigin, isTrue);

        final activeApp = visible.singleWhere(
          (d) =>
              d.movement.tipo == KardexMovementTypes.aplicacion &&
              d.movement.cantidadSigned == -300000,
        );
        expect(activeApp.applicationId, seeded.appId);
        expect(activeApp.producerName, 'Marco');
        expect(activeApp.plotName, 'Lote Norte');
        expect(activeApp.stageName, 'Herbicida');
        expect(
          activeApp.primaryContextLine,
          'Marco · Lote Norte · 1. Herbicida',
        );
        expect(
          activeApp.lotProvenanceLine,
          'Lote: Nota NV-55 · Agropecuaria Salinas',
        );
        expect(activeApp.canOpenOrigin, isTrue);

        final reversal = visible.singleWhere(
          (d) =>
              d.movement.tipo == KardexMovementTypes.aplicacion &&
              d.movement.cantidadSigned == 100000,
        );
        expect(reversal.producerName, 'Marco');
        expect(reversal.plotName, 'Lote Norte');
        expect(reversal.stageName, 'Fungicida');
        expect(
          reversal.primaryContextLine,
          'Marco · Lote Norte · 2. Fungicida',
        );
        expect(reversal.cleanNotes, 'Reversión por anulación o edición de ítem');

        final origReversed = visible.singleWhere(
          (d) =>
              d.movement.tipo == KardexMovementTypes.aplicacion &&
              d.movement.cantidadSigned == -100000,
        );
        expect(origReversed.producerName, 'Marco');
        expect(origReversed.stageName, 'Fungicida');

        for (final detail in visible) {
          final notes = detail.cleanNotes ?? '';
          expect(_uuidPattern.hasMatch(notes), isFalse);
        }

        final withMarkers = await inv
            .watchEnrichedKardex(
              seeded.campaignId,
              includeTechnicalMarkers: true,
            )
            .first;
        final markers = withMarkers
            .where((d) => d.isZeroTechnicalMarker)
            .toList();
        expect(markers, hasLength(1));
        expect(markers.single.cleanNotes, 'Registro de anulación de ítem');
      } finally {
        await db.close();
      }
    },
  );

  testWidgets(
    '2. BodegaPage Movimientos renders traceable cards, opens Purchase/Application sheets, filters by supplier/plot, shows product summary, and toggles zero markers at 360x800 light & dark',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        final seeded = await tester.runAsync(
          () => _seedTraceabilityScenario(db),
        );

        for (final mode in const [ThemeMode.light, ThemeMode.dark]) {
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey<String>('scope-$mode'),
              overrides: [appDatabaseProvider.overrideWithValue(db)],
              child: MaterialApp(
                theme: AppTheme.light(),
                darkTheme: AppTheme.dark(),
                themeMode: mode,
                home: BodegaPage(
                  key: ValueKey<ThemeMode>(mode),
                  initialCampaignId: seeded!.campaignId,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Navigate from Stock -> Ver movimientos so product flow summary appears.
          await tester.tap(find.text('Glifosato Trazable'));
          await tester.pumpAndSettle();
          final viewMovBtn = find.widgetWithText(
            OutlinedButton,
            'Ver movimientos',
          );
          await tester.drag(find.byType(ListView).first, const Offset(0, -180));
          await tester.pumpAndSettle();
          await tester.tap(viewMovBtn);
          await tester.pumpAndSettle();

          // Summary card for Glifosato Trazable
          expect(find.text('Entradas'), findsOneWidget);
          expect(find.text('Salidas'), findsOneWidget);
          expect(find.text('Disponible'), findsOneWidget);
          expect(find.text('+110 L'), findsOneWidget);
          expect(find.text('-40 L'), findsOneWidget);
          expect(find.text('70 L'), findsOneWidget);

          // Technical marker (0) hidden by default
          expect(find.text('Registro de anulación de ítem'), findsNothing);

          // Search by supplier name -> shows Compra + Lote provenance lines
          final searchField = find.widgetWithText(
            TextField,
            'Buscar producto, alias o nota...',
          );
          await tester.enterText(searchField, 'Salinas');
          await tester.pumpAndSettle();
          expect(
            find.textContaining('Nota NV-55 · Agropecuaria Salinas'),
            findsWidgets,
          );
          expect(find.textContaining('Prepagado de Marco'), findsNothing);

          // Tap purchase movement -> opens PurchaseDetailSheet
          final purchaseLine = find.text('· Nota NV-55 · Agropecuaria Salinas');
          await tester.scrollUntilVisible(
            purchaseLine,
            180,
            scrollable: find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .last,
          );
          await tester.pumpAndSettle();
          await tester.tap(purchaseLine);
          await tester.pumpAndSettle();
          expect(find.text('Nota NV-55'), findsWidgets);
          await tester.tap(find.byTooltip('Cerrar').first);
          await tester.pumpAndSettle();

          // Search by plot name -> shows Application card with lot provenance
          await tester.enterText(searchField, 'Lote Norte');
          await tester.pumpAndSettle();
          final appLine = find.text('· Marco · Lote Norte · 1. Herbicida');
          await tester.scrollUntilVisible(
            appLine,
            180,
            scrollable: find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .last,
          );
          await tester.pumpAndSettle();
          expect(appLine, findsOneWidget);
          expect(
            find.text('Lote: Nota NV-55 · Agropecuaria Salinas'),
            findsWidgets,
          );

          // Tap application movement -> opens ApplicationDetailSheet
          await tester.tap(appLine);
          await tester.pumpAndSettle();
          expect(find.text('1. Herbicida'), findsWidgets);
          await tester.tap(find.byTooltip('Cerrar').first);
          await tester.pumpAndSettle();

          // Clear search & enable technical markers toggle
          await tester.tap(find.byIcon(Icons.close).first);
          await tester.pumpAndSettle();
          await tester.tap(find.byIcon(Icons.tune_rounded));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Incluir registros técnicos (0)'));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(FilledButton, 'Aplicar'));
          await tester.pumpAndSettle();

          expect(find.text('Incluye técnicos (0)'), findsOneWidget);
          await tester.scrollUntilVisible(
            find.text('Registro de anulación de ítem'),
            180,
            scrollable: find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .last,
          );
          await tester.pumpAndSettle();
          expect(find.text('Registro de anulación de ítem'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      } finally {
        await disposeWidget(tester, db);
      }
    },
  );
}
