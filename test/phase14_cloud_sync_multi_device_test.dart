import 'dart:convert';
import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/apuntes/data/field_notes_repository.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/costos_operativos/data/operating_costs_repository.dart';
import 'package:agrohoy/features/costos_operativos/domain/operating_cost_models.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/features/sincronizacion/data/scoped_cloud_sync_service.dart';
import 'package:agrohoy/features/sincronizacion/domain/cloud_sync_gateway.dart';
import 'package:agrohoy/features/sincronizacion/domain/sync_models.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/in_memory_cloud_sync_relay.dart';

const _org1 = '10000000-0000-4000-8000-000000000001';
const _org2 = '20000000-0000-4000-8000-000000000002';
const _userOpA = '30000000-0000-4000-8000-000000000001';
const _userOpB = '30000000-0000-4000-8000-000000000002';
const _userReader = '30000000-0000-4000-8000-000000000003';
const _userOrg2 = '30000000-0000-4000-8000-000000000004';

Future<void> _consume(
  AppDatabase db, {
  required String campaignId,
  required String productId,
  required String lotId,
  required int qty,
}) {
  return db.transaction(() async {
    await db
        .into(db.movimientosKardex)
        .insert(
          MovimientosKardexCompanion.insert(
            id: AppDatabase.newId(),
            campanaId: campaignId,
            productoId: productId,
            loteStockId: Value(lotId),
            tipo: 'APLICACION',
            cantidadSigned: -qty,
            costoUnitBs: const Value(800000),
          ),
        );
    await db.customStatement(
      'UPDATE lotes_stock SET cantidad_disponible = cantidad_disponible - ? '
      'WHERE id = ?',
      <Object?>[qty, lotId],
    );
  });
}

Future<int> _available(AppDatabase db, String lotId) async {
  final lot = await (db.select(
    db.lotesStock,
  )..where((t) => t.id.equals(lotId))).getSingle();
  return lot.cantidadDisponible;
}

