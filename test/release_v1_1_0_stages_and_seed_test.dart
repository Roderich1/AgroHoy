import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/database/sync_infrastructure.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/aplicaciones/data/campana_etapas_repository.dart';
import 'package:agrohoy/features/aplicaciones/data/seed_treatment_repository.dart';
import 'package:agrohoy/features/aplicaciones/presentation/aplicaciones_page.dart';
import 'package:agrohoy/features/aplicaciones/presentation/application_form_sheet.dart';
import 'package:agrohoy/features/aplicaciones/presentation/manage_stages_sheet.dart';
import 'package:agrohoy/features/aplicaciones/presentation/seed_treatments_sheet.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/exportacion/data/excel_export_service.dart';
import 'package:agrohoy/features/exportacion/data/export_data_repository.dart';
import 'package:agrohoy/features/exportacion/data/local_backup_service.dart';
import 'package:agrohoy/features/exportacion/data/pdf_export_service.dart';
import 'package:agrohoy/features/sincronizacion/data/scoped_cloud_sync_service.dart';
import 'package:agrohoy/features/sincronizacion/domain/cloud_sync_gateway.dart';
import 'package:agrohoy/features/sincronizacion/domain/sync_models.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide Table;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import 'helpers/in_memory_cloud_sync_relay.dart';

const _org1 = '10000000-0000-4000-8000-000000000001';
const _userOpA = '30000000-0000-4000-8000-000000000001';
const _userOpB = '30000000-0000-4000-8000-000000000002';

