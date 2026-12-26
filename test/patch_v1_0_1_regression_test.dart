import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/caja_comun/presentation/cash_ledger_page.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/data/producer_notebook_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/conciliacion/presentation/cuadre_home_page.dart';
import 'package:agrohoy/features/costos_operativos/data/operating_costs_repository.dart';
import 'package:agrohoy/features/costos_operativos/domain/operating_cost_models.dart';
import 'package:agrohoy/features/exportacion/data/local_backup_service.dart';
import 'package:agrohoy/features/sincronizacion/data/scoped_cloud_sync_service.dart';
import 'package:agrohoy/features/sincronizacion/domain/cloud_sync_gateway.dart';
import 'package:agrohoy/features/sincronizacion/domain/sync_models.dart';
import 'package:agrohoy/features/ventas/data/ventas_repository.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sq;

import 'helpers/in_memory_cloud_sync_relay.dart';

const _org = '10000000-0000-4000-8000-000000000001';
const _user = '30000000-0000-4000-8000-000000000001';

void main() {
  test('migrates v1 -> v9 and v8 -> v9 preserving data and FKs', () async {
    final dir = await Directory.systemTemp.createTemp('agrohoy_p101_mig_');
    addTearDown(() => dir.delete(recursive: true));

    // v1 -> v9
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
      expect(await v1Db.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
      expect((await v1Db.select(v1Db.campanas).getSingle()).nombre, 'Campaña V1');
    } finally {
      await v1Db.close();
    }

    // v8 -> v9
    final v8File = File.fromUri(dir.uri.resolve('v8.sqlite'));
    final seed = AppDatabase(NativeDatabase(v8File));
    late String campId;
    try {
      campId = await CampanasRepository(seed).createCampana(
        nombre: 'Campaña V8',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      await CashLedgerRepository(seed).recordMovement(
        campaignId: campId,
        category: CashCategory.openingBalance,
        date: '2026-05-01',
        description: 'Saldo previo v8',
        grossCents: 100000,
      );
    } finally {
      await seed.close();
    }

    final raw = sq.sqlite3.open(v8File.path);
    try {
      raw.execute('''
        PRAGMA foreign_keys = OFF;
        DROP INDEX IF EXISTS idx_caja_movimientos_origen;
        DROP INDEX IF EXISTS idx_caja_movimientos_saldo_inicial;
        DROP INDEX IF EXISTS idx_caja_movimientos_arrastre_origen;
        CREATE TABLE caja_v8 (
          id TEXT NOT NULL PRIMARY KEY,
          campana_id TEXT NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
          fecha TEXT NOT NULL,
          categoria TEXT NOT NULL,
          concepto TEXT NOT NULL,
          monto_bruto_bs INTEGER NOT NULL,
          retencion_bs INTEGER NOT NULL DEFAULT 0,
          productor_id TEXT REFERENCES productores(id) ON DELETE RESTRICT,
          campana_origen_id TEXT UNIQUE REFERENCES campanas(id) ON DELETE RESTRICT,
          origen_tabla TEXT,
          origen_id TEXT,
          created_at INTEGER NOT NULL DEFAULT 0,
          updated_at INTEGER NOT NULL DEFAULT 0,
          sync_status TEXT NOT NULL DEFAULT 'PENDING'
        ) STRICT;
        INSERT INTO caja_v8 (
          id, campana_id, fecha, categoria, concepto, monto_bruto_bs,
          retencion_bs, productor_id, campana_origen_id, origen_tabla,
          origen_id, created_at, updated_at, sync_status
        )
        SELECT id, campana_id, fecha, categoria, concepto, monto_bruto_bs,
               retencion_bs, productor_id, campana_origen_id, origen_tabla,
               origen_id, created_at, updated_at, sync_status
        FROM caja_movimientos;
        DROP TABLE caja_movimientos;
        ALTER TABLE caja_v8 RENAME TO caja_movimientos;

        CREATE TABLE comp_v8 (
          id TEXT NOT NULL PRIMARY KEY,
          campana_id TEXT NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
          fecha TEXT NOT NULL,
          socio_origen_id TEXT NOT NULL REFERENCES productores(id) ON DELETE RESTRICT,
          socio_destino_id TEXT NOT NULL REFERENCES productores(id) ON DELETE RESTRICT,
          concepto TEXT NOT NULL,
          monto_bs INTEGER NOT NULL,
          created_at INTEGER NOT NULL DEFAULT 0,
          updated_at INTEGER NOT NULL DEFAULT 0,
          sync_status TEXT NOT NULL DEFAULT 'PENDING'
        ) STRICT;
        DROP TABLE compensaciones_socios;
        ALTER TABLE comp_v8 RENAME TO compensaciones_socios;
        PRAGMA user_version = 8;
      ''');
    } finally {
      raw.close();
    }

    final migrated = AppDatabase(NativeDatabase(v8File));
    try {
      final v = await migrated.customSelect('PRAGMA user_version').getSingle();
      expect(v.read<int>('user_version'), 12);
      expect(await migrated.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
      final snap = await CashLedgerRepository(migrated).getSnapshot(campId);
      expect(snap.openingCents, 100000);
      expect(snap.closingCents, 100000);
    } finally {
      await migrated.close();
    }
  });

  testWidgets(
    'CashLedger voidMovement & voidCompensation exclude from balances and support Anular at 360px',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String campId;
        late String openingId;
        late String compId;
        await tester.runAsync(() async {
          final campanas = CampanasRepository(db);
          campId = await campanas.createCampana(
            nombre: 'Invierno 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final ana = await campanas.createProductor(nombre: 'Ana');
          final beto = await campanas.createProductor(nombre: 'Beto');
          await campanas.createLote(
            campanaId: campId,
            productorId: ana,
            nombreLote: 'Lote A',
            hectareasScale2: 1000,
          );
          await campanas.createLote(
            campanaId: campId,
            productorId: beto,
            nombreLote: 'Lote B',
            hectareasScale2: 1000,
          );

          final cash = CashLedgerRepository(db);
          openingId = await cash.recordMovement(
            campaignId: campId,
            category: CashCategory.openingBalance,
            date: '2026-05-01',
            description: 'Saldo erróneo',
            grossCents: 99900,
          );
          await cash.voidMovement(openingId, reason: 'Error de tipeo');
          await expectLater(
            cash.voidMovement(openingId, reason: 'Doble'),
            throwsStateError,
          );
          // Re-insert corrected opening balance after voiding previous.
          await cash.recordMovement(
            campaignId: campId,
            category: CashCategory.openingBalance,
            date: '2026-05-01',
            description: 'Saldo corregido',
            grossCents: 200000,
          );
          // Origin-linked movement can be re-posted after voiding.
          final firstLinked = await cash.recordMovement(
            campaignId: campId,
            category: CashCategory.otherIncome,
            date: '2026-05-02',
            description: 'Asiento original',
            grossCents: 50000,
            origin: const CashMovementOrigin(
              table: CashOriginTable.operatingCost,
              id: 'cost-1',
            ),
          );
          await cash.voidMovement(firstLinked, reason: 'Monto incorrecto');
          await cash.recordMovement(
            campaignId: campId,
            category: CashCategory.otherIncome,
            date: '2026-05-02',
            description: 'Asiento corregido',
            grossCents: 60000,
            origin: const CashMovementOrigin(
              table: CashOriginTable.operatingCost,
              id: 'cost-1',
            ),
          );
          compId = await cash.recordCompensation(
            campaignId: campId,
            date: '2026-05-03',
            fromProducerId: ana,
            toProducerId: beto,
            amountCents: 30000,
            description: 'Cruce equivocado',
          );
          await cash.voidCompensation(compId, reason: 'Monto invertido');

          final snap = await cash.getSnapshot(campId);
          expect(snap.openingCents, 200000);
          expect(snap.incomeCents, 60000);
          expect(snap.closingCents, 260000);
          expect(snap.partnerBalances.every((p) => p.balanceCents == 0), isTrue);
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: CashLedgerPage(initialCampaignId: campId),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        final verticalScrollable = find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.text('Anulado'),
          150,
          scrollable: verticalScrollable,
        );
        expect(find.text('Anulado'), findsWidgets);
        await tester.scrollUntilVisible(
          find.widgetWithText(OutlinedButton, 'Anular'),
          -150,
          scrollable: verticalScrollable,
        );
        final anularBtn = find.widgetWithText(OutlinedButton, 'Anular').first;
        await tester.ensureVisible(anularBtn);
        await tester.tap(anularBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Motivo de anulación'),
          'Prueba UI',
        );
        await tester.tap(find.text('Confirmar anulación'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Movimiento anulado.'), findsOneWidget);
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
    'seed receivable collection, cash loans, and Por cobrar card on CuadreHomePage',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String campId;
        late String seedCostId;
        late String seedCostCashId;
        await tester.runAsync(() async {
          final campanas = CampanasRepository(db);
          campId = await campanas.createCampana(
            nombre: 'Verano 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final prodId = await campanas.createProductor(nombre: 'Marco');
          await campanas.createLote(
            campanaId: campId,
            productorId: prodId,
            nombreLote: 'Norte',
            hectareasScale2: 1000,
          );
          final costs = OperatingCostsRepository(db);
          seedCostId = await costs.save(
            OperatingCostDraft(
              campaignId: campId,
              date: '2026-05-02',
              kind: OperatingCostKind.thirdPartySeedSale,
              detail: 'Semilla fiada A',
              recordingMode: OperatingCostRecordingMode.directAmount,
              originalUnitPriceScale4: 4000000, // 400 Bs
              collectionStatus: OperatingCostCollectionStatus.onCredit,
              thirdPartyName: 'Vecino A',
              allocationBasis: OperatingAllocationBasis.direct,
              producerIds: {prodId},
            ),
          );
          seedCostCashId = await costs.save(
            OperatingCostDraft(
              campaignId: campId,
              date: '2026-05-03',
              kind: OperatingCostKind.thirdPartySeedSale,
              detail: 'Semilla fiada B',
              recordingMode: OperatingCostRecordingMode.directAmount,
              originalUnitPriceScale4: 3000000, // 300 Bs
              collectionStatus: OperatingCostCollectionStatus.onCredit,
              thirdPartyName: 'Vecino B',
              allocationBasis: OperatingAllocationBasis.direct,
              producerIds: {prodId},
            ),
          );
          final cash = CashLedgerRepository(db);
          await cash.recordMovement(
            campaignId: campId,
            category: CashCategory.thirdPartyLoan,
            date: '2026-05-04',
            description: 'Préstamo vecino',
            grossCents: 100000, // 1000 Bs
          );
          await cash.recordMovement(
            campaignId: campId,
            category: CashCategory.loanRepayment,
            date: '2026-05-05',
            description: 'Abono préstamo',
            grossCents: 25000, // 250 Bs -> 750 Bs pendiente
          );

          // Collect seed A without cash entry, seed B WITH cash entry.
          await costs.markSeedReceivableCollected(
            seedCostId,
            collectionDate: '2026-05-06',
            registerInCashLedger: false,
          );
          await costs.markSeedReceivableCollected(
            seedCostCashId,
            collectionDate: '2026-05-07',
            registerInCashLedger: true,
            reference: 'REC-09',
          );
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const CuadreHomePage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Por cobrar = 750.00 Bs (cash loan net); seed receivables both collected.
        expect(find.text('Bs 750.00'), findsOneWidget);
        // Caja disponible = -1000 + 250 + 300 = -450.00 Bs
        expect(find.text('Bs -450.00'), findsOneWidget);
        await tester.tap(find.text('Por cobrar'));
        await tester.pumpAndSettle();
        expect(find.text('Desglose Por cobrar'), findsOneWidget);
        expect(find.text('Préstamos caja: Bs 750.00'), findsOneWidget);
        expect(find.text('Semilla fiada: Bs 0.00'), findsOneWidget);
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
    'Ventas payment status cash opt-in and delete guards / joint voiding for sales & purchases',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final campanas = CampanasRepository(db);
      final campId = await campanas.createCampana(
        nombre: 'Invierno 2026',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final prodId = await campanas.createProductor(nombre: 'Ana');
      final plotId = await campanas.createLote(
        campanaId: campId,
        productorId: prodId,
        nombreLote: 'Lote 1',
        hectareasScale2: 1000,
      );
      final productId = await CatalogoRepository(db).createProducto(
        nombreCanonico: 'Glifosato',
        unidad: 'L',
        categoria: 'HERBICIDA',
      );
      final compras = ComprasRepository(db);
      final supplierId = await compras.createSupplier(name: 'Prov');
      final purchase = await compras.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supplierId,
          number: 'NV-1',
          date: '2026-05-02',
          declaredCents: 100000,
          lines: [
            PurchaseLineDraft(
              productId: productId,
              quantity: 100000,
              unitPriceOriginal: 1000000,
              deliveryState: PurchaseDeliveryStates.porRecoger,
            ),
          ],
        ),
        registerInCashLedger: true,
      );

      final ventas = VentasRepository(db);
      final liqId = await ventas.createLiquidation(
        SaleLiquidationDraft(
          campaignId: campId,
          industry: 'Gravetal',
          pricePerTonneScale4: 20000000,
          printedTotalCents: 200000,
          paymentState: SalePaymentStates.pendiente,
          items: [
            GrainDeliveryItemDraft(
              plotId: plotId,
              producerId: prodId,
              entryDate: '2026-07-01',
              guideNumber: 'G-1',
              netWeightKgScale4: 10000000,
            ),
          ],
        ),
      );
      await ventas.updatePaymentStatus(
        liqId,
        paymentState: SalePaymentStates.pagada,
        paymentDate: '2026-07-05',
        registerInCashLedger: true,
      );
      // Calling again with registerInCashLedger=true does not duplicate.
      await ventas.updatePaymentStatus(
        liqId,
        paymentState: SalePaymentStates.pagada,
        paymentDate: '2026-07-05',
        registerInCashLedger: true,
      );
      final cash = CashLedgerRepository(db);
      expect((await cash.getSnapshot(campId)).closingCents, 100000);

      // Delete without voidLinkedCashMovement is blocked.
      await expectLater(ventas.deleteLiquidation(liqId), throwsStateError);
      await expectLater(
        compras.deletePurchase(purchase.noteId),
        throwsStateError,
      );

      // Delete with joint void succeeds and leaves cash balanced at 0.
      await ventas.deleteLiquidation(liqId, voidLinkedCashMovement: true);
      await compras.deletePurchase(
        purchase.noteId,
        voidLinkedCashMovement: true,
      );
      expect((await cash.getSnapshot(campId)).closingCents, 0);
    },
  );

  test(
    'ProducerNotebookRepository isolates homonymous producers strictly by UUID',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final campanas = CampanasRepository(db);
      final campId = await campanas.createCampana(
        nombre: 'Invierno 2026',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final juan1 = await campanas.createProductor(nombre: 'Juan Pérez');
      final juan2 = await campanas.createProductor(nombre: 'Juan Pérez');
      await campanas.createLote(
        campanaId: campId,
        productorId: juan1,
        nombreLote: 'Lote 1',
        hectareasScale2: 1000,
      );
      await campanas.createLote(
        campanaId: campId,
        productorId: juan2,
        nombreLote: 'Lote 2',
        hectareasScale2: 1000,
      );

      final cash = CashLedgerRepository(db);
      await cash.recordMovement(
        campaignId: campId,
        category: CashCategory.partnerContribution,
        date: '2026-05-02',
        description: 'Aporte Juan 1',
        grossCents: 100000,
        partnerId: juan1,
      );
      await cash.recordMovement(
        campaignId: campId,
        category: CashCategory.partnerWithdrawalAdvance,
        date: '2026-05-03',
        description: 'Anticipo Juan 2',
        grossCents: 40000,
        partnerId: juan2,
      );
      await cash.recordCompensation(
        campaignId: campId,
        date: '2026-05-04',
        fromProducerId: juan1,
        toProducerId: juan2,
        amountCents: 10000,
        description: 'Cruce entre homónimos',
      );

      final notebook = ProducerNotebookRepository(db);
      final s1 = await notebook.loadSummary(
        campaignId: campId,
        producerId: juan1,
      );
      final s2 = await notebook.loadSummary(
        campaignId: campId,
        producerId: juan2,
      );

      expect(s1.partnerAccountNetCents, 90000);
      expect(s1.cashAndCrossLines.map((l) => l.title), [
        'Aporte Juan 1',
        'Cruce cedido a Juan Pérez',
      ]);
      expect(s2.partnerAccountNetCents, -30000);
      expect(s2.cashAndCrossLines.map((l) => l.title), [
        'Anticipo Juan 2',
        'Cruce recibido de Juan Pérez',
      ]);
    },
  );

  test(
    'ScopedCloudSyncService guards missing external campaign FKs on caja_movimientos & conteos_fisicos',
    () async {
      final relay = InMemoryCloudSyncRelay();
      final dbA = AppDatabase(NativeDatabase.memory());
      final dbB = AppDatabase(NativeDatabase.memory());
      addTearDown(() async {
        await dbA.close();
        await dbB.close();
      });

      final campanasA = CampanasRepository(dbA);
      final originCampId = await campanasA.createCampana(
        nombre: 'Campaña Previa',
        estado: CampanaEstados.cerrada,
        fechaInicio: '2025-05-01',
        fechaFin: '2025-08-31',
      );
      final camp2Id = await campanasA.createCampana(
        nombre: 'Campaña 2',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final futureCampId = await campanasA.createCampana(
        nombre: 'Campaña Futura',
        estado: CampanaEstados.planificada,
        fechaInicio: '2027-05-01',
      );
      final prodId = await CatalogoRepository(dbA).createProducto(
        nombreCanonico: 'Glifosato',
        unidad: 'L',
        categoria: 'HERBICIDA',
      );
      await CashLedgerRepository(dbA).recordMovement(
        campaignId: camp2Id,
        category: CashCategory.carryForward,
        date: '2026-05-02',
        description: 'Arrastre desde previa',
        grossCents: 150000,
        originCampaignId: originCampId,
      );
      await dbA.into(dbA.conteosFisicos).insert(
            ConteosFisicosCompanion.insert(
              id: AppDatabase.newId(),
              campanaId: camp2Id,
              productoId: prodId,
              fechaConteo: '2026-08-30',
              cantidadTeorica: 10000,
              cantidadFisica: 10000,
              traspasadoCampanaId: Value(futureCampId),
            ),
          );

      final scope = CloudSyncScope(organizationId: _org, campaignId: camp2Id);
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
      expect(await dbB.select(dbB.cajaMovimientos).get(), isEmpty);
      final countB = await dbB.select(dbB.conteosFisicos).getSingle();
      expect(countB.traspasadoCampanaId, isNull);
      final conflicts = await syncB.store.watchConflicts(scope: scope).first;
      expect(conflicts, hasLength(2));
    },
  );

  test(
    'LocalBackupService.restoreFromBackupZip clears all 7 local sync_* tables and resets sync_apply_guard',
    () async {
      final root = await Directory.systemTemp.createTemp('agrohoy_p101_bk_');
      addTearDown(() => root.delete(recursive: true));
      final srcDir = Directory('${root.path}/src')..createSync();
      final dstDir = Directory('${root.path}/dst')..createSync();
      final photoDir = Directory('${srcDir.path}/purchase_photos')..createSync();
      final photo = File('${photoDir.path}/inv.jpg')
        ..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);

      final srcDb = AppDatabase(NativeDatabase(File('${srcDir.path}/agrohoy.sqlite')));
      final backupSrc = LocalBackupService(
        supportDirectoryProvider: () async => srcDir,
      );
      late File zipFile;
      try {
        final campId = await CampanasRepository(srcDb).createCampana(
          nombre: 'Respaldo Sync Clean',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-05-01',
        );
        final supplierId = await ComprasRepository(srcDb).createSupplier(name: 'P');
        final prodId = await CatalogoRepository(srcDb).createProducto(
          nombreCanonico: 'Insumo',
          unidad: 'L',
          categoria: 'HERBICIDA',
        );
        await ComprasRepository(srcDb).createPurchase(
          PurchaseDraft(
            campaignId: campId,
            supplierId: supplierId,
            number: 'NV-1',
            date: '2026-05-02',
            declaredCents: 10000,
            photoPath: photo.path,
            lines: [
              PurchaseLineDraft(
                productId: prodId,
                quantity: 10000,
                unitPriceOriginal: 100000,
              ),
            ],
          ),
        );
        // Populate all 7 sync_* tables + flip sync_apply_guard = 1.
        await srcDb.customStatement(
          "INSERT INTO sync_cursors VALUES ('campanas', 'cur', 1)",
        );
        await srcDb.customStatement(
          "INSERT INTO sync_tombstones VALUES ('productos', 'p1', 1, 'PENDING')",
        );
        await srcDb.customStatement(
          "INSERT INTO sync_photo_uploads VALUES ('/old/a.jpg', 'key', 1)",
        );
        await srcDb.customStatement(
          "INSERT INTO sync_scope_bindings VALUES ('u', '$_org', '$campId', 5, 1, 'ACTIVE', 1, 1)",
        );
        await srcDb.customStatement(
          "INSERT INTO sync_record_revisions VALUES ('$_org', '$campId', 'campanas', '$campId', 1, 1, NULL, 0, 1)",
        );
        await srcDb.customStatement(
          "INSERT INTO sync_conflict_log VALUES ('c1', '$_org', '$campId', 'campanas', '$campId', 'remoteWins', 'd', NULL, 1)",
        );
        await srcDb.customStatement(
          "INSERT INTO sync_photo_cache VALUES ('$_org', '$campId', 'purchase_photos', '/old/a.jpg', 'k1', 1)",
        );
        await srcDb.customStatement('UPDATE sync_apply_guard SET active = 1 WHERE id = 1');

        final export = await backupSrc.createBackupZip(db: srcDb);
        zipFile = File(export.zipPath);
      } finally {
        await srcDb.close();
      }

      final backupDst = LocalBackupService(
        supportDirectoryProvider: () async => dstDir,
      );
      await backupDst.restoreFromBackupZip(
        zipFile: zipFile,
        closeActiveDatabase: () async {},
      );
      final restoredDb = AppDatabase(
        NativeDatabase(File('${dstDir.path}/agrohoy.sqlite')),
      );
      try {
        expect(await restoredDb.select(restoredDb.campanas).get(), hasLength(1));
        final note = await restoredDb.select(restoredDb.notasCompra).getSingle();
        expect(
          note.fotoUrl!.replaceAll('/', Platform.pathSeparator),
          startsWith(dstDir.path.replaceAll('/', Platform.pathSeparator)),
        );
        expect(File(note.fotoUrl!).existsSync(), isTrue);

        for (final table in const [
          'sync_cursors',
          'sync_tombstones',
          'sync_photo_uploads',
          'sync_scope_bindings',
          'sync_record_revisions',
          'sync_conflict_log',
          'sync_photo_cache',
        ]) {
          final count = await restoredDb
              .customSelect('SELECT COUNT(*) AS n FROM $table')
              .getSingle();
          expect(count.read<int>('n'), 0, reason: '$table should be cleared');
        }
        final guard = await restoredDb
            .customSelect('SELECT active FROM sync_apply_guard WHERE id = 1')
            .getSingle();
        expect(guard.read<int>('active'), 0);
      } finally {
        await restoredDb.close();
      }
    },
  );
}