void main() {
  test(
    'full A -> B sync replicates campaign, purchase+photo, FIFO app, operating cost, cash, and quick note+photo with zero local paths on wire',
    () async {
      final relay = InMemoryCloudSyncRelay();
      final dbA = AppDatabase(NativeDatabase.memory());
      final dbB = AppDatabase(NativeDatabase.memory());
      final dirA = Directory.systemTemp.createTempSync('agrohoy_p14_a_');
      final dirB = Directory.systemTemp.createTempSync('agrohoy_p14_b_');
      addTearDown(() async {
        await dbA.close();
        await dbB.close();
        if (dirA.existsSync()) dirA.deleteSync(recursive: true);
        if (dirB.existsSync()) dirB.deleteSync(recursive: true);
      });

      final purchasePhotoBytes = <int>[0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4];
      final notePhotoBytes = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 5, 6];
      final purchasePhoto = File('${dirA.path}/nota_privada_a.jpg')
        ..writeAsBytesSync(purchasePhotoBytes);
      final notePhoto = File('${dirA.path}/apunte_privado_a.png')
        ..writeAsBytesSync(notePhotoBytes);

      final campA = CampanasRepository(dbA);
      final campaignId = await campA.createCampana(
        nombre: 'Invierno 2026',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final producerId = await campA.createProductor(nombre: 'Ana Silva');
      final plotId = await campA.createLote(
        campanaId: campaignId,
        productorId: producerId,
        nombreLote: 'Lote Norte',
        hectareasScale2: 2000,
      );
      final productId = await CatalogoRepository(dbA).createProducto(
        nombreCanonico: 'Glifosato 480 SL',
        unidad: 'L',
        categoria: 'HERBICIDA',
      );
      final comprasA = ComprasRepository(dbA);
      final supplierId = await comprasA.createSupplier(name: 'Agro Salinas');
      final purchase = await comprasA.createPurchase(
        PurchaseDraft(
          campaignId: campaignId,
          supplierId: supplierId,
          number: 'NV-500',
          date: '2026-05-02',
          declaredCents: 160000,
          photoPath: purchasePhoto.path,
          lines: [
            PurchaseLineDraft(
              productId: productId,
              quantity: 200000, // 20 L
              unitPriceOriginal: 800000, // 80.00 Bs/L
            ),
          ],
        ),
      );
      await AplicacionesRepository(dbA).createApplication(
        ApplicationDraft(
          campaignId: campaignId,
          plotId: plotId,
          stageOrder: 1,
          stageName: 'Herbicida',
          area: 2000,
          date: '2026-05-03',
          items: [
            ApplicationItemDraft(
              productId: productId,
              mode: ApplicationCalculationModes.dosisHa,
              value: 500000, // 0.5 L/ha -> 10 L
            ),
          ],
        ),
      );
      await OperatingCostsRepository(dbA).save(
        OperatingCostDraft(
          campaignId: campaignId,
          date: '2026-05-04',
          kind: OperatingCostKind.grainFreight,
          detail: 'Flete soya',
          quantityScale4: 10000,
          unitPriceScale4: 5000000, // 500 Bs
          allocationBasis: OperatingAllocationBasis.direct,
          producerIds: {producerId},
        ),
      );
      await CashLedgerRepository(dbA).recordMovement(
        campaignId: campaignId,
        category: CashCategory.openingBalance,
        date: '2026-05-01',
        description: 'Saldo inicial',
        grossCents: 250000,
      );
      final noteId = await FieldNotesRepository(dbA).createNote(
        campaignId: campaignId,
        date: '2026-05-05',
        note: 'Diésel camioneta',
        estimatedAmountCents: 45000,
        photoPath: notePhoto.path,
      );

      final scope = CloudSyncScope(
        organizationId: _org1,
        campaignId: campaignId,
      );
      relay.addMember(scope, _userOpA, CloudSyncRole.operador);
      relay.addMember(scope, _userOpB, CloudSyncRole.operador);

      final syncA = ScopedCloudSyncService(
        dbA,
        relay.gatewayFor(scope: scope, userId: _userOpA),
        accountId: _userOpA,
        supportDirectoryProvider: () async => dirA,
      );
      final syncB = ScopedCloudSyncService(
        dbB,
        relay.gatewayFor(scope: scope, userId: _userOpB),
        accountId: _userOpB,
        supportDirectoryProvider: () async => dirB,
      );

      // Without explicit binding, sync refuses to infer ownership.
      final unboundReport = await syncA.sync();
      expect(unboundReport.outcome, SyncOutcome.partialFailure);

      await syncA.ensureExplicitBinding();
      await syncB.ensureExplicitBinding();

      final reportA = await syncA.sync();
      expect(reportA.outcome, SyncOutcome.success, reason: reportA.errorMessage);
      expect(reportA.uploadedPhotos, 2);

      // Wire inspection: ZERO local filesystem paths from Device A ever crossed.
      final wireDump = jsonEncode(relay.receivedPayloads);
      expect(wireDump.contains(dirA.path), isFalse);
      expect(wireDump.contains('nota_privada_a.jpg'), isFalse);
      expect(wireDump.contains('apunte_privado_a.png'), isFalse);
      expect(wireDump.contains('foto_url'), isFalse);
      expect(wireDump.contains('foto_boleta_url'), isFalse);

      final reportB = await syncB.sync();
      expect(reportB.outcome, SyncOutcome.success, reason: reportB.errorMessage);

      expect(await dbB.select(dbB.campanas).get(), hasLength(1));
      expect(await dbB.select(dbB.productores).get(), hasLength(1));
      expect(await dbB.select(dbB.aplicacionItemConsumos).get(), hasLength(1));
      expect(await dbB.select(dbB.costosOperativos).get(), hasLength(1));
      expect(await dbB.select(dbB.cajaMovimientos).get(), hasLength(1));
      expect(
        await dbB.select(dbB.movimientosKardex).get(),
        hasLength((await dbA.select(dbA.movimientosKardex).get()).length),
      );

      final purchaseB = await (dbB.select(
        dbB.notasCompra,
      )..where((t) => t.id.equals(purchase.noteId))).getSingle();
      expect(purchaseB.fotoUrl, isNotNull);
      expect(purchaseB.fotoUrl!.startsWith(dirB.path), isTrue);
      expect(
        sha256.convert(File(purchaseB.fotoUrl!).readAsBytesSync()).toString(),
        sha256.convert(purchasePhotoBytes).toString(),
      );

      final noteB = await (dbB.select(
        dbB.apuntesCampo,
      )..where((t) => t.id.equals(noteId))).getSingle();
      expect(noteB.fotoUrl, isNotNull);
      expect(noteB.fotoUrl!.startsWith(dirB.path), isTrue);
      expect(noteB.fotoUrl!.endsWith('.png'), isTrue);
      expect(
        sha256.convert(File(noteB.fotoUrl!).readAsBytesSync()).toString(),
        sha256.convert(notePhotoBytes).toString(),
      );
    },
  );

  test(
    'retry after lost ACK reuses pending_mutation_id with zero duplicate records or Kardex entries',
    () async {
      final relay = InMemoryCloudSyncRelay();
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final camp = CampanasRepository(db);
      final campaignId = await camp.createCampana(
        nombre: 'Verano 2026',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-10-01',
      );
      final prodId = await CatalogoRepository(db).createProducto(
        nombreCanonico: 'Paraquat 200',
        unidad: 'L',
        categoria: 'SECANTE',
      );
      await InventarioRepository(db).createInitialBalance(
        campaignId: campaignId,
        productId: prodId,
        quantity: 500000,
        unitCost: 600000,
        date: '2026-10-02',
      );

      final scope = CloudSyncScope(
        organizationId: _org1,
        campaignId: campaignId,
      );
      relay.addMember(scope, _userOpA, CloudSyncRole.operador);

      final sync = ScopedCloudSyncService(
        db,
        relay.gatewayFor(scope: scope, userId: _userOpA),
        accountId: _userOpA,
      );
      await sync.ensureExplicitBinding();

      relay.loseNextPushAck(table: 'movimientos_kardex');
      final first = await sync.sync();
      expect(first.outcome, SyncOutcome.offline);
      expect(relay.recordCount(scope, 'movimientos_kardex'), 1);

      final second = await sync.sync();
      expect(second.outcome, SyncOutcome.success);
      expect(relay.recordCount(scope, 'movimientos_kardex'), 1);
      expect(await db.select(db.movimientosKardex).get(), hasLength(1));
      expect(await sync.store.pendingCountForScope(scope), 0);
    },
  );

  test(
    'concurrent lot consumption converges via Kardex and records oversoldLot in sync_conflict_log',
    () async {
      final relay = InMemoryCloudSyncRelay();
      final dbA = AppDatabase(NativeDatabase.memory());
      final dbB = AppDatabase(NativeDatabase.memory());
      addTearDown(() async {
        await dbA.close();
        await dbB.close();
      });

      final campA = CampanasRepository(dbA);
      final campaignId = await campA.createCampana(
        nombre: 'Invierno Concurrente',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final prodId = await CatalogoRepository(dbA).createProducto(
        nombreCanonico: 'Glifosato',
        unidad: 'L',
        categoria: 'HERBICIDA',
      );
      await InventarioRepository(dbA).createInitialBalance(
        campaignId: campaignId,
        productId: prodId,
        quantity: 1000000, // 100 L
        unitCost: 800000,
        date: '2026-05-01',
      );
      final lotId = (await dbA.select(dbA.lotesStock).getSingle()).id;

      final scope = CloudSyncScope(
        organizationId: _org1,
        campaignId: campaignId,
      );
      relay.addMember(scope, _userOpA, CloudSyncRole.operador);
      relay.addMember(scope, _userOpB, CloudSyncRole.operador);
      final syncA = ScopedCloudSyncService(
        dbA,
        relay.gatewayFor(scope: scope, userId: _userOpA),
        accountId: _userOpA,
      );
      final syncB = ScopedCloudSyncService(
        dbB,
        relay.gatewayFor(scope: scope, userId: _userOpB),
        accountId: _userOpB,
      );
      await syncA.ensureExplicitBinding();
      await syncB.ensureExplicitBinding();
      expect((await syncA.sync()).outcome, SyncOutcome.success);
      expect((await syncB.sync()).outcome, SyncOutcome.success);
      expect(await _available(dbB, lotId), 1000000);

      // (a) Non-oversold concurrent consumption: 10 L + 15 L -> 75 L.
      await _consume(
        dbA,
        campaignId: campaignId,
        productId: prodId,
        lotId: lotId,
        qty: 100000,
      );
      await _consume(
        dbB,
        campaignId: campaignId,
        productId: prodId,
        lotId: lotId,
        qty: 150000,
      );
      expect((await syncA.sync()).outcome, SyncOutcome.success);
      final reportB = await syncB.sync();
      expect(reportB.outcome, SyncOutcome.success);
      expect(await _available(dbB, lotId), 750000);
      expect(
        reportB.conflictsOf(SyncConflictKind.ledgerRecalculated),
        isNotEmpty,
      );
      expect((await syncA.sync()).outcome, SyncOutcome.success);
      expect(await _available(dbA, lotId), 750000);

      // (b) Oversold concurrent consumption: 50 L + 40 L against 75 L -> 0 L + oversoldLot.
      await _consume(
        dbA,
        campaignId: campaignId,
        productId: prodId,
        lotId: lotId,
        qty: 500000,
      );
      await _consume(
        dbB,
        campaignId: campaignId,
        productId: prodId,
        lotId: lotId,
        qty: 400000,
      );
      expect((await syncA.sync()).outcome, SyncOutcome.success);
      final oversoldReport = await syncB.sync();
      expect(await _available(dbB, lotId), 0);
      expect(
        oversoldReport.conflictsOf(SyncConflictKind.oversoldLot),
        isNotEmpty,
      );

      final loggedConflicts = await syncB.store
          .watchConflicts(scope: scope)
          .first;
      expect(
        loggedConflicts.any((c) => c.kind == SyncConflictKind.oversoldLot.name),
        isTrue,
      );
      // Kardex ledger remains append-only and intact.
      expect(await dbB.select(dbB.movimientosKardex).get(), hasLength(5));
    },
  );

  test(
    'isolates Campaign 2 / Org 2 from Campaign 1 and enforces read-only RBAC for productor_lectura',
    () async {
      final relay = InMemoryCloudSyncRelay();
      final dbA = AppDatabase(NativeDatabase.memory());
      final dbReader = AppDatabase(NativeDatabase.memory());
      addTearDown(() async {
        await dbA.close();
        await dbReader.close();
      });

      final campA = CampanasRepository(dbA);
      final camp1Id = await campA.createCampana(
        nombre: 'Campaña 1',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final camp2Id = await campA.createCampana(
        nombre: 'Campaña 2 Secreta',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-06-01',
      );
      final prod1 = await campA.createProductor(nombre: 'Productor Uno');
      final prod2 = await campA.createProductor(nombre: 'Productor Dos');
      await campA.createLote(
        campanaId: camp1Id,
        productorId: prod1,
        nombreLote: 'Lote 1',
        hectareasScale2: 1000,
      );
      await campA.createLote(
        campanaId: camp2Id,
        productorId: prod2,
        nombreLote: 'Lote 2',
        hectareasScale2: 1000,
      );

      final scope1 = CloudSyncScope(organizationId: _org1, campaignId: camp1Id);
      final scope2 = CloudSyncScope(organizationId: _org2, campaignId: camp2Id);
      relay.addMember(scope1, _userOpA, CloudSyncRole.operador);
      relay.addMember(scope1, _userReader, CloudSyncRole.productorLectura);
      relay.addMember(scope2, _userOrg2, CloudSyncRole.admin);

      final sync1 = ScopedCloudSyncService(
        dbA,
        relay.gatewayFor(scope: scope1, userId: _userOpA),
        accountId: _userOpA,
      );
      await sync1.ensureExplicitBinding();
      expect((await sync1.sync()).outcome, SyncOutcome.success);

      // Only Campaign 1 and its referenced producer leaked into scope1.
      expect(relay.recordCount(scope1, 'campanas'), 1);
      expect(relay.recordCount(scope1, 'productores'), 1);
      expect(relay.recordCount(scope2, 'campanas'), 0);

      // Grant all scope1 rows to read-only producer.
      relay.grantAllVisibleToReader(scope1, _userReader);
      final syncReader = ScopedCloudSyncService(
        dbReader,
        relay.gatewayFor(scope: scope1, userId: _userReader),
        accountId: _userReader,
      );
      await syncReader.ensureExplicitBinding();
      final pullReport = await syncReader.pull();
      expect(pullReport.outcome, SyncOutcome.success);
      expect(await dbReader.select(dbReader.campanas).get(), hasLength(1));

      // Local edit by read-only producer -> push rejected with forbidden, DB intact.
      await dbReader.customStatement(
        "UPDATE productores SET nombre = 'Intento no autorizado' WHERE id = ?",
        <Object?>[prod1],
      );
      final pushReport = await syncReader.sync();
      expect(pushReport.outcome, SyncOutcome.partialFailure);
      expect(pushReport.errorMessage, contains('rol actual'));
      // Binding stays ACTIVE so read-only user can continue pulling.
      final binding = await syncReader.store.getBinding(
        accountId: _userReader,
        scope: scope1,
      );
      expect(binding?.state, 'ACTIVE');
      expect(await dbReader.select(dbReader.campanas).get(), hasLength(1));
    },
  );
}
