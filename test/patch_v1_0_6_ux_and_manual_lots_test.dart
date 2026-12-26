import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/aplicaciones/data/seed_treatment_repository.dart';
import 'package:agrohoy/features/aplicaciones/presentation/application_form_sheet.dart';
import 'package:agrohoy/features/aplicaciones/presentation/lot_allocation_picker_sheet.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/catalogo/presentation/catalogo_page.dart';
import 'package:agrohoy/features/catalogo/presentation/producto_form_sheet.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/presentation/product_picker_sheet.dart';
import 'package:agrohoy/features/compras/presentation/purchase_detail_sheet.dart';
import 'package:agrohoy/features/compras/presentation/supplier_management_sheet.dart';
import 'package:agrohoy/features/inventario/domain/stock_allocation_plan.dart';
import 'package:agrohoy/features/inventario/presentation/initial_balance_form_sheet.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'planManualStockAllocation splits exactly and enforces availability, ownership, prepaid opt-in, and shortage policies',
    () {
      final candidates = <StockLayerCandidate>[
        const StockLayerCandidate(
          id: 'lot-100',
          campaignId: 'c1',
          productId: 'p1',
          isPrepaid: false,
          ownerProducerId: null,
          availableQuantity: 250000, // 25 kg
          unitCostScale4: 1000000, // Bs 100/kg
          entryDate: '2026-05-01',
        ),
        const StockLayerCandidate(
          id: 'lot-200',
          campaignId: 'c1',
          productId: 'p1',
          isPrepaid: false,
          ownerProducerId: null,
          availableQuantity: 400000, // 40 kg
          unitCostScale4: 900000, // Bs 90/kg
          entryDate: '2026-05-02',
        ),
        const StockLayerCandidate(
          id: 'lot-other-prepaid',
          campaignId: 'c1',
          productId: 'p1',
          isPrepaid: true,
          ownerProducerId: 'prod-b',
          availableQuantity: 500000,
          unitCostScale4: 800000,
          entryDate: '2026-05-01',
        ),
        const StockLayerCandidate(
          id: 'lot-common-prepaid',
          campaignId: 'c1',
          productId: 'p1',
          isPrepaid: true,
          ownerProducerId: null,
          availableQuantity: 500000,
          unitCostScale4: 700000,
          entryDate: '2026-05-01',
        ),
      ];

      // 20 kg @ Bs 100 + 30 kg @ Bs 90 = Bs 4,700.00
      final plan = planManualStockAllocation(
        campaignId: 'c1',
        productId: 'p1',
        ownerProducerId: 'prod-a',
        requestedQuantity: 500000,
        candidates: candidates,
        manualAllocations: const [
          ManualLotAllocation(lotId: 'lot-100', quantityScale4: 200000),
          ManualLotAllocation(lotId: 'lot-200', quantityScale4: 300000),
        ],
      );
      expect(plan.allocatedQuantity, 500000);
      expect(plan.pendingQuantity, 0);
      expect(plan.consumptions, hasLength(2));
      expect(plan.consumptions[0].lotId, 'lot-100');
      expect(plan.consumptions[0].remainingAvailable, 50000);
      expect(plan.consumptions[1].lotId, 'lot-200');
      expect(plan.consumptions[1].remainingAvailable, 100000);

      // Exceeds available on lot-100 (25 kg)
      expect(
        () => planManualStockAllocation(
          campaignId: 'c1',
          productId: 'p1',
          ownerProducerId: 'prod-a',
          requestedQuantity: 500000,
          candidates: candidates,
          manualAllocations: const [
            ManualLotAllocation(lotId: 'lot-100', quantityScale4: 300000),
            ManualLotAllocation(lotId: 'lot-200', quantityScale4: 200000),
          ],
        ),
        throwsA(isA<InsufficientStockException>()),
      );

      // Other producer's prepaid rejected
      expect(
        () => planManualStockAllocation(
          campaignId: 'c1',
          productId: 'p1',
          ownerProducerId: 'prod-a',
          requestedQuantity: 100000,
          candidates: candidates,
          manualAllocations: const [
            ManualLotAllocation(
              lotId: 'lot-other-prepaid',
              quantityScale4: 100000,
            ),
          ],
        ),
        throwsA(isA<StockAllocationValidationException>()),
      );

      // Common prepaid rejected without opt-in
      expect(
        () => planManualStockAllocation(
          campaignId: 'c1',
          productId: 'p1',
          ownerProducerId: 'prod-a',
          requestedQuantity: 100000,
          candidates: candidates,
          allowCommonPrepaid: false,
          manualAllocations: const [
            ManualLotAllocation(
              lotId: 'lot-common-prepaid',
              quantityScale4: 100000,
            ),
          ],
        ),
        throwsA(isA<StockAllocationValidationException>()),
      );

      // Mismatched sum in block mode rejected
      expect(
        () => planManualStockAllocation(
          campaignId: 'c1',
          productId: 'p1',
          ownerProducerId: 'prod-a',
          requestedQuantity: 500000,
          candidates: candidates,
          shortagePolicy: StockShortagePolicy.block,
          manualAllocations: const [
            ManualLotAllocation(lotId: 'lot-100', quantityScale4: 200000),
          ],
        ),
        throwsA(isA<InsufficientStockException>()),
      );

      // Pending invoice shortage allowed
      final partialPlan = planManualStockAllocation(
        campaignId: 'c1',
        productId: 'p1',
        ownerProducerId: 'prod-a',
        requestedQuantity: 500000,
        candidates: candidates,
        shortagePolicy: StockShortagePolicy.pendingInvoice,
        manualAllocations: const [
          ManualLotAllocation(lotId: 'lot-100', quantityScale4: 200000),
        ],
      );
      expect(partialPlan.allocatedQuantity, 200000);
      expect(partialPlan.pendingQuantity, 300000);
    },
  );

  test(
    'AplicacionesRepository and SeedTreatmentRepository persist manual multi-lot allocations, update v_liquidacion_productor, and reverse cleanly',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final campanas = CampanasRepository(db);
      final campId = await campanas.createCampana(
        nombre: 'Manual Lots E2E',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final marco = await campanas.createProductor(nombre: 'Marco');
      final plotId = await campanas.createLote(
        campanaId: campId,
        productorId: marco,
        nombreLote: 'Lote Norte',
        hectareasScale2: 5000, // 50 ha
      );
      final compras = ComprasRepository(db);
      final supId = await compras.createSupplier(name: 'Salinas');
      final glifId = await CatalogoRepository(db).createProducto(
        nombreCanonico: 'Glifosato',
        unidad: 'kg',
        categoria: 'HERBICIDA',
      );
      final inocId = await CatalogoRepository(db).createProducto(
        nombreCanonico: 'Bellator',
        unidad: 'L',
        categoria: 'INOCULANTE',
      );

      await compras.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supId,
          number: '100',
          date: '2026-05-02',
          declaredCents: 250000,
          lines: [
            PurchaseLineDraft(
              productId: glifId,
              quantity: 250000, // 25 kg
              unitPriceOriginal: 1000000, // Bs 100/kg
            ),
          ],
        ),
      );
      await compras.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supId,
          number: '200',
          date: '2026-05-03',
          declaredCents: 360000,
          lines: [
            PurchaseLineDraft(
              productId: glifId,
              quantity: 400000, // 40 kg
              unitPriceOriginal: 900000, // Bs 90/kg
            ),
          ],
        ),
      );

      final appsRepo = AplicacionesRepository(db);
      final selectable = await appsRepo.listSelectableLots(
        plotId: plotId,
        productId: glifId,
      );
      expect(selectable, hasLength(2));
      final lot100 = selectable.firstWhere((l) => l.noteNumber == '100');
      final lot200 = selectable.firstWhere((l) => l.noteNumber == '200');

      final appId = await appsRepo.createApplication(
        ApplicationDraft(
          campaignId: campId,
          plotId: plotId,
          stageOrder: 1,
          stageName: 'Desecación',
          area: 5000,
          date: '2026-05-05',
          items: [
            ApplicationItemDraft(
              productId: glifId,
              value: 500000, // 50 kg
              manualAllocations: [
                ManualLotAllocation(
                  lotId: lot100.lotId,
                  quantityScale4: 200000,
                ),
                ManualLotAllocation(
                  lotId: lot200.lotId,
                  quantityScale4: 300000,
                ),
              ],
            ),
          ],
        ),
      );

      final consumos = await db.select(db.aplicacionItemConsumos).get();
      expect(consumos, hasLength(2));
      final lot100Row = await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(lot100.lotId))).getSingle();
      final lot200Row = await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(lot200.lotId))).getSingle();
      expect(lot100Row.cantidadDisponible, 50000);
      expect(lot200Row.cantidadDisponible, 100000);

      final liq = await db.select(db.vLiquidacionProductor).getSingle();
      expect(liq.saldoNetoPagarBs, 470000); // Bs 4,700.00

      final kardexApp = await (db.select(
        db.movimientosKardex,
      )..where((t) => t.tipo.equals('APLICACION'))).get();
      expect(kardexApp, hasLength(2));

      // Reverse item -> restores 20 kg to #100 and 30 kg to #200.
      final appItem = (await (db.select(
        db.aplicacionItems,
      )..where((t) => t.aplicacionId.equals(appId))).get()).single;
      await appsRepo.reverseItem(appItem.id);
      expect(
        (await (db.select(
          db.lotesStock,
        )..where((t) => t.id.equals(lot100.lotId))).getSingle())
            .cantidadDisponible,
        250000,
      );
      expect(
        (await (db.select(
          db.lotesStock,
        )..where((t) => t.id.equals(lot200.lotId))).getSingle())
            .cantidadDisponible,
        400000,
      );

      // SeedTreatmentRepository manual split check (pick newer lot explicitly).
      await compras.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supId,
          number: 'S-1',
          date: '2026-05-01',
          declaredCents: 10000,
          lines: [
            PurchaseLineDraft(
              productId: inocId,
              quantity: 10000,
              unitPriceOriginal: 1000000,
              destination: PurchaseDestinations.siembraInoculante,
            ),
          ],
        ),
      );
      await compras.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supId,
          number: 'S-2',
          date: '2026-05-02',
          declaredCents: 12000,
          lines: [
            PurchaseLineDraft(
              productId: inocId,
              quantity: 10000,
              unitPriceOriginal: 1200000,
              destination: PurchaseDestinations.siembraInoculante,
            ),
          ],
        ),
      );
      final seedRepo = SeedTreatmentRepository(db);
      final seedLots = await seedRepo.listSelectableLots(
        plotId: plotId,
        productId: inocId,
      );
      final seedLot2 = seedLots.firstWhere((l) => l.noteNumber == 'S-2');
      await seedRepo.createTreatment(
        SeedTreatmentDraft(
          campaignId: campId,
          plotId: plotId,
          date: '2026-05-06',
          bagCount: 20,
          bagWeightKg: 500000, // 1 tn
          lines: [
            SeedTreatmentLineDraft(
              productId: inocId,
              dosePerTonneScale6: 1000000, // 1 L
              manualAllocations: [
                ManualLotAllocation(
                  lotId: seedLot2.lotId,
                  quantityScale4: 10000,
                ),
              ],
            ),
          ],
        ),
      );
      expect(
        (await (db.select(
          db.lotesStock,
        )..where((t) => t.id.equals(seedLot2.lotId))).getSingle())
            .cantidadDisponible,
        0,
      );
    },
  );

  testWidgets(
    'ApplicationFormSheet + LotAllocationPickerSheet splits 50 kg across Nota 100 and Nota 200 without overflow at 360x800',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());
      try {
        late String campId;
        await tester.runAsync(() async {
          final campanas = CampanasRepository(db);
          campId = await campanas.createCampana(
            nombre: 'Manual Picker UI',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final marco = await campanas.createProductor(nombre: 'Marco');
          await campanas.createLote(
            campanaId: campId,
            productorId: marco,
            nombreLote: 'Lote Norte',
            hectareasScale2: 5000,
          );
          final supId = await ComprasRepository(db).createSupplier(
            name: 'Salinas',
          );
          final glifId = await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Glifosato',
            unidad: 'kg',
            categoria: 'HERBICIDA',
          );
          await ComprasRepository(db).createPurchase(
            PurchaseDraft(
              campaignId: campId,
              supplierId: supId,
              number: '100',
              date: '2026-05-02',
              declaredCents: 250000,
              lines: [
                PurchaseLineDraft(
                  productId: glifId,
                  quantity: 250000,
                  unitPriceOriginal: 1000000,
                ),
              ],
            ),
          );
          await ComprasRepository(db).createPurchase(
            PurchaseDraft(
              campaignId: campId,
              supplierId: supId,
              number: '200',
              date: '2026-05-03',
              declaredCents: 360000,
              lines: [
                PurchaseLineDraft(
                  productId: glifId,
                  quantity: 400000,
                  unitPriceOriginal: 900000,
                ),
              ],
            ),
          );
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: ElevatedButton(
                      onPressed: () => showApplicationForm(context, campId),
                      child: const Text('Abrir app'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Abrir app'));
        await tester.pumpAndSettle();

        // Select plot
        await tester.tap(
          find.widgetWithText(
            DropdownButtonFormField<String>,
            'Productor / Lote *',
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Lote Norte').last);
        await tester.pumpAndSettle();

        final stageDropdown = find.widgetWithText(
          DropdownButtonFormField<String>,
          'Etapa *',
        );
        await tester.tap(stageDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text('6. Secante').last);
        await tester.pumpAndSettle();

        final addItemBtn = find.widgetWithText(FilledButton, 'Agregar insumo');
        await tester.ensureVisible(addItemBtn);
        await tester.pumpAndSettle();
        await tester.tap(addItemBtn);
        await tester.pumpAndSettle();

        // Pick product Glifosato
        await tester.tap(find.text('Buscar producto (nombre o alias) *'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Glifosato (kg)').last);
        await tester.pumpAndSettle();

        // Switch to Cantidad fija & enter 50
        await tester.tap(find.text('Cantidad fija'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cantidad (kg) *'),
          '50',
        );
        await tester.pumpAndSettle();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        // Open manual lot picker inside editor sheet
        await tester.ensureVisible(find.text('Elegir notas / lotes'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Elegir notas / lotes'));
        await tester.pumpAndSettle();
        expect(find.byType(LotAllocationPickerSheet), findsOneWidget);

        final lotFields = find.descendant(
          of: find.byType(LotAllocationPickerSheet),
          matching: find.byType(TextFormField),
        );
        await tester.enterText(lotFields.at(0), '20');
        await tester.enterText(lotFields.at(1), '30');
        await tester.pumpAndSettle();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(find.text('Reparto completo'), findsOneWidget);
        expect(find.text('Costo estimado: Bs 4700.00'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Confirmar reparto'));
        await tester.pumpAndSettle();

        expect(find.textContaining('Manual: 2 lotes'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
        await tester.pumpAndSettle();

        expect(find.text('Manual (2 lotes)'), findsWidgets);
        expect(find.text('Bs 4700.00'), findsWidgets);

        await tester.tap(find.widgetWithText(FilledButton, 'Guardar'));
        await tester.pumpAndSettle();

        final consumos = await tester.runAsync(
          () => db.select(db.aplicacionItemConsumos).get(),
        );
        expect(consumos, hasLength(2));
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
    'InitialBalanceFormSheet opens with empty catalog, creates product inline via ProductPickerSheet, and saves at 360x800',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());
      try {
        late String campId;
        await tester.runAsync(() async {
          campId = await CampanasRepository(db).createCampana(
            nombre: 'Saldo Inicial Empty',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: ElevatedButton(
                      onPressed: () => showInitialBalanceFormSheet(
                        context,
                        campaignId: campId,
                      ),
                      child: const Text('Abrir saldo'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Abrir saldo'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Buscar producto (nombre o alias) *'));
        await tester.pumpAndSettle();
        expect(find.byType(ProductPickerSheet), findsOneWidget);

        await tester.tap(find.text('Crear primer producto'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.descendant(
            of: find.byType(ProductoFormSheet),
            matching: find.widgetWithText(TextFormField, 'Nombre canónico *'),
          ),
          'Paraquat Inicial',
        );
        await tester.tap(
          find.descendant(
            of: find.byType(ProductoFormSheet),
            matching: find.widgetWithText(FilledButton, 'Guardar'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Paraquat Inicial (L)'), findsOneWidget);
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cantidad *'),
          '15,5',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Costo unitario (Bs) *'),
          '40,00',
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.widgetWithText(FilledButton, 'Guardar'));
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar'));
        await tester.pumpAndSettle();

        final lots = await tester.runAsync(
          () => (db.select(
            db.lotesStock,
          )..where((t) => t.campanaId.equals(campId))).get(),
        );
        expect(lots, hasLength(1));
        expect(lots!.single.cantidadDisponible, 155000);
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
    'tap-to-edit opens edit sheets from CatalogoPage card, SupplierManagementSheet tile, and PurchaseDetailSheet item card at 360x800',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());
      try {
        late PurchaseNoteSummary summary;
        await tester.runAsync(() async {
          final campId = await CampanasRepository(db).createCampana(
            nombre: 'Tap Edit Test',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final prodId = await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Insumo Tap',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          final compras = ComprasRepository(db);
          final supId = await compras.createSupplier(name: 'Proveedor Tap');
          await compras.createPurchase(
            PurchaseDraft(
              campaignId: campId,
              supplierId: supId,
              number: 'NV-TAP-1',
              date: '2026-05-02',
              declaredCents: 10000,
              lines: [
                PurchaseLineDraft(
                  productId: prodId,
                  quantity: 10000,
                  unitPriceOriginal: 1000000,
                ),
              ],
            ),
          );
          summary = (await compras.watchPurchaseNotes(campId).first).single;
        });

        // 1. CatalogoPage card tap
        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(theme: AppTheme.light(), home: const CatalogoPage()),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Insumo Tap'));
        await tester.pumpAndSettle();
        expect(find.text('Editar producto'), findsOneWidget);
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();

        // 2. SupplierManagementSheet tile tap
        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              key: const ValueKey('suppliers_app'),
              theme: AppTheme.light(),
              home: Scaffold(
                body: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () => showSupplierManagementSheet(context),
                    child: const Text('Abrir proveedores'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Abrir proveedores'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Proveedor Tap'));
        await tester.pumpAndSettle();
        expect(find.text('Editar proveedor'), findsOneWidget);
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();

        // 3. PurchaseDetailSheet item card tap
        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              key: const ValueKey('detail_app'),
              theme: AppTheme.light(),
              home: Scaffold(
                body: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () =>
                        showPurchaseDetailSheet(context, summary: summary),
                    child: const Text('Abrir detalle'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Abrir detalle'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Insumo Tap'));
        await tester.pumpAndSettle();
        expect(find.text('Editar ítem'), findsOneWidget);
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
