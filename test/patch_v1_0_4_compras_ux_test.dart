import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/presentation/compras_page.dart';
import 'package:agrohoy/features/compras/presentation/purchase_detail_sheet.dart';
import 'package:agrohoy/features/compras/presentation/purchase_form_sheet.dart';
import 'package:agrohoy/features/sincronizacion/data/scoped_cloud_sync_service.dart';
import 'package:agrohoy/features/sincronizacion/domain/cloud_sync_gateway.dart';
import 'package:agrohoy/features/sincronizacion/domain/sync_models.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/in_memory_cloud_sync_relay.dart';

const _org = '10000000-0000-4000-8000-000000000004';
const _user = '30000000-0000-4000-8000-000000000004';

void main() {
  test(
    'revertReturn handles partial and total reverts append-only, restores DEVUELTO->RECIBIDO, balances v_cuadre_fisico_campana and reconciles via ScopedCloudSyncService',
    () async {
      final relay = InMemoryCloudSyncRelay();
      final dbA = AppDatabase(NativeDatabase.memory());
      final dbB = AppDatabase(NativeDatabase.memory());
      addTearDown(() async {
        await dbA.close();
        await dbB.close();
      });

      final campId = await CampanasRepository(dbA).createCampana(
        nombre: 'Reversa Parcial/Total',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final compras = ComprasRepository(dbA);
      final supplierId = await compras.createSupplier(name: 'Agroquímica Sur');
      final prodId = await CatalogoRepository(dbA).createProducto(
        nombreCanonico: 'Herbicida Test',
        unidad: 'L',
        categoria: 'HERBICIDA',
      );

      final saved = await compras.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supplierId,
          number: 'NV-REV-1',
          date: '2026-05-02',
          declaredCents: 250000,
          lines: [
            PurchaseLineDraft(
              productId: prodId,
              quantity: 500000, // 50 L
              unitPriceOriginal: 500000, // 50 Bs/L
              destination: PurchaseDestinations.campanaActual,
              deliveryState: PurchaseDeliveryStates.recibido,
            ),
          ],
        ),
      );
      final item = (await compras.getItems(saved.noteId)).single;

      // Return 20 L, then revert 10 L and 10 L.
      await compras.registerReturn(item.id, quantity: 200000);
      await compras.revertReturn(
        item.id,
        quantity: 100000,
        reason: 'Error de conteo parcial 1',
      );
      var currentItem = (await compras.getItems(saved.noteId)).single;
      var lot = (await dbA.select(dbA.lotesStock).get()).single;
      expect(currentItem.cantidadDevuelta, 100000);
      expect(lot.cantidadDisponible, 400000);
      expect(currentItem.estadoEntrega, PurchaseDeliveryStates.recibido);

      await compras.revertReturn(
        item.id,
        quantity: 100000,
        reason: 'Error de conteo parcial 2',
      );
      currentItem = (await compras.getItems(saved.noteId)).single;
      lot = (await dbA.select(dbA.lotesStock).get()).single;
      expect(currentItem.cantidadDevuelta, 0);
      expect(lot.cantidadDisponible, 500000);

      // Full return (50 L -> DEVUELTO), then revert 10 L (-> RECIBIDO), then 40 L.
      await compras.registerReturn(item.id, quantity: 500000);
      currentItem = (await compras.getItems(saved.noteId)).single;
      expect(currentItem.estadoEntrega, PurchaseDeliveryStates.devuelto);

      await compras.revertReturn(
        item.id,
        quantity: 100000,
        reason: 'Envase quedó en bodega',
      );
      currentItem = (await compras.getItems(saved.noteId)).single;
      lot = (await dbA.select(dbA.lotesStock).get()).single;
      expect(currentItem.estadoEntrega, PurchaseDeliveryStates.recibido);
      expect(currentItem.cantidadDevuelta, 400000);
      expect(lot.cantidadDisponible, 100000);

      await compras.revertReturn(
        item.id,
        quantity: 400000,
        reason: 'Se canceló la devolución total',
      );
      currentItem = (await compras.getItems(saved.noteId)).single;
      lot = (await dbA.select(dbA.lotesStock).get()).single;
      expect(currentItem.estadoEntrega, PurchaseDeliveryStates.recibido);
      expect(currentItem.cantidadDevuelta, 0);
      expect(lot.cantidadDisponible, 500000);

      // Append-only Kardex checks.
      final kardex = await dbA.select(dbA.movimientosKardex).get();
      final devRows = kardex.where((k) => k.tipo == 'DEVOLUCION').toList();
      expect(devRows, hasLength(6)); // 2 negative + 4 positive reverts
      expect(
        devRows.where((k) => k.cantidadSigned > 0),
        hasLength(4),
      );
      expect(
        devRows
            .where((k) => k.cantidadSigned > 0)
            .every((k) => (k.observaciones ?? '').startsWith('REVERSA_DEVOLUCION: ')),
        isTrue,
      );

      final cuadre = await dbA.select(dbA.vCuadreFisicoCampana).getSingle();
      expect(cuadre.totalDevuelto, 0);
      expect(cuadre.sobranteTeorico, 500000);

      // ScopedCloudSyncService push & pull reconciliation without conflicts.
      final scope = CloudSyncScope(organizationId: _org, campaignId: campId);
      relay.addMember(scope, _user, CloudSyncRole.operador);
      final syncA = ScopedCloudSyncService(
        dbA,
        relay.gatewayFor(scope: scope, userId: _user),
        accountId: _user,
      );
      final syncB = ScopedCloudSyncService(
        dbB,
        relay.gatewayFor(scope: scope, userId: _user),
        accountId: _user,
      );
      await syncA.ensureExplicitBinding();
      await syncB.ensureExplicitBinding();
      expect((await syncA.sync()).outcome, SyncOutcome.success);
      final pullB = await syncB.pull();
      expect(pullB.outcome, SyncOutcome.success, reason: pullB.errorMessage);
      expect(await syncB.store.watchConflicts(scope: scope).first, isEmpty);
      final lotB = (await dbB.select(dbB.lotesStock).get()).single;
      expect(lotB.cantidadDisponible, 500000);
    },
  );

  test(
    'revertReturn handles POR_RECOGER without lot, v1.0.3 edited items with historical lots, and rejects invalid operations',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final campanas = CampanasRepository(db);
      final campId = await campanas.createCampana(
        nombre: 'Casos Borde Reversa',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final compras = ComprasRepository(db);
      final supplierId = await compras.createSupplier(name: 'Proveedor Borde');
      final prodId = await CatalogoRepository(db).createProducto(
        nombreCanonico: 'Fungicida Borde',
        unidad: 'L',
        categoria: 'FUNGICIDA',
      );

      // 1. POR_RECOGER full return -> revert restores POR_RECOGER, no lot created.
      final porRecogerSaved = await compras.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supplierId,
          number: 'NV-PR-1',
          date: '2026-05-02',
          declaredCents: 10000,
          lines: [
            PurchaseLineDraft(
              productId: prodId,
              quantity: 100000,
              unitPriceOriginal: 100000,
              destination: PurchaseDestinations.campanaActual,
              deliveryState: PurchaseDeliveryStates.porRecoger,
            ),
          ],
        ),
      );
      final prItem = (await compras.getItems(porRecogerSaved.noteId)).single;
      await compras.registerReturn(prItem.id, quantity: 100000);
      expect(
        (await compras.getItems(porRecogerSaved.noteId)).single.estadoEntrega,
        PurchaseDeliveryStates.devuelto,
      );
      await compras.revertReturn(
        prItem.id,
        quantity: 100000,
        reason: 'Proveedor confirmó despacho pendiente',
      );
      final prAfter = (await compras.getItems(porRecogerSaved.noteId)).single;
      expect(prAfter.estadoEntrega, PurchaseDeliveryStates.porRecoger);
      expect(prAfter.cantidadDevuelta, 0);
      expect(
        await (db.select(
          db.lotesStock,
        )..where((t) => t.notaCompraItemId.equals(prItem.id))).get(),
        isEmpty,
      );
      final prKardex =
          await (db.select(db.movimientosKardex)
                ..where(
                  (t) =>
                      t.referenciaId.equals(prItem.id) &
                      t.cantidadSigned.isBiggerThanValue(0),
                ))
              .getSingle();
      expect(
        prKardex.observaciones,
        startsWith('REVERSA_DEVOLUCION_SIN_LOTE: '),
      );

      // 2. Previously edited v1.0.3 item (historical reversed lot + active lot).
      final editedSaved = await compras.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supplierId,
          number: 'NV-ED-REV',
          date: '2026-05-03',
          declaredCents: 200000,
          lines: [
            PurchaseLineDraft(
              productId: prodId,
              quantity: 200000,
              unitPriceOriginal: 100000,
              destination: PurchaseDestinations.campanaActual,
              deliveryState: PurchaseDeliveryStates.recibido,
            ),
          ],
        ),
      );
      final edItem = (await compras.getItems(editedSaved.noteId)).single;
      await compras.updatePurchaseItem(
        edItem.id,
        PurchaseLineDraft(
          productId: prodId,
          quantity: 300000, // 30 L new active lot
          unitPriceOriginal: 100000,
          destination: PurchaseDestinations.campanaActual,
          deliveryState: PurchaseDeliveryStates.recibido,
        ),
      );
      final lotsAfterEdit =
          await (db.select(db.lotesStock)
                ..where((t) => t.notaCompraItemId.equals(edItem.id))
                ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
              .get();
      expect(lotsAfterEdit, hasLength(2));
      final oldLotId = lotsAfterEdit.first.id;
      final activeLotId = lotsAfterEdit.last.id;

      // Full return on active lot, then revert -> must update activeLotId, NOT oldLotId.
      await compras.registerReturn(edItem.id, quantity: 300000);
      await compras.revertReturn(
        edItem.id,
        quantity: 300000,
        reason: 'Reversa sobre ítem previamente editado',
      );
      final oldLotAfter = await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(oldLotId))).getSingle();
      final activeLotAfter = await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(activeLotId))).getSingle();
      expect(oldLotAfter.cantidadDisponible, 0);
      expect(activeLotAfter.cantidadDisponible, 300000);

      // 3. Rejections: over-revert, blank reason, voided note, closed campaign.
      await expectLater(
        compras.revertReturn(
          prItem.id,
          quantity: 10000,
          reason: 'No hay nada devuelto',
        ),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        compras.revertReturn(prItem.id, quantity: 10000, reason: '   '),
        throwsA(isA<ArgumentError>()),
      );

      final voidedSaved = await compras.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supplierId,
          number: 'NV-VOID-REV',
          date: '2026-05-04',
          declaredCents: 10000,
          lines: [
            PurchaseLineDraft(
              productId: prodId,
              quantity: 10000,
              unitPriceOriginal: 100000,
            ),
          ],
        ),
      );
      final voidedItem = (await compras.getItems(voidedSaved.noteId)).single;
      await compras.voidPurchaseNote(voidedSaved.noteId, reason: 'Duplicada');
      await expectLater(
        compras.revertReturn(
          voidedItem.id,
          quantity: 10000,
          reason: 'Intento sobre anulada',
        ),
        throwsA(isA<StateError>()),
      );

      await compras.registerReturn(edItem.id, quantity: 10000);
      await (db.update(db.campanas)..where((t) => t.id.equals(campId))).write(
        const CampanasCompanion(estado: Value(CampanaEstados.cerrada)),
      );
      await expectLater(
        compras.revertReturn(
          edItem.id,
          quantity: 10000,
          reason: 'Campaña cerrada',
        ),
        throwsA(isA<StateError>()),
      );
    },
  );

  testWidgets(
    'ComprasPage searches by note/supplier/product/alias/third-party, filters chips, and reverts returns from Devoluciones and PurchaseDetailSheet at 360x800',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());
      try {
        late String campId;
        late String returnNoteId;
        late String returnItemId;
        await tester.runAsync(() async {
          campId = await CampanasRepository(db).createCampana(
            nombre: 'Invierno Search',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final catalog = CatalogoRepository(db);
          final kaylarId = await catalog.createProducto(
            nombreCanonico: 'Kaylar',
            unidad: 'L',
            categoria: 'FUNGICIDA',
          );
          await catalog.createAlias(productoId: kaylarId, alias: 'Hyoga');
          final bellatorId = await catalog.createProducto(
            nombreCanonico: 'Bellator',
            unidad: 'L',
            categoria: 'INOCULANTE',
          );

          final compras = ComprasRepository(db);
          final supA = await compras.createSupplier(name: 'AgroNorte');
          final supB = await compras.createSupplier(name: 'CampoSur');

          // Note 1: BOB, discrepancy, product Kaylar (alias Hyoga)
          final note1 = await compras.createPurchase(
            PurchaseDraft(
              campaignId: campId,
              supplierId: supA,
              number: 'NV-101',
              date: '2026-05-02',
              declaredCents: 15000, // diff > 0.50 vs 100.00
              lines: [
                PurchaseLineDraft(
                  productId: kaylarId,
                  quantity: 10000,
                  unitPriceOriginal: 1000000,
                ),
              ],
            ),
          );
          returnNoteId = note1.noteId;
          returnItemId = (await compras.getItems(note1.noteId)).single.id;
          await compras.registerReturn(returnItemId, quantity: 10000);

          // Note 2: mixed/USD + third party
          await compras.createPurchase(
            PurchaseDraft(
              campaignId: campId,
              supplierId: supB,
              number: 'NV-202',
              date: '2026-05-03',
              currency: PurchaseCurrencies.bob,
              exchangeRate: 69600,
              declaredCents: 69600,
              lines: [
                PurchaseLineDraft(
                  productId: bellatorId,
                  quantity: 100000,
                  unitPriceOriginal: 100000,
                  currency: PurchaseCurrencies.usd,
                  destination: PurchaseDestinations.terceroPorCobrar,
                  thirdPartyName: 'Raúl Quispe',
                ),
              ],
            ),
          );

          // Note 3: voided
          final note3 = await compras.createPurchase(
            PurchaseDraft(
              campaignId: campId,
              supplierId: supA,
              number: 'NV-303',
              date: '2026-05-04',
              declaredCents: 5000,
              lines: [
                PurchaseLineDraft(
                  productId: kaylarId,
                  quantity: 10000,
                  unitPriceOriginal: 500000,
                ),
              ],
            ),
          );
          await compras.voidPurchaseNote(note3.noteId, reason: 'Error tipeo');
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(theme: AppTheme.light(), home: const ComprasPage()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Nota NV-101'), findsOneWidget);
        expect(find.text('Nota NV-202'), findsOneWidget);
        expect(find.text('Nota NV-303'), findsOneWidget);

        // Search by alias (Hyoga -> Kaylar)
        final searchField = find.byType(TextField).first;
        await tester.enterText(searchField, 'Hyoga');
        await tester.pumpAndSettle();
        expect(find.text('Nota NV-101'), findsOneWidget);
        expect(find.text('Nota NV-202'), findsNothing);

        // Search by supplier
        await tester.enterText(searchField, 'CampoSur');
        await tester.pumpAndSettle();
        expect(find.text('Nota NV-202'), findsOneWidget);
        expect(find.text('Nota NV-101'), findsNothing);

        // Search by third party (accent-insensitive)
        await tester.enterText(searchField, 'raul quispe');
        await tester.pumpAndSettle();
        expect(find.text('Nota NV-202'), findsOneWidget);
        expect(find.text('Nota NV-101'), findsNothing);

        // Empty search results + Limpiar filtros
        await tester.enterText(searchField, 'inexistente-xyz');
        await tester.pumpAndSettle();
        expect(find.text("Sin resultados para 'inexistente-xyz'"), findsOneWidget);
        await tester.tap(find.text('Limpiar filtros'));
        await tester.pumpAndSettle();
        expect(find.text('Nota NV-101'), findsOneWidget);

        // Filter sheet: Mixtas / USD, Con diferencia, Anuladas
        Future<void> selectNoteFilter(String label) async {
          await tester.tap(find.byIcon(Icons.tune_rounded));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(ListTile, label));
          await tester.pumpAndSettle();
        }

        await selectNoteFilter('Mixtas / USD');
        expect(find.text('Nota NV-202'), findsOneWidget);
        expect(find.text('Nota NV-101'), findsNothing);
        expect(find.widgetWithText(InputChip, 'Mixtas / USD'), findsOneWidget);

        await selectNoteFilter('Anuladas');
        expect(find.text('Nota NV-303'), findsOneWidget);
        expect(find.text('Nota NV-202'), findsNothing);
        expect(find.widgetWithText(InputChip, 'Anuladas'), findsOneWidget);

        await selectNoteFilter('Con diferencia');
        expect(find.text('Nota NV-101'), findsOneWidget);
        expect(find.text('Nota NV-202'), findsNothing);
        expect(find.widgetWithText(InputChip, 'Con diferencia'), findsOneWidget);

        await selectNoteFilter('Todas');

        // Revert partial 0.4 L from Devoluciones tab.
        final devTab = find.text('Devoluciones');
        await tester.ensureVisible(devTab);
        await tester.pumpAndSettle();
        await tester.tap(devTab);
        await tester.pumpAndSettle();
        expect(find.text('Revertir devolución'), findsOneWidget);
        await tester.tap(find.text('Revertir devolución'));
        await tester.pumpAndSettle();

        final qtyInDialog = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextFormField),
        ).first;
        final reasonInDialog = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextFormField),
        ).last;
        await tester.enterText(qtyInDialog, '0,4');
        await tester.enterText(reasonInDialog, 'Parcial desde pestaña');
        await tester.tap(find.text('Confirmar reversa'));
        await tester.pumpAndSettle();

        final afterTabRevert = await tester.runAsync(
          () => ComprasRepository(db).getItems(returnNoteId),
        );
        expect(afterTabRevert!.single.cantidadDevuelta, 6000);
        expect(afterTabRevert.single.estadoEntrega, PurchaseDeliveryStates.recibido);

        // Revert remaining 0.6 L from PurchaseDetailSheet.
        final notasTab = find.text('Notas');
        await tester.ensureVisible(notasTab);
        await tester.pumpAndSettle();
        await tester.tap(notasTab);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Nota NV-101'));
        await tester.pumpAndSettle();
        expect(find.byType(PurchaseDetailSheet), findsOneWidget);
        final detailRevert = find.descendant(
          of: find.byType(PurchaseDetailSheet),
          matching: find.text('Revertir devolución'),
        );
        await tester.ensureVisible(detailRevert);
        await tester.tap(detailRevert);
        await tester.pumpAndSettle();

        final detailReason = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextFormField),
        ).last;
        await tester.enterText(detailReason, 'Total desde detalle');
        await tester.tap(find.text('Confirmar reversa'));
        await tester.pumpAndSettle();

        final afterDetailRevert = await tester.runAsync(
          () => ComprasRepository(db).getItems(returnNoteId),
        );
        expect(afterDetailRevert!.single.cantidadDevuelta, 0);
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
    'PurchaseFormSheet splits 50 L Bellator @ USD 18 (TC 6.96) into 40 L warehouse + 10 L Raúl Quispe preserving Bs 6264.00 at 360x800',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());
      try {
        late Campana camp;
        await tester.runAsync(() async {
          final id = await CampanasRepository(db).createCampana(
            nombre: 'División Test',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          camp = await (db.select(
            db.campanas,
          )..where((t) => t.id.equals(id))).getSingle();
          await ComprasRepository(db).createSupplier(name: 'Proveedor Split');
          await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Bellator',
            unidad: 'L',
            categoria: 'INOCULANTE',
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
                      onPressed: () =>
                          showPurchaseFormSheet(context, campaign: camp),
                      child: const Text('Abrir compra'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Abrir compra'));
        await tester.pumpAndSettle();

        // Select supplier
        await tester.tap(
          find.widgetWithText(DropdownButtonFormField<String>, 'Proveedor *'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Proveedor Split').last);
        await tester.pumpAndSettle();

        // Note number
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Nro. de nota *'),
          'NV-SPLIT-1',
        );

        // Total declared Bs 6264,00
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Total declarado (Bs) *'),
          '6264,00',
        );

        // Add item via PurchaseItemEditorSheet
        final formScroll = find
            .descendant(
              of: find.byType(PurchaseFormSheet),
              matching: find.byType(Scrollable),
            )
            .first;
        final addItemBtn = find.widgetWithText(FilledButton, 'Agregar ítem');
        await tester.scrollUntilVisible(addItemBtn, 200, scrollable: formScroll);
        await tester.pumpAndSettle();
        await tester.tap(addItemBtn);
        await tester.pumpAndSettle();

        final pickBtn = find.text('Buscar producto (nombre o alias) *');
        await tester.tap(pickBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bellator (L)').last);
        await tester.pumpAndSettle();

        // Switch line currency to $us
        await tester.tap(find.text('\$us'));
        await tester.pumpAndSettle();

        // Enter qty 50 and price 18
        final qtyField = find.widgetWithText(TextFormField, 'Cantidad (L) *');
        final priceField = find.widgetWithText(
          TextFormField,
          'Precio unit. (USD) *',
        );
        await tester.enterText(qtyField, '50');
        await tester.enterText(priceField, '18');
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar'));
        await tester.pumpAndSettle();

        // Verify sticky summary bar shows Bs 6264.00 before split
        expect(find.text('1 ítem · Calc: Bs 6264.00'), findsOneWidget);

        // Open Dividir dialog via card's Dividir icon button
        final splitBtn = find.byTooltip('Dividir');
        await tester.ensureVisible(splitBtn);
        await tester.pumpAndSettle();
        await tester.tap(splitBtn);
        await tester.pumpAndSettle();

        // Split 10 L to Tercero por cobrar (Raúl Quispe)
        final splitQtyField = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(TextFormField, 'Cantidad a separar (L) *'),
        );
        await tester.enterText(splitQtyField, '10');
        await tester.pumpAndSettle();
        expect(
          find.text('Línea original: 40 L · Nueva línea: 10 L'),
          findsOneWidget,
        );

        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.widgetWithText(
              DropdownButtonFormField<String>,
              'Destino de la parte separada *',
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Tercero por cobrar').last);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.widgetWithText(
              TextFormField,
              'Nombre del tercero *',
            ),
          ),
          'Raúl Quispe',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Dividir línea'));
        await tester.pumpAndSettle();

        // Verify 2 lines (40 L + 10 L) and exact total Bs 6264.00
        expect(find.text('Ítems de la nota (2)'), findsOneWidget);
        expect(find.text('2 ítems · Calc: Bs 6264.00'), findsOneWidget);
        final saveBtn = find.widgetWithText(FilledButton, 'Guardar nota');
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        // Verify DB stock = 40 L, third-party receivable = 10 L Raúl Quispe
        final lots = await tester.runAsync(
          () => db.select(db.lotesStock).get(),
        );
        expect(lots, hasLength(1));
        expect(lots!.single.cantidadDisponible, 400000);

        final thirdParty = await tester.runAsync(
          () => ComprasRepository(db)
              .watchThirdPartyReceivables(camp.id)
              .first,
        );
        expect(thirdParty, hasLength(1));
        expect(thirdParty!.single.item.terceroNombre, 'Raúl Quispe');
        expect(thirdParty.single.item.cantidadComprada, 100000);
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