class _EmptyV1Database extends GeneratedDatabase {
  _EmptyV1Database(super.executor);

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await customStatement('''
        CREATE TABLE campanas (
          id TEXT NOT NULL PRIMARY KEY,
          sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
          updated_at INTEGER NOT NULL DEFAULT 0,
          nombre TEXT NOT NULL UNIQUE,
          estado TEXT NOT NULL DEFAULT 'ACTIVA' CHECK (estado IN ('PLANIFICADA', 'ACTIVA', 'CERRADA')),
          fecha_inicio TEXT NOT NULL,
          fecha_fin TEXT,
          created_at INTEGER NOT NULL DEFAULT 0
        ) STRICT;
        CREATE TABLE productores (
          id TEXT NOT NULL PRIMARY KEY,
          sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
          updated_at INTEGER NOT NULL DEFAULT 0,
          nombre TEXT NOT NULL,
          telefono TEXT,
          activo INTEGER NOT NULL DEFAULT 1,
          created_at INTEGER NOT NULL DEFAULT 0
        ) STRICT;
        CREATE TABLE campana_lotes (
          id TEXT NOT NULL PRIMARY KEY,
          sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
          updated_at INTEGER NOT NULL DEFAULT 0,
          campana_id TEXT NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
          productor_id TEXT NOT NULL REFERENCES productores(id) ON DELETE RESTRICT,
          nombre_lote TEXT NOT NULL DEFAULT 'Principal',
          hectareas INTEGER NOT NULL CHECK (hectareas > 0),
          created_at INTEGER NOT NULL DEFAULT 0,
          UNIQUE (campana_id, productor_id, nombre_lote)
        ) STRICT;
        CREATE TABLE proveedores (
          id TEXT NOT NULL PRIMARY KEY,
          sync_status TEXT NOT NULL DEFAULT 'PENDING',
          updated_at INTEGER NOT NULL DEFAULT 0,
          nombre TEXT NOT NULL UNIQUE,
          telefono TEXT,
          created_at INTEGER NOT NULL DEFAULT 0
        ) STRICT;
        CREATE TABLE productos (
          id TEXT NOT NULL PRIMARY KEY,
          sync_status TEXT NOT NULL DEFAULT 'PENDING',
          updated_at INTEGER NOT NULL DEFAULT 0,
          nombre_canonico TEXT NOT NULL UNIQUE,
          unidad TEXT NOT NULL CHECK (unidad IN ('L', 'kg', 'und', 'g', 'ml')),
          categoria TEXT NOT NULL,
          activo INTEGER NOT NULL DEFAULT 1,
          created_at INTEGER NOT NULL DEFAULT 0
        ) STRICT;
        CREATE TABLE producto_alias (
          id TEXT NOT NULL PRIMARY KEY,
          sync_status TEXT NOT NULL DEFAULT 'PENDING',
          updated_at INTEGER NOT NULL DEFAULT 0,
          producto_id TEXT NOT NULL REFERENCES productos(id) ON DELETE CASCADE,
          alias TEXT NOT NULL UNIQUE
        ) STRICT;
        CREATE TABLE notas_compra (
          id TEXT NOT NULL PRIMARY KEY,
          sync_status TEXT NOT NULL DEFAULT 'PENDING',
          updated_at INTEGER NOT NULL DEFAULT 0,
          campana_id TEXT NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
          proveedor_id TEXT NOT NULL REFERENCES proveedores(id) ON DELETE RESTRICT,
          nro_nota TEXT NOT NULL,
          fecha TEXT NOT NULL,
          moneda TEXT NOT NULL DEFAULT 'BOB',
          tipo_cambio INTEGER NOT NULL DEFAULT 10000,
          total_declarado_bs INTEGER NOT NULL DEFAULT 0,
          descuento_global_bs INTEGER NOT NULL DEFAULT 0,
          foto_url TEXT,
          observaciones TEXT,
          created_at INTEGER NOT NULL DEFAULT 0,
          UNIQUE (proveedor_id, nro_nota)
        ) STRICT;
        CREATE TABLE nota_compra_items (
          id TEXT NOT NULL PRIMARY KEY,
          sync_status TEXT NOT NULL DEFAULT 'PENDING',
          updated_at INTEGER NOT NULL DEFAULT 0,
          nota_compra_id TEXT NOT NULL REFERENCES notas_compra(id) ON DELETE CASCADE,
          producto_id TEXT NOT NULL REFERENCES productos(id) ON DELETE RESTRICT,
          cantidad_comprada INTEGER NOT NULL,
          cantidad_devuelta INTEGER NOT NULL DEFAULT 0,
          precio_unit_orig INTEGER NOT NULL,
          precio_unit_bs INTEGER NOT NULL,
          subtotal_neto_bs INTEGER GENERATED ALWAYS AS (cantidad_comprada * precio_unit_bs) STORED,
          destino TEXT NOT NULL DEFAULT 'CAMPANA_ACTUAL',
          campana_destino_id TEXT REFERENCES campanas(id),
          tercero_nombre TEXT,
          estado_entrega TEXT NOT NULL DEFAULT 'RECIBIDO',
          observaciones TEXT
        ) STRICT;
        CREATE TABLE lotes_stock (
          id TEXT NOT NULL PRIMARY KEY,
          sync_status TEXT NOT NULL DEFAULT 'PENDING',
          updated_at INTEGER NOT NULL DEFAULT 0,
          campana_id TEXT NOT NULL REFERENCES campanas(id),
          producto_id TEXT NOT NULL REFERENCES productos(id),
          nota_compra_item_id TEXT REFERENCES nota_compra_items(id),
          es_prepagado INTEGER NOT NULL DEFAULT 0,
          propietario_productor_id TEXT REFERENCES productores(id),
          cantidad_inicial INTEGER NOT NULL,
          cantidad_disponible INTEGER NOT NULL,
          costo_unit_bs INTEGER NOT NULL,
          fecha_ingreso TEXT NOT NULL,
          observaciones TEXT,
          created_at INTEGER NOT NULL DEFAULT 0
        ) STRICT;
        CREATE TABLE aplicaciones (
          id TEXT NOT NULL PRIMARY KEY,
          sync_status TEXT NOT NULL DEFAULT 'PENDING',
          updated_at INTEGER NOT NULL DEFAULT 0,
          campana_id TEXT NOT NULL REFERENCES campanas(id),
          campana_lote_id TEXT NOT NULL REFERENCES campana_lotes(id),
          orden_etapa INTEGER NOT NULL,
          nombre_etapa TEXT NOT NULL,
          hectareas_aplicadas INTEGER NOT NULL,
          fecha_aplicacion TEXT NOT NULL,
          observaciones TEXT,
          created_at INTEGER NOT NULL DEFAULT 0
        ) STRICT;
        CREATE TABLE aplicacion_items (
          id TEXT NOT NULL PRIMARY KEY,
          sync_status TEXT NOT NULL DEFAULT 'PENDING',
          updated_at INTEGER NOT NULL DEFAULT 0,
          aplicacion_id TEXT NOT NULL REFERENCES aplicaciones(id) ON DELETE CASCADE,
          producto_id TEXT NOT NULL REFERENCES productos(id),
          modo_calculo TEXT NOT NULL DEFAULT 'DOSIS_HA',
          dosis_ha INTEGER,
          cantidad_aplicada INTEGER NOT NULL,
          observaciones TEXT
        ) STRICT;
        CREATE TABLE aplicacion_item_consumos (
          id TEXT NOT NULL PRIMARY KEY,
          sync_status TEXT NOT NULL DEFAULT 'PENDING',
          updated_at INTEGER NOT NULL DEFAULT 0,
          aplicacion_item_id TEXT NOT NULL REFERENCES aplicacion_items(id) ON DELETE CASCADE,
          lote_stock_id TEXT NOT NULL REFERENCES lotes_stock(id),
          cantidad_consumida INTEGER NOT NULL,
          costo_unit_bs INTEGER NOT NULL,
          es_prepagado INTEGER NOT NULL DEFAULT 0,
          costo_bruto_bs INTEGER GENERATED ALWAYS AS (cantidad_consumida * costo_unit_bs) STORED,
          costo_neto_cobrar_bs INTEGER GENERATED ALWAYS AS (0) STORED,
          created_at INTEGER NOT NULL DEFAULT 0
        ) STRICT;
        CREATE TABLE movimientos_kardex (
          id TEXT NOT NULL PRIMARY KEY,
          sync_status TEXT NOT NULL DEFAULT 'PENDING',
          updated_at INTEGER NOT NULL DEFAULT 0,
          campana_id TEXT NOT NULL REFERENCES campanas(id),
          producto_id TEXT NOT NULL REFERENCES productos(id),
          lote_stock_id TEXT REFERENCES lotes_stock(id),
          tipo TEXT NOT NULL,
          cantidad_signed INTEGER NOT NULL,
          costo_unit_bs INTEGER NOT NULL DEFAULT 0,
          referencia_tabla TEXT,
          referencia_id TEXT,
          fecha_movimiento INTEGER NOT NULL DEFAULT 0,
          observaciones TEXT
        ) STRICT;
        CREATE TABLE conteos_fisicos (
          id TEXT NOT NULL PRIMARY KEY,
          sync_status TEXT NOT NULL DEFAULT 'PENDING',
          updated_at INTEGER NOT NULL DEFAULT 0,
          campana_id TEXT NOT NULL REFERENCES campanas(id),
          producto_id TEXT NOT NULL REFERENCES productos(id),
          fecha_conteo TEXT NOT NULL,
          cantidad_teorica INTEGER NOT NULL,
          cantidad_fisica INTEGER NOT NULL,
          desvio INTEGER GENERATED ALWAYS AS (cantidad_fisica - cantidad_teorica) STORED,
          valor_unit_ref_bs INTEGER NOT NULL DEFAULT 0,
          traspasado_campana_id TEXT REFERENCES campanas(id),
          observaciones TEXT,
          created_at INTEGER NOT NULL DEFAULT 0
        ) STRICT;
        CREATE VIEW v_liquidacion_productor AS SELECT 1 AS id;
        CREATE VIEW v_cuadre_fisico_campana AS SELECT 1 AS id;
        CREATE VIEW v_auditoria_notas_compra AS SELECT 1 AS id;
        PRAGMA user_version = 1;
      ''');
    },
  );
}

