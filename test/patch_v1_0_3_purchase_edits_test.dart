import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/presentation/purchase_detail_sheet.dart';
import 'package:agrohoy/features/compras/presentation/purchase_form_sheet.dart';
import 'package:agrohoy/features/conciliacion/data/cash_bridge_repository.dart';
import 'package:agrohoy/features/sincronizacion/data/scoped_cloud_sync_service.dart';
import 'package:agrohoy/features/sincronizacion/domain/cloud_sync_gateway.dart';
import 'package:agrohoy/features/sincronizacion/domain/sync_models.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sq;

import 'helpers/in_memory_cloud_sync_relay.dart';

const _org = '10000000-0000-4000-8000-000000000001';
const _user = '30000000-0000-4000-8000-000000000001';

void main() {
  testWidgets(
    'PurchaseFormSheet places Agregar línea below last line card and adds a line at 360x800',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());
      try {
        late Campana camp;
        await tester.runAsync(() async {
          final id = await CampanasRepository(db).createCampana(
            nombre: 'UX Botón',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          camp = await (db.select(
            db.campanas,
          )..where((t) => t.id.equals(id))).getSingle();
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(body: PurchaseFormSheet(campaign: camp)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Ítems de la nota (0)'), findsOneWidget);
        final formScroll = find
            .descendant(
              of: find.byType(PurchaseFormSheet),
              matching: find.byType(Scrollable),
            )
            .first;

        final addBtnFinder = find.widgetWithText(
          FilledButton,
          'Agregar ítem',
        );
        await tester.scrollUntilVisible(
          addBtnFinder,
          150,
          scrollable: formScroll,
        );
        await tester.pumpAndSettle();
        expect(tester.getSize(addBtnFinder).height, greaterThanOrEqualTo(48));

        await tester.tap(addBtnFinder);
        await tester.pumpAndSettle();
        expect(find.text('Guardar y agregar otro'), findsOneWidget);
        expect(find.text('Buscar producto (nombre o alias) *'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
        tester.view.reset();
      }
    },
  );

  test(
    'migrates v1 -> v11 and v10 -> v11 adding void columns, partial unique index, and excluding voided notes from audit view',
    () async {
      final dir = await Directory.systemTemp.createTemp('agrohoy_p103_mig_');
      addTearDown(() => dir.delete(recursive: true));

      // v1 -> v11
      final v1File = File.fromUri(dir.uri.resolve('v1.sqlite'));
      final v1Db = AppDatabase(
        NativeDatabase(
          v1File,
          setup: (raw) {
            raw.execute(File('test/fixtures/schema_v1.sql').readAsStringSync());
            raw.execute('''
              INSERT INTO campanas (id, nombre, estado, fecha_inicio)
                VALUES ('c-v1', 'Campaña V1', 'ACTIVA', '2025-05-01');
              PRAGMA user_version = 1;
            ''');
          },
        ),
      );
      try {
        final v = await v1Db.customSelect('PRAGMA user_version').getSingle();
        expect(v.read<int>('user_version'), 12);
        expect(
          await v1Db.customSelect('PRAGMA foreign_key_check').get(),
          isEmpty,
        );
      } finally {
        await v1Db.close();
      }

      // v10 -> v11
      final v10File = File.fromUri(dir.uri.resolve('v10.sqlite'));
      final seed = AppDatabase(NativeDatabase(v10File));
      try {
        final campId = await CampanasRepository(seed).createCampana(
          nombre: 'Campaña V10',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-05-01',
        );
        final supplierId = await ComprasRepository(
          seed,
        ).createSupplier(name: 'Agro V10');
        final prodId = await CatalogoRepository(seed).createProducto(
          nombreCanonico: 'Insumo V10',
          unidad: 'L',
          categoria: 'HERBICIDA',
        );
        await ComprasRepository(seed).createPurchase(
          PurchaseDraft(
            campaignId: campId,
            supplierId: supplierId,
            number: 'NV-10',
            date: '2026-05-02',
            declaredCents: 8000,
            lines: [
              PurchaseLineDraft(
                productId: prodId,
                quantity: 10000,
                unitPriceOriginal: 800000,
              ),
            ],
          ),
        );
      } finally {
        await seed.close();
      }

      final raw = sq.sqlite3.open(v10File.path);
      try {
        raw.execute('''
          PRAGMA foreign_keys = OFF;
          DROP VIEW IF EXISTS v_auditoria_notas_compra;
          DROP INDEX IF EXISTS idx_notas_compra_proveedor_nro;
          CREATE TABLE notas_compra_v10 (
            id TEXT NOT NULL PRIMARY KEY,
            sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
            updated_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
            campana_id TEXT NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
            proveedor_id TEXT NOT NULL REFERENCES proveedores(id) ON DELETE RESTRICT,
            nro_nota TEXT NOT NULL CHECK (length(nro_nota) <= 60),
            fecha TEXT NOT NULL,
            moneda TEXT NOT NULL DEFAULT 'BOB' CHECK (moneda IN ('BOB', 'USD')),
            tipo_cambio INTEGER NOT NULL DEFAULT 10000 CHECK (tipo_cambio > 0) CHECK (tipo_cambio BETWEEN -9999999999 AND 9999999999),
            total_declarado_bs INTEGER NOT NULL CHECK (total_declarado_bs >= 0) CHECK (total_declarado_bs BETWEEN -99999999999999 AND 99999999999999),
            descuento_global_bs INTEGER NOT NULL DEFAULT 0 CHECK (descuento_global_bs BETWEEN -99999999999999 AND 99999999999999),
            foto_url TEXT,
            observaciones TEXT,
            created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
            UNIQUE (proveedor_id, nro_nota)
          ) STRICT;
          INSERT INTO notas_compra_v10 (
            id, sync_status, updated_at, campana_id, proveedor_id, nro_nota,
            fecha, moneda, tipo_cambio, total_declarado_bs, descuento_global_bs,
            foto_url, observaciones, created_at
          )
          SELECT
            id, sync_status, updated_at, campana_id, proveedor_id, nro_nota,
            fecha, moneda, tipo_cambio, total_declarado_bs, descuento_global_bs,
            foto_url, observaciones, created_at
          FROM notas_compra;
          DROP TABLE notas_compra;
          ALTER TABLE notas_compra_v10 RENAME TO notas_compra;
          PRAGMA user_version = 10;
          PRAGMA foreign_keys = ON;
        ''');
      } finally {
        raw.close();
      }

      final migrated = AppDatabase(NativeDatabase(v10File));
      try {
        final v = await migrated
            .customSelect('PRAGMA user_version')
            .getSingle();
        expect(v.read<int>('user_version'), 12);
        expect(
          await migrated.customSelect('PRAGMA foreign_key_check').get(),
          isEmpty,
        );
        final cols = (await migrated
                .customSelect('PRAGMA table_info(notas_compra)')
                .get())
            .map((r) => r.read<String>('name'))
            .toSet();
        expect(cols, containsAll({'motivo_anulacion', 'anulado_at'}));
        final idx = await migrated
            .customSelect(
              "SELECT name FROM sqlite_master WHERE type = 'index' "
              "AND name = 'idx_notas_compra_proveedor_nro'",
            )
            .getSingleOrNull();
        expect(idx, isNotNull);
        expect(
          await migrated.select(migrated.vAuditoriaNotasCompra).get(),
          hasLength(1),
        );
      } finally {
        await migrated.close();
      }
    },
  );

  test(
    'editing unconsumed RECIBIDO item reverses old lot via DEVOLUCION, creates new lot, keeps cuadre & sync exact',
    () async {
      final relay = InMemoryCloudSyncRelay();
      final dbA = AppDatabase(NativeDatabase.memory());
      final dbB = AppDatabase(NativeDatabase.memory());
      addTearDown(() async {
        await dbA.close();
        await dbB.close();
      });

      final campId = await CampanasRepository(dbA).createCampana(
        nombre: 'Edición Segura',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final compras = ComprasRepository(dbA);
      final supplierId = await compras.createSupplier(name: 'Proveedor A');
      final prodId = await CatalogoRepository(dbA).createProducto(
        nombreCanonico: 'Inoculante',
        unidad: 'L',
        categoria: 'INOCULANTE',
      );
      final saved = await compras.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supplierId,
          number: 'NV-ED-1',
          date: '2026-05-02',
          declaredCents: 10000,
          lines: [
            PurchaseLineDraft(
              productId: prodId,
              quantity: 10000,
              unitPriceOriginal: 1000000,
              destination: PurchaseDestinations.campanaActual,
              deliveryState: PurchaseDeliveryStates.recibido,
            ),
          ],
        ),
      );
      final item = (await compras.getItems(saved.noteId)).single;

      // Edit to 2 L @ 10 USD * TC 6.96 = 139.20 Bs under SIEMBRA_INOCULANTE.
      await compras.updatePurchaseItem(
        item.id,
        PurchaseLineDraft(
          productId: prodId,
          quantity: 20000,
          unitPriceOriginal: 100000,
          currency: PurchaseCurrencies.usd,
          destination: PurchaseDestinations.siembraInoculante,
          deliveryState: PurchaseDeliveryStates.recibido,
        ),
        exchangeRate: 69600,
      );

      final updatedItem = (await compras.getItems(saved.noteId)).single;
      expect(updatedItem.moneda, PurchaseCurrencies.usd);
      expect(updatedItem.precioUnitBs, 696000);
      expect(updatedItem.destino, PurchaseDestinations.siembraInoculante);
      expect(updatedItem.subtotalNetoBs, 13920);

      final lots = await dbA.select(dbA.lotesStock).get();
      expect(lots, hasLength(2));
      expect(lots.where((l) => l.cantidadDisponible == 0), hasLength(1));
      expect(
        lots.singleWhere((l) => l.cantidadDisponible > 0).cantidadDisponible,
        20000,
      );

      final kardex = await dbA.select(dbA.movimientosKardex).get();
      expect(kardex.where((k) => k.tipo == 'DEVOLUCION'), hasLength(1));
      expect(
        kardex.singleWhere((k) => k.tipo == 'DEVOLUCION').observaciones,
        'REVERSA_EDICION_ITEM',
      );
      expect(kardex.where((k) => k.tipo == 'COMPRA'), hasLength(2));

      final cuadre = await dbA
          .select(dbA.vCuadreFisicoCampana)
          .getSingle();
      expect(cuadre.comprasNetas, cuadre.sobranteTeorico);
      expect(cuadre.sobranteTeorico, 20000);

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
    },
  );

  test(
    'blocks editing and voiding purchase when lot is consumed in an application',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final campanas = CampanasRepository(db);
      final campId = await campanas.createCampana(
        nombre: 'Bloqueo Consumo',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final marco = await campanas.createProductor(nombre: 'Marco');
      final plotId = await campanas.createLote(
        campanaId: campId,
        productorId: marco,
        nombreLote: 'Norte',
        hectareasScale2: 1000,
      );
      final compras = ComprasRepository(db);
      final supplierId = await compras.createSupplier(name: 'Agro');
      final prodId = await CatalogoRepository(db).createProducto(
        nombreCanonico: 'Fungicida X',
        unidad: 'L',
        categoria: 'FUNGICIDA',
      );
      final saved = await compras.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supplierId,
          number: 'NV-CONS-1',
          date: '2026-05-02',
          declaredCents: 10000,
          lines: [
            PurchaseLineDraft(
              productId: prodId,
              quantity: 20000,
              unitPriceOriginal: 500000,
            ),
          ],
        ),
      );
      final item = (await compras.getItems(saved.noteId)).single;

      await AplicacionesRepository(db).createApplication(
        ApplicationDraft(
          campaignId: campId,
          plotId: plotId,
          stageOrder: 2,
          stageName: '2.º Fungicida',
          area: 1000,
          date: '2026-05-05',
          items: [ApplicationItemDraft(productId: prodId, value: 10000)],
        ),
      );

      await expectLater(
        compras.updatePurchaseItem(
          item.id,
          PurchaseLineDraft(
            productId: prodId,
            quantity: 30000,
            unitPriceOriginal: 500000,
          ),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(contains('2.º Fungicida'), contains('Marco')),
          ),
        ),
      );
      await expectLater(
        compras.voidPurchaseNote(saved.noteId, reason: 'Error'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(contains('2.º Fungicida'), contains('Marco')),
          ),
        ),
      );
    },
  );

  test(
    'voidPurchaseNote reverses lots, voids linked cash movement, excludes from bridge/audit, and frees note number',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final campId = await CampanasRepository(db).createCampana(
        nombre: 'Anulación Nota',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final compras = ComprasRepository(db);
      final supplierId = await compras.createSupplier(name: 'Proveedor Z');
      final prodId = await CatalogoRepository(db).createProducto(
        nombreCanonico: 'Herbicida Z',
        unidad: 'L',
        categoria: 'HERBICIDA',
      );
      final saved = await compras.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supplierId,
          number: 'NV-DUP-99',
          date: '2026-05-02',
          declaredCents: 16000,
          lines: [
            PurchaseLineDraft(
              productId: prodId,
              quantity: 20000,
              unitPriceOriginal: 800000,
            ),
          ],
        ),
        registerInCashLedger: true,
      );

      await expectLater(
        compras.voidPurchaseNote(saved.noteId, reason: 'Factura duplicada'),
        throwsA(isA<StateError>()),
      );

      await compras.voidPurchaseNote(
        saved.noteId,
        reason: 'Factura duplicada',
        voidLinkedCashMovement: true,
      );

      final lot = await db.select(db.lotesStock).getSingle();
      expect(lot.cantidadDisponible, 0);
      final kardex = await db.select(db.movimientosKardex).get();
      expect(kardex.where((k) => k.tipo == 'DEVOLUCION'), hasLength(1));

      final cashSnap = await CashLedgerRepository(db).getSnapshot(campId);
      expect(cashSnap.closingCents, 0);
      expect(cashSnap.entries.single.isVoided, isTrue);

      expect(await db.select(db.vAuditoriaNotasCompra).get(), isEmpty);
      final bridge = await CashBridgeRepository(db).getSummary(campId);
      expect(bridge.netCampaignOutflowCents, 0);

      // Re-create corrected note with exact same (supplierId, number).
      final recreated = await compras.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supplierId,
          number: 'NV-DUP-99',
          date: '2026-05-03',
          declaredCents: 12000,
          lines: [
            PurchaseLineDraft(
              productId: prodId,
              quantity: 15000,
              unitPriceOriginal: 800000,
            ),
          ],
        ),
      );
      expect(recreated.noteId, isNot(saved.noteId));
      expect(await db.select(db.vAuditoriaNotasCompra).get(), hasLength(1));
    },
  );

  testWidgets(
    'PurchaseDetailSheet supports editing unconsumed item, adding item, and voiding note at 360x800',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());
      try {
        late PurchaseNoteSummary summary;
        late String campId;
        late String prod2Name;
        await tester.runAsync(() async {
          campId = await CampanasRepository(db).createCampana(
            nombre: 'UI Detalle',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final compras = ComprasRepository(db);
          final supplierId = await compras.createSupplier(name: 'Agro UI');
          final prod1 = await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Glifosato UI',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          prod2Name = 'Aceite UI';
          await CatalogoRepository(db).createProducto(
            nombreCanonico: prod2Name,
            unidad: 'L',
            categoria: 'COADYUVANTE',
          );
          await compras.createPurchase(
            PurchaseDraft(
              campaignId: campId,
              supplierId: supplierId,
              number: 'NV-UI-1',
              date: '2026-05-02',
              declaredCents: 8000,
              lines: [
                PurchaseLineDraft(
                  productId: prod1,
                  quantity: 10000,
                  unitPriceOriginal: 800000,
                ),
              ],
            ),
          );
          summary = (await compras.watchPurchaseNotes(campId).first).single;
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () =>
                          showPurchaseDetailSheet(context, summary: summary),
                      child: const Text('Abrir detalle'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Abrir detalle'));
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        final sheetScroll = find
            .descendant(
              of: find.byType(PurchaseDetailSheet),
              matching: find.byType(Scrollable),
            )
            .first;

        // Edit existing unconsumed item.
        final editBtn = find.widgetWithText(OutlinedButton, 'Editar');
        await tester.scrollUntilVisible(editBtn, 120, scrollable: sheetScroll);
        await tester.tap(editBtn);
        await tester.pumpAndSettle();
        expect(find.text('Editar ítem'), findsOneWidget);
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cantidad (L) *'),
          '2',
        );
        await tester.tap(find.text('Guardar'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Ítem actualizado.'), findsOneWidget);

        // Add a second item.
        final addItemBtn = find.widgetWithText(OutlinedButton, 'Agregar ítem');
        await tester.scrollUntilVisible(
          addItemBtn,
          120,
          scrollable: sheetScroll,
        );
        await tester.tap(addItemBtn);
        await tester.pumpAndSettle();
        expect(find.text('Agregar ítem'), findsWidgets);
        await tester.tap(
          find.widgetWithText(
            OutlinedButton,
            'Buscar producto (nombre o alias) *',
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('$prod2Name (L)'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cantidad (L) *'),
          '1',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Precio unit. (Bs) *'),
          '40',
        );
        await tester.tap(find.text('Guardar'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Ítem agregado a la nota.'), findsOneWidget);

        // Void the received note with reason.
        final voidBtn = find.widgetWithText(OutlinedButton, 'Anular nota');
        await tester.scrollUntilVisible(voidBtn, 150, scrollable: sheetScroll);
        await tester.tap(voidBtn);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Motivo de anulación *'),
          'Nota cargada dos veces',
        );
        await tester.tap(find.text('Confirmar anulación'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Nota anulada.'), findsOneWidget);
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