void main() {
  test('1. migrations v1->v12 and v11->v12 preserve seed items, backfill stages, and pass FK check', () async {
    final tempDir = Directory.systemTemp.createTempSync('agrohoy_v12_mig_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    // v1 -> v12
    final v1File = File('${tempDir.path}/v1.sqlite');
    final v1Db = _EmptyV1Database(NativeDatabase(v1File));
    await v1Db.customSelect('SELECT 1').get();
    await v1Db.customStatement(
      "INSERT INTO campanas (id, nombre, estado, fecha_inicio) VALUES ('c-v1', 'Invierno V1', 'ACTIVA', '2026-05-01')",
    );
    await v1Db.close();

    final upgradedV1 = AppDatabase(NativeDatabase(v1File));
    try {
      final ver = await upgradedV1.customSelect('PRAGMA user_version').getSingle();
      expect(ver.read<int>('user_version'), 12);
      final stages = await CampanaEtapasRepository(upgradedV1).listStages('c-v1');
      expect(stages.map((s) => s.nombre).toList(), [
        'Siembra / Inoc.',
        'Herbicida',
        '1.º Fung.',
        '2.º Fung.',
        '3.º Fung.',
        'Secante',
      ]);
      expect(stages.first.esSiembra, 1);
      expect(await upgradedV1.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
    } finally {
      await upgradedV1.close();
    }

    // v11 -> v12 with existing DOSIS_TN_SEMILLA item + custom foliar stage
    final v11File = File('${tempDir.path}/v11.sqlite');
    final seedDb = AppDatabase(NativeDatabase(v11File));
    final campId = await CampanasRepository(seedDb).createCampana(
      nombre: 'Invierno V11',
      estado: CampanaEstados.activa,
      fechaInicio: '2026-05-01',
    );
    final prodId = await CampanasRepository(seedDb).createProductor(nombre: 'Ana');
    final plotId = await CampanasRepository(seedDb).createLote(
      campanaId: campId,
      productorId: prodId,
      nombreLote: 'Norte',
      hectareasScale2: 1000,
    );
    final itemProdId = await CatalogoRepository(seedDb).createProducto(
      nombreCanonico: 'Bellator',
      unidad: 'L',
      categoria: 'INOCULANTE',
    );
    final compras = ComprasRepository(seedDb);
    final supId = await compras.createSupplier(name: 'Agro');
    await compras.createPurchase(
      PurchaseDraft(
        campaignId: campId,
        supplierId: supId,
        number: 'NV-1',
        date: '2026-05-02',
        declaredCents: 100000,
        lines: [
          PurchaseLineDraft(
            productId: itemProdId,
            quantity: 100000, // 10 L
            unitPriceOriginal: 1000000, // 100 Bs/L
            destination: PurchaseDestinations.siembraInoculante,
          ),
        ],
      ),
    );
    await AplicacionesRepository(seedDb).createApplication(
      ApplicationDraft(
        campaignId: campId,
        plotId: plotId,
        stageOrder: 9,
        stageName: 'Control Chinche',
        area: 1000,
        date: '2026-05-05',
        items: [
          ApplicationItemDraft(
            productId: itemProdId,
            mode: ApplicationCalculationModes.cantidadFija,
            value: 10000,
          ),
        ],
      ),
    );
    await SeedTreatmentRepository(seedDb).createTreatment(
      SeedTreatmentDraft(
        campaignId: campId,
        plotId: plotId,
        date: '2026-05-03',
        bagCount: 20,
        bagWeightKg: 500000, // 50 kg = 1 TN
        lines: [
          SeedTreatmentLineDraft(
            productId: itemProdId,
            dosePerTonneScale6: 2000000, // 2 L/TN
          ),
        ],
      ),
    );
    await seedDb.close();

    // Downgrade file cleanly to strict v11 schema for siembra_tratamiento_items & drop campana_etapas
    final raw = sqlite.sqlite3.open(v11File.path);
    raw.execute('PRAGMA foreign_keys = OFF;');
    raw.execute('DROP TABLE IF EXISTS campana_etapas;');
    raw.execute('''
      CREATE TABLE siembra_tratamiento_items_v11 (
        id TEXT NOT NULL PRIMARY KEY,
        sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
        updated_at INTEGER NOT NULL DEFAULT 0,
        siembra_tratamiento_id TEXT NOT NULL REFERENCES siembra_tratamientos(id) ON DELETE CASCADE,
        aplicacion_item_id TEXT NOT NULL UNIQUE REFERENCES aplicacion_items(id) ON DELETE CASCADE,
        modo_calculo TEXT NOT NULL DEFAULT 'DOSIS_TN_SEMILLA' CHECK (modo_calculo IN ('DOSIS_TN_SEMILLA')),
        dosis_tn_semilla INTEGER NOT NULL CHECK (dosis_tn_semilla > 0),
        created_at INTEGER NOT NULL DEFAULT 0
      ) STRICT;
      INSERT INTO siembra_tratamiento_items_v11
        SELECT id, sync_status, updated_at, siembra_tratamiento_id, aplicacion_item_id, modo_calculo, dosis_tn_semilla, created_at
        FROM siembra_tratamiento_items;
      DROP TABLE siembra_tratamiento_items;
      ALTER TABLE siembra_tratamiento_items_v11 RENAME TO siembra_tratamiento_items;
      PRAGMA user_version = 11;
    ''');
    raw.close();

    final upgradedV11 = AppDatabase(NativeDatabase(v11File));
    try {
      final ver = await upgradedV11.customSelect('PRAGMA user_version').getSingle();
      expect(ver.read<int>('user_version'), 12);
      final stages = await CampanaEtapasRepository(upgradedV11).listStages(campId);
      expect(stages.map((s) => s.nombre).toList(), [
        'Siembra / Inoc.',
        'Herbicida',
        '1.º Fung.',
        '2.º Fung.',
        '3.º Fung.',
        'Secante',
        'Control Chinche',
      ]);
      final seedItems = await upgradedV11.select(upgradedV11.siembraTratamientoItems).get();
      expect(seedItems, hasLength(1));
      expect(seedItems.single.modoCalculo, SeedTreatmentCalculationModes.dosisTnSemilla);
      expect(seedItems.single.dosisTnSemilla, 2000000);
      expect(await upgradedV11.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
    } finally {
      await upgradedV11.close();
    }
  });

  test('2. mixed DOSIS_TN_SEMILLA + CANTIDAD_FIJA seed treatment with manual lots, Excel/PDF export, and reversal', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final campRepo = CampanasRepository(db);
    final campId = await campRepo.createCampana(
      nombre: 'Invierno Mix',
      estado: CampanaEstados.activa,
      fechaInicio: '2026-05-01',
    );
    final prodId = await campRepo.createProductor(nombre: 'Carlos');
    final plotId = await campRepo.createLote(
      campanaId: campId,
      productorId: prodId,
      nombreLote: 'Lote Sur',
      hectareasScale2: 2000,
    );
    final cat = CatalogoRepository(db);
    final bellatorId = await cat.createProducto(
      nombreCanonico: 'Bellator',
      unidad: 'L',
      categoria: 'INOCULANTE',
    );
    final germiId = await cat.createProducto(
      nombreCanonico: 'Germi-100',
      unidad: 'L',
      categoria: 'INOCULANTE',
    );

    final compras = ComprasRepository(db);
    final supId = await compras.createSupplier(name: 'Proveedor Semilla');
    await compras.createPurchase(
      PurchaseDraft(
        campaignId: campId,
        supplierId: supId,
        number: 'NV-100',
        date: '2026-05-02',
        declaredCents: 150000,
        lines: [
          PurchaseLineDraft(
            productId: bellatorId,
            quantity: 100000, // 10 L @ 100 Bs
            unitPriceOriginal: 1000000,
            destination: PurchaseDestinations.siembraInoculante,
          ),
          PurchaseLineDraft(
            productId: germiId,
            quantity: 100000, // 10 L @ 50 Bs
            unitPriceOriginal: 500000,
            destination: PurchaseDestinations.siembraInoculante,
          ),
        ],
      ),
    );
    final n2Result = await compras.createPurchase(
      PurchaseDraft(
        campaignId: campId,
        supplierId: supId,
        number: 'NV-200',
        date: '2026-05-03',
        declaredCents: 40000,
        lines: [
          PurchaseLineDraft(
            productId: germiId,
            quantity: 100000, // 10 L @ 40 Bs
            unitPriceOriginal: 400000,
            destination: PurchaseDestinations.siembraInoculante,
          ),
        ],
      ),
    );
    final n2Item = (await (db.select(db.notaCompraItems)
          ..where((t) => t.notaCompraId.equals(n2Result.noteId)))
        .getSingle());
    final germiLot2 = await (db.select(db.lotesStock)
          ..where((t) => t.notaCompraItemId.equals(n2Item.id)))
        .getSingle();

    final seedRepo = SeedTreatmentRepository(db);
    final treatmentId = await seedRepo.createTreatment(
      SeedTreatmentDraft(
        campaignId: campId,
        plotId: plotId,
        date: '2026-05-04',
        bagCount: 40,
        bagWeightKg: 500000, // 2.0 TN
        lines: [
          SeedTreatmentLineDraft(
            productId: bellatorId,
            mode: SeedTreatmentCalculationModes.dosisTnSemilla,
            dosePerTonneScale6: 1500000, // 1.5 L/TN -> 3 L @ 100 = 300 Bs
          ),
          SeedTreatmentLineDraft(
            productId: germiId,
            mode: SeedTreatmentCalculationModes.cantidadFija,
            quantityScale4: 50000, // 5 L manual from NV-200 @ 40 = 200 Bs
            manualAllocations: [
              ManualLotAllocation(lotId: germiLot2.id, quantityScale4: 50000),
            ],
          ),
        ],
      ),
    );

    final detail = await seedRepo.watchDetail(treatmentId).first;
    expect(detail, isNotNull);
    final fixedItem = detail!.items.singleWhere(
      (i) => i.mode == SeedTreatmentCalculationModes.cantidadFija,
    );
    expect(fixedItem.dosePerTonneScale6, isNull);
    expect(fixedItem.quantityScale4, 50000);
    expect(fixedItem.netCents, 20000);

    // Export Excel & PDF must handle null dosis_tn_semilla cleanly
    final snapshot = await ExportDataRepository(db).loadProducerSnapshot(
      campaignId: campId,
      producerId: prodId,
      generatedDateIso: '2026-05-10',
    );
    expect(
      snapshot.inoculantLines.any(
        (l) => (l.seedBasisLabel ?? '').contains('Cantidad fija'),
      ),
      isTrue,
    );
    final excelBytes = ExcelExportService().buildProducerWorkbookBytes(snapshot);
    expect(excelBytes.isNotEmpty, isTrue);
    final pdfBytes = await PdfExportService().buildProducerSettlementPdfBytes(snapshot);
    expect(pdfBytes.isNotEmpty, isTrue);

    // Reversal restores NV-200 lot cleanly
    await seedRepo.reverseItem(fixedItem.applicationItemId);
    final germiLot2After = await (db.select(db.lotesStock)
          ..where((t) => t.id.equals(germiLot2.id)))
        .getSingle();
    expect(germiLot2After.cantidadDisponible, 100000);
  });

  test('3. CampanaEtapasRepository CRUD, atomic propagation to aplicaciones, delete guards, and recompact', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final campRepo = CampanasRepository(db);
    final campId = await campRepo.createCampana(
      nombre: 'Verano Etapas',
      estado: CampanaEstados.activa,
      fechaInicio: '2026-10-01',
    );
    final stagesRepo = CampanaEtapasRepository(db);

    // Idempotent ensureDefaultStages
    await stagesRepo.ensureDefaultStages(campId);
    final initial = await stagesRepo.listStages(campId);
    expect(initial, hasLength(6));

    final prodId = await campRepo.createProductor(nombre: 'Elena');
    final plotId = await campRepo.createLote(
      campanaId: campId,
      productorId: prodId,
      nombreLote: 'Este',
      hectareasScale2: 1000,
    );
    final herbProdId = await CatalogoRepository(db).createProducto(
      nombreCanonico: 'Glifosato',
      unidad: 'L',
      categoria: 'HERBICIDA',
    );
    final compras = ComprasRepository(db);
    final supId = await compras.createSupplier(name: 'Sup');
    await compras.createPurchase(
      PurchaseDraft(
        campaignId: campId,
        supplierId: supId,
        number: 'NV-E1',
        date: '2026-10-02',
        declaredCents: 100000,
        lines: [
          PurchaseLineDraft(
            productId: herbProdId,
            quantity: 100000,
            unitPriceOriginal: 1000000,
          ),
        ],
      ),
    );
    final herbStage = initial.singleWhere((s) => s.nombre == 'Herbicida');
    final appId = await AplicacionesRepository(db).createApplication(
      ApplicationDraft(
        campaignId: campId,
        plotId: plotId,
        stageOrder: herbStage.orden,
        stageName: herbStage.nombre,
        area: 1000,
        date: '2026-10-03',
        items: [
          ApplicationItemDraft(
            productId: herbProdId,
            mode: ApplicationCalculationModes.cantidadFija,
            value: 10000,
          ),
        ],
      ),
    );

    // Create + rename + reorder
    final extraId = await stagesRepo.createStage(
      campaignId: campId,
      name: '4.º Fung.',
    );
    await stagesRepo.renameStage(
      stageId: herbStage.id,
      newName: 'Herbicida Pre-emergente',
    );
    var appRow = await (db.select(db.aplicaciones)
          ..where((t) => t.id.equals(appId)))
        .getSingle();
    expect(appRow.nombreEtapa, 'Herbicida Pre-emergente');

    final beforeReorder = await stagesRepo.listStages(campId);
    final reorderedIds = beforeReorder.map((s) => s.id).toList();
    // Move Herbicida Pre-emergente from index 1 to index 0
    final moved = reorderedIds.removeAt(1);
    reorderedIds.insert(0, moved);
    await stagesRepo.reorderStages(
      campaignId: campId,
      orderedStageIds: reorderedIds,
    );
    appRow = await (db.select(db.aplicaciones)
          ..where((t) => t.id.equals(appId)))
        .getSingle();
    expect(appRow.ordenEtapa, 1);

    // Guards on delete
    final seedStage = beforeReorder.singleWhere((s) => s.esSiembra == 1);
    await expectLater(
      () => stagesRepo.deleteStage(seedStage.id),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      () => stagesRepo.deleteStage(herbStage.id),
      throwsA(isA<StateError>()),
    );

    // Delete empty extra stage and check compact 1..6
    await stagesRepo.deleteStage(extraId);
    final finalStages = await stagesRepo.listStages(campId);
    expect(finalStages.map((s) => s.orden).toList(), [1, 2, 3, 4, 5, 6]);
  });

  testWidgets('4. 360x800 widget flow: CropStageBoard -> ManageStagesSheet -> clean ApplicationFormSheet dropdown', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    final db = AppDatabase(NativeDatabase.memory());

    try {
      await tester.runAsync(() async {
        final campRepo = CampanasRepository(db);
        final campId = await campRepo.createCampana(
          nombre: 'Invierno UI',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-05-01',
        );
        final prodId = await campRepo.createProductor(nombre: 'Ana');
        await campRepo.createLote(
          campanaId: campId,
          productorId: prodId,
          nombreLote: 'Norte',
          hectareasScale2: 1500,
        );
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDatabaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const AplicacionesPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Etapas'), findsOneWidget);
      await tester.tap(find.text('Etapas'));
      await tester.pumpAndSettle();
      expect(find.byType(ManageStagesSheet), findsOneWidget);

      // Create stage
      await tester.tap(find.text('Nueva etapa'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Nombre de etapa *'),
        'Insecticida Extra',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Crear'));
      await tester.pumpAndSettle();
      final stageListScroll = find
          .descendant(
            of: find.byType(ManageStagesSheet),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('7. Insecticida Extra'),
        150,
        scrollable: stageListScroll,
      );
      await tester.pumpAndSettle();
      expect(find.text('7. Insecticida Extra'), findsOneWidget);

      // Move up then delete
      await tester.tap(find.byTooltip('Subir Insecticida Extra'));
      await tester.pumpAndSettle();
      expect(find.text('6. Insecticida Extra'), findsOneWidget);

      await tester.tap(find.byTooltip('Eliminar Insecticida Extra'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Eliminar'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Insecticida Extra'), findsNothing);

      // Close manage stages sheet and open ApplicationFormSheet
      await tester.tap(find.byTooltip('Cerrar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nueva aplicación'));
      await tester.pumpAndSettle();
      expect(find.byType(ApplicationFormSheet), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Orden *'), findsNothing);
      expect(find.widgetWithText(TextFormField, 'Nombre de etapa *'), findsNothing);
      expect(
        find.widgetWithText(DropdownButtonFormField<String>, 'Etapa *'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
      tester.view.reset();
    }
  });

  testWidgets('5. 360x800 widget flow: SeedTreatmentForm toggles Cantidad fija with helper and saves', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    final db = AppDatabase(NativeDatabase.memory());
    late String campId;

    try {
      await tester.runAsync(() async {
        final campRepo = CampanasRepository(db);
        campId = await campRepo.createCampana(
          nombre: 'Invierno Semilla UI',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-05-01',
        );
        final prodId = await campRepo.createProductor(nombre: 'Beto');
        await campRepo.createLote(
          campanaId: campId,
          productorId: prodId,
          nombreLote: 'Sur',
          hectareasScale2: 1000,
        );
        final inocId = await CatalogoRepository(db).createProducto(
          nombreCanonico: 'Germispray',
          unidad: 'L',
          categoria: 'INOCULANTE',
        );
        final compras = ComprasRepository(db);
        final supId = await compras.createSupplier(name: 'Sup Semilla');
        await compras.createPurchase(
          PurchaseDraft(
            campaignId: campId,
            supplierId: supId,
            number: 'NV-S1',
            date: '2026-05-02',
            declaredCents: 100000,
            lines: [
              PurchaseLineDraft(
                productId: inocId,
                quantity: 100000,
                unitPriceOriginal: 1000000,
                destination: PurchaseDestinations.siembraInoculante,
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
            home: Scaffold(body: SeedTreatmentsSheet(campaignId: campId)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Nuevo tratamiento').first);
      await tester.pumpAndSettle();
      expect(find.byType(SeedTreatmentFormSheet), findsOneWidget);

      await tester.tap(
        find.widgetWithText(DropdownButtonFormField<String>, 'Productor / Lote *'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Beto — Sur').last);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Bolsas de semilla *'),
        '40',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Peso por bolsa (kg) *'),
        '50',
      );
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();

      final addItemBtn = find.widgetWithText(FilledButton, 'Agregar insumo');
      await tester.ensureVisible(addItemBtn);
      await tester.pumpAndSettle();
      await tester.tap(addItemBtn);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Buscar producto del catálogo *'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Germispray (L)').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cantidad fija'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Cantidad (L) *'),
        '4',
      );
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(find.textContaining('Equivalente aprox.: 2 L/tn'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
      await tester.pumpAndSettle();

      expect(find.byType(SeedTreatmentFormSheet), findsNothing);
      await tester.tap(find.text('Beto • Sur'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Modo: Cantidad fija · 4 L'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
      tester.view.reset();
    }
  });

  test('6. backup v12 and ScopedCloudSyncService replicate campana_etapas and CANTIDAD_FIJA seed items', () async {
    final relay = InMemoryCloudSyncRelay();
    final dbA = AppDatabase(NativeDatabase.memory());
    final dbB = AppDatabase(NativeDatabase.memory());
    final dirA = Directory.systemTemp.createTempSync('agrohoy_v12_a_');
    final dirB = Directory.systemTemp.createTempSync('agrohoy_v12_b_');
    addTearDown(() async {
      await dbA.close();
      await dbB.close();
      if (dirA.existsSync()) dirA.deleteSync(recursive: true);
      if (dirB.existsSync()) dirB.deleteSync(recursive: true);
    });

    final campRepo = CampanasRepository(dbA);
    final campId = await campRepo.createCampana(
      nombre: 'Sync V12',
      estado: CampanaEstados.activa,
      fechaInicio: '2026-05-01',
    );
    await CampanaEtapasRepository(dbA).createStage(
      campaignId: campId,
      name: 'Pre-siembra',
    );
    final prodId = await campRepo.createProductor(nombre: 'Ana');
    final plotId = await campRepo.createLote(
      campanaId: campId,
      productorId: prodId,
      nombreLote: 'Uno',
      hectareasScale2: 1000,
    );
    final inocId = await CatalogoRepository(dbA).createProducto(
      nombreCanonico: 'Bellator',
      unidad: 'L',
      categoria: 'INOCULANTE',
    );
    final compras = ComprasRepository(dbA);
    final supId = await compras.createSupplier(name: 'Sup');
    await compras.createPurchase(
      PurchaseDraft(
        campaignId: campId,
        supplierId: supId,
        number: 'NV-Sync',
        date: '2026-05-02',
        declaredCents: 100000,
        lines: [
          PurchaseLineDraft(
            productId: inocId,
            quantity: 100000,
            unitPriceOriginal: 1000000,
            destination: PurchaseDestinations.siembraInoculante,
          ),
        ],
      ),
    );
    await SeedTreatmentRepository(dbA).createTreatment(
      SeedTreatmentDraft(
        campaignId: campId,
        plotId: plotId,
        date: '2026-05-03',
        bagCount: 20,
        bagWeightKg: 500000,
        lines: [
          SeedTreatmentLineDraft(
            productId: inocId,
            mode: SeedTreatmentCalculationModes.cantidadFija,
            quantityScale4: 30000, // 3 L fixed
          ),
        ],
      ),
    );

    expect(SyncInfrastructure.syncedTables, hasLength(27));
    expect(SyncInfrastructure.syncedTables, contains('campana_etapas'));

    // Backup v12 validation
    final backupA = LocalBackupService(supportDirectoryProvider: () async => dirA);
    final zipResult = await backupA.createBackupZip(
      db: dbA,
      nowUtc: DateTime.utc(2026, 5, 10, 12, 0),
    );
    final validation = await backupA.validateBackupZip(File(zipResult.zipPath));
    expect(validation.isValid, isTrue);
    expect(validation.schemaVersion, 12);

    // Sync A -> B
    final scope = CloudSyncScope(organizationId: _org1, campaignId: campId);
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
    await syncA.ensureExplicitBinding();
    await syncB.ensureExplicitBinding();

    final pushReport = await syncA.sync();
    expect(pushReport.outcome, SyncOutcome.success);
    final pullReport = await syncB.pull();
    expect(pullReport.outcome, SyncOutcome.success);

    final stagesB = await CampanaEtapasRepository(dbB).listStages(campId);
    expect(stagesB.map((s) => s.nombre).toList(), contains('Pre-siembra'));
    expect(stagesB, hasLength(7));

    final seedItemsB = await dbB.select(dbB.siembraTratamientoItems).get();
    expect(seedItemsB, hasLength(1));
    expect(seedItemsB.single.modoCalculo, SeedTreatmentCalculationModes.cantidadFija);
    expect(seedItemsB.single.dosisTnSemilla, isNull);
  });
}
