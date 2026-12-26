import 'dart:io';
import 'dart:typed_data';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/presentation/purchase_detail_sheet.dart';
import 'package:agrohoy/features/compras/presentation/purchase_form_sheet.dart';
import 'package:agrohoy/features/exportacion/data/export_data_repository.dart';
import 'package:agrohoy/features/exportacion/data/local_backup_service.dart';
import 'package:agrohoy/features/ocr/domain/scan_extraction.dart';
import 'package:agrohoy/features/ocr/presentation/scan_queue_sheet.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sq;

void main() {
  test(
    'mixed invoice BOB header + USD/BOB lines computes exact totals, FIFO lots, and price history',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final campId = await CampanasRepository(db).createCampana(
        nombre: 'Invierno Mixta',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final catalog = CatalogoRepository(db);
      final prodUsd = await catalog.createProducto(
        nombreCanonico: 'Herbicida USD',
        unidad: 'L',
        categoria: 'HERBICIDA',
      );
      final prodBob = await catalog.createProducto(
        nombreCanonico: 'Coadyuvante BOB',
        unidad: 'L',
        categoria: 'COADYUVANTE',
      );
      final compras = ComprasRepository(db);
      final supplierId = await compras.createSupplier(name: 'Agro Mixta');

      // Header BOB with TC 6.9600:
      // Line 1: 1 L * 13.0000 USD * 6.9600 = 90.4800 Bs/L -> 9048 cents
      // Line 2: 1 L * 75.0000 BOB          = 75.0000 Bs/L -> 7500 cents
      // Total: 16548 cents (Bs 165.48)
      final saved = await compras.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supplierId,
          number: 'NV-MIX-01',
          date: '2026-05-02',
          currency: PurchaseCurrencies.bob,
          exchangeRate: 69600,
          declaredCents: 16548,
          lines: [
            PurchaseLineDraft(
              productId: prodUsd,
              quantity: 10000,
              unitPriceOriginal: 130000,
              currency: PurchaseCurrencies.usd,
            ),
            PurchaseLineDraft(
              productId: prodBob,
              quantity: 10000,
              unitPriceOriginal: 750000,
              currency: PurchaseCurrencies.bob,
            ),
          ],
        ),
      );

      expect(saved.calculatedCents, 16548);
      expect(saved.netCents, 16548);
      expect(saved.hasDiscrepancy, isFalse);

      final note = await (db.select(
        db.notasCompra,
      )..where((t) => t.id.equals(saved.noteId))).getSingle();
      expect(note.moneda, PurchaseCurrencies.bob);
      expect(note.tipoCambio, 69600);

      final items = await compras.getItems(saved.noteId);
      final itemUsd = items.singleWhere((i) => i.productoId == prodUsd);
      final itemBob = items.singleWhere((i) => i.productoId == prodBob);

      expect(itemUsd.moneda, PurchaseCurrencies.usd);
      expect(itemUsd.precioUnitOrig, 130000);
      expect(itemUsd.precioUnitBs, 904800);
      expect(itemUsd.subtotalNetoBs, 9048);

      expect(itemBob.moneda, PurchaseCurrencies.bob);
      expect(itemBob.precioUnitOrig, 750000);
      expect(itemBob.precioUnitBs, 750000);
      expect(itemBob.subtotalNetoBs, 7500);

      final lots = await db.select(db.lotesStock).get();
      final lotUsd = lots.singleWhere((l) => l.productoId == prodUsd);
      final lotBob = lots.singleWhere((l) => l.productoId == prodBob);
      expect(lotUsd.costoUnitBs, 904800);
      expect(lotBob.costoUnitBs, 750000);

      // Price suggestion filters strictly by item.moneda, not note.moneda.
      expect(
        await compras.latestPurchaseUnitPrice(
          campaignId: campId,
          productId: prodUsd,
          currency: PurchaseCurrencies.usd,
        ),
        130000,
      );
      expect(
        await compras.latestPurchaseUnitPrice(
          campaignId: campId,
          productId: prodUsd,
          currency: PurchaseCurrencies.bob,
        ),
        isNull,
      );
      expect(
        await compras.latestPurchaseUnitPrice(
          campaignId: campId,
          productId: prodBob,
          currency: PurchaseCurrencies.bob,
        ),
        750000,
      );
      expect(
        await compras.latestPurchaseUnitPrice(
          campaignId: campId,
          productId: prodBob,
          currency: PurchaseCurrencies.usd,
        ),
        isNull,
      );
    },
  );

  test(
    'migrates v1 -> v10 and v9 -> v10 backfilling nota_compra_items.moneda without breaking views or FKs',
    () async {
      final dir = await Directory.systemTemp.createTemp('agrohoy_p102_mig_');
      addTearDown(() => dir.delete(recursive: true));

      // v1 -> v10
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
        expect(
          (await v1Db.select(v1Db.campanas).getSingle()).nombre,
          'Campaña V1',
        );
      } finally {
        await v1Db.close();
      }

      // v9 -> v10 with legacy BOB and USD notes
      final v9File = File.fromUri(dir.uri.resolve('v9.sqlite'));
      final seed = AppDatabase(NativeDatabase(v9File));
      late String noteBobId;
      late String noteUsdId;
      try {
        final campId = await CampanasRepository(seed).createCampana(
          nombre: 'Campaña V9',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-05-01',
        );
        final supplierId = await ComprasRepository(
          seed,
        ).createSupplier(name: 'Proveedor Legacy');
        final prodId = await CatalogoRepository(seed).createProducto(
          nombreCanonico: 'Glifosato Legacy',
          unidad: 'L',
          categoria: 'HERBICIDA',
        );
        noteBobId = (await ComprasRepository(seed).createPurchase(
          PurchaseDraft(
            campaignId: campId,
            supplierId: supplierId,
            number: 'NV-BOB-9',
            date: '2026-05-02',
            currency: PurchaseCurrencies.bob,
            exchangeRate: 10000,
            declaredCents: 8000,
            lines: [
              PurchaseLineDraft(
                productId: prodId,
                quantity: 10000,
                unitPriceOriginal: 800000,
              ),
            ],
          ),
        )).noteId;
        noteUsdId = (await ComprasRepository(seed).createPurchase(
          PurchaseDraft(
            campaignId: campId,
            supplierId: supplierId,
            number: 'NV-USD-9',
            date: '2026-05-03',
            currency: PurchaseCurrencies.usd,
            exchangeRate: 69600,
            declaredCents: 6960,
            lines: [
              PurchaseLineDraft(
                productId: prodId,
                quantity: 10000,
                unitPriceOriginal: 100000,
              ),
            ],
          ),
        )).noteId;
      } finally {
        await seed.close();
      }

      // Rebuild nota_compra_items strictly matching v9 (no moneda column).
      final raw = sq.sqlite3.open(v9File.path);
      try {
        raw.execute('''
          PRAGMA foreign_keys = OFF;
          CREATE TABLE nota_compra_items_v9 (
            id TEXT NOT NULL PRIMARY KEY,
            sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
            updated_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
            nota_compra_id TEXT NOT NULL REFERENCES notas_compra(id) ON DELETE CASCADE,
            producto_id TEXT NOT NULL REFERENCES productos(id) ON DELETE RESTRICT,
            cantidad_comprada INTEGER NOT NULL CHECK (cantidad_comprada > 0) CHECK (cantidad_comprada BETWEEN -999999999999 AND 999999999999),
            cantidad_devuelta INTEGER NOT NULL DEFAULT 0 CHECK (cantidad_devuelta >= 0) CHECK (cantidad_devuelta BETWEEN -999999999999 AND 999999999999),
            precio_unit_orig INTEGER NOT NULL CHECK (precio_unit_orig >= 0) CHECK (precio_unit_orig BETWEEN -999999999999 AND 999999999999),
            precio_unit_bs INTEGER NOT NULL CHECK (precio_unit_bs >= 0) CHECK (precio_unit_bs BETWEEN -999999999999 AND 999999999999),
            subtotal_neto_bs INTEGER GENERATED ALWAYS AS (
              ((cantidad_comprada - cantidad_devuelta) / 1000000) * precio_unit_bs + (((cantidad_comprada - cantidad_devuelta) % 1000000) * precio_unit_bs + 500000) / 1000000
            ) STORED CHECK (subtotal_neto_bs BETWEEN 0 AND 99999999999999),
            destino TEXT NOT NULL DEFAULT 'CAMPANA_ACTUAL' CHECK (destino IN ('CAMPANA_ACTUAL', 'CAMPANA_FUTURA', 'TERCERO_POR_COBRAR', 'SIEMBRA_INOCULANTE')),
            campana_destino_id TEXT REFERENCES campanas(id) ON DELETE RESTRICT,
            tercero_nombre TEXT CHECK (length(tercero_nombre) <= 120),
            estado_entrega TEXT NOT NULL DEFAULT 'RECIBIDO' CHECK (estado_entrega IN ('RECIBIDO', 'POR_RECOGER', 'DEVUELTO')),
            observaciones TEXT,
            CHECK (cantidad_devuelta <= cantidad_comprada),
            CHECK (
              (destino <> 'TERCERO_POR_COBRAR') OR (tercero_nombre IS NOT NULL AND LENGTH(TRIM(tercero_nombre)) > 0)
            )
          ) STRICT;
          INSERT INTO nota_compra_items_v9 (
            id, sync_status, updated_at, nota_compra_id, producto_id,
            cantidad_comprada, cantidad_devuelta, precio_unit_orig, precio_unit_bs,
            destino, campana_destino_id, tercero_nombre, estado_entrega, observaciones
          )
          SELECT
            id, sync_status, updated_at, nota_compra_id, producto_id,
            cantidad_comprada, cantidad_devuelta, precio_unit_orig, precio_unit_bs,
            destino, campana_destino_id, tercero_nombre, estado_entrega, observaciones
          FROM nota_compra_items;
          DROP VIEW IF EXISTS v_auditoria_notas_compra;
          DROP TABLE nota_compra_items;
          ALTER TABLE nota_compra_items_v9 RENAME TO nota_compra_items;
          CREATE VIEW v_auditoria_notas_compra AS
          SELECT
              nc.id,
              nc.campana_id,
              prov.nombre AS proveedor,
              nc.nro_nota,
              nc.fecha,
              nc.total_declarado_bs,
              COALESCE(SUM(nci.subtotal_neto_bs), 0) - nc.descuento_global_bs AS total_calculado_bs,
              nc.total_declarado_bs - (
                  COALESCE(SUM(
                      (nci.cantidad_comprada / 1000000) * nci.precio_unit_bs +
                      (((nci.cantidad_comprada % 1000000) * nci.precio_unit_bs + 500000) / 1000000)
                  ), 0) - nc.descuento_global_bs
              ) AS diferencia_bs,
              COALESCE(SUM(
                  (nci.cantidad_comprada / 1000000) * nci.precio_unit_bs +
                  (((nci.cantidad_comprada % 1000000) * nci.precio_unit_bs + 500000) / 1000000)
              ), 0) - nc.descuento_global_bs AS total_bruto_calculado_bs,
              COALESCE(SUM(nci.subtotal_neto_bs), 0) - nc.descuento_global_bs AS total_neto_calculado_bs
          FROM notas_compra nc
          JOIN proveedores prov ON prov.id = nc.proveedor_id
          LEFT JOIN nota_compra_items nci ON nci.nota_compra_id = nc.id
          GROUP BY nc.id, nc.campana_id, prov.nombre, nc.nro_nota, nc.fecha, nc.total_declarado_bs, nc.descuento_global_bs;
          PRAGMA user_version = 9;
          PRAGMA foreign_keys = ON;
        ''');
      } finally {
        raw.close();
      }

      final migrated = AppDatabase(NativeDatabase(v9File));
      try {
        final v = await migrated
            .customSelect('PRAGMA user_version')
            .getSingle();
        expect(v.read<int>('user_version'), 12);
        expect(
          await migrated.customSelect('PRAGMA foreign_key_check').get(),
          isEmpty,
        );

        final bobItems = await ComprasRepository(migrated).getItems(noteBobId);
        final usdItems = await ComprasRepository(migrated).getItems(noteUsdId);
        expect(bobItems.single.moneda, PurchaseCurrencies.bob);
        expect(usdItems.single.moneda, PurchaseCurrencies.usd);

        final auditRows = await migrated
            .select(migrated.vAuditoriaNotasCompra)
            .get();
        final physicalRows = await migrated
            .select(migrated.vCuadreFisicoCampana)
            .get();
        expect(auditRows, hasLength(2));
        expect(physicalRows, hasLength(1));
      } finally {
        await migrated.close();
      }
    },
  );

  testWidgets(
    'mixed OCR prefill keeps per-line currencies & prices and displays Tipo de cambio',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());
      try {
        late Campana camp;
        await tester.runAsync(() async {
          final id = await CampanasRepository(db).createCampana(
            nombre: 'OCR Mixta',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          camp = await (db.select(
            db.campanas,
          )..where((t) => t.id.equals(id))).getSingle();
        });

        final extraction = ScanExtraction.fromJson({
          'kind': 'purchase',
          'header': {
            'number': 'OCR-MIX-1',
            'supplier': 'Agro Mix',
            'industry': null,
            'date': '2026-05-04',
            'currency': 'BOB',
            'exchangeRate': '6.96',
            'total': '165.48',
            'paymentDate': null,
            'notes': null,
          },
          'lines': [
            {
              'label': 'Producto USD',
              'quantity': '1',
              'unitPrice': '13',
              'subtotal': '13.00',
              'currency': 'USD',
              'notes': null,
              'guide': null,
              'plate': null,
              'netWeight': null,
              'discountWeight': null,
              'liquidWeight': null,
              'producer': null,
            },
            {
              'label': 'Producto BOB',
              'quantity': '1',
              'unitPrice': '75',
              'subtotal': '75.00',
              'currency': 'BOB',
              'notes': null,
              'guide': null,
              'plate': null,
              'netWeight': null,
              'discountWeight': null,
              'liquidWeight': null,
              'producer': null,
            },
          ],
          'uncertain': <String>[],
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: PurchaseFormSheet(
                  campaign: camp,
                  scanReview: QueuedScanReview(
                    extraction,
                    const <Uint8List>[],
                    (persist) => persist(),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Tipo de cambio *'), findsOneWidget);
        expect(find.text('6.96'), findsOneWidget);
        expect(find.text('Producto USD'), findsOneWidget);
        expect(find.text('Producto BOB'), findsOneWidget);
        expect(find.textContaining('1 und × \$us 13 (Bs 90,48)'), findsOneWidget);
        expect(find.textContaining('1 und × Bs 75'), findsOneWidget);
        expect(find.text('Revisar'), findsNWidgets(2));
        expect(find.textContaining('Calc: Bs 165.48'), findsOneWidget);
        final usdCard = find.text('Producto USD');
        await tester.ensureVisible(usdCard);
        await tester.pumpAndSettle();
        await tester.tap(usdCard);
        await tester.pumpAndSettle();
        expect(find.text('Equivale a Bs 90,48'), findsOneWidget);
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
    'PurchaseFormSheet & PurchaseDetailSheet handle mixed BOB/USD invoice at 360x800',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());
      try {
        late Campana camp;
        late String prod1Name;
        late String prod2Name;
        await tester.runAsync(() async {
          final id = await CampanasRepository(db).createCampana(
            nombre: 'UI Mixta',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          camp = await (db.select(
            db.campanas,
          )..where((t) => t.id.equals(id))).getSingle();
          await ComprasRepository(db).createSupplier(name: 'Proveedor Mixto');
          prod1Name = 'Herbicida Uno';
          prod2Name = 'Coadyuvante Dos';
          await CatalogoRepository(db).createProducto(
            nombreCanonico: prod1Name,
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          await CatalogoRepository(db).createProducto(
            nombreCanonico: prod2Name,
            unidad: 'L',
            categoria: 'COADYUVANTE',
          );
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

        final formScroll = find
            .descendant(
              of: find.byType(PurchaseFormSheet),
              matching: find.byType(Scrollable),
            )
            .first;

        // Starts in BOB: Tipo de cambio is hidden initially.
        expect(find.text('Moneda predeterminada *'), findsOneWidget);
        expect(find.text('Tipo de cambio *'), findsNothing);

        // Add Line 1 (USD): qty 1, price 13 -> Bs 90,48 using Guardar y agregar otro.
        final addItemBtn = find.widgetWithText(FilledButton, 'Agregar ítem');
        await tester.scrollUntilVisible(
          addItemBtn,
          150,
          scrollable: formScroll,
        );
        await tester.tap(addItemBtn);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Buscar producto (nombre o alias) *'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining(prod1Name).last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('\$us'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Tipo de cambio *'),
          '6,96',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cantidad (L) *'),
          '1',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Precio unit. (USD) *'),
          '13',
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Equivale a Bs 90,48'), findsOneWidget);

        await tester.tap(find.text('Guardar y agregar otro'));
        await tester.pumpAndSettle();

        // Add Line 2 (BOB): qty 1, price 75 -> Bs 75,00.
        await tester.tap(find.text('Buscar producto (nombre o alias) *'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining(prod2Name).last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Bs').first);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cantidad (L) *'),
          '1',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Precio unit. (Bs) *'),
          '75',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar'));
        await tester.pumpAndSettle();

        // Sticky summary bar shows exact Bs 165.48.
        expect(find.text('2 ítems · Calc: Bs 165.48'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Verify PurchaseDetailSheet shows mixed currency header and per-item orig.
        late PurchaseNoteSummary summary;
        await tester.runAsync(() async {
          final supplier = await db.select(db.proveedores).getSingle();
          final products = await db.select(db.productos).get();
          final p1 = products.singleWhere((p) => p.nombreCanonico == prod1Name);
          final p2 = products.singleWhere((p) => p.nombreCanonico == prod2Name);
          await ComprasRepository(db).createPurchase(
            PurchaseDraft(
              campaignId: camp.id,
              supplierId: supplier.id,
              number: 'NV-UI-MIX',
              date: '2026-05-05',
              currency: PurchaseCurrencies.bob,
              exchangeRate: 69600,
              declaredCents: 16548,
              lines: [
                PurchaseLineDraft(
                  productId: p1.id,
                  quantity: 10000,
                  unitPriceOriginal: 130000,
                  currency: PurchaseCurrencies.usd,
                ),
                PurchaseLineDraft(
                  productId: p2.id,
                  quantity: 10000,
                  unitPriceOriginal: 750000,
                  currency: PurchaseCurrencies.bob,
                ),
              ],
            ),
          );
          summary = (await ComprasRepository(
            db,
          ).watchPurchaseNotes(camp.id).first).single;
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: PurchaseDetailSheet(initialSummary: summary),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        final detailScroll = find
            .descendant(
              of: find.byType(PurchaseDetailSheet),
              matching: find.byType(Scrollable),
            )
            .first;
        expect(
          find.text('Moneda: Mixta BOB/USD (TC 6.96)'),
          findsOneWidget,
        );
        expect(find.text('Orig: \$ 13.00'), findsOneWidget);
        expect(find.text('P.U.: Bs 90.48'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('P.U.: Bs 75.00'),
          120,
          scrollable: detailScroll,
        );
        expect(find.text('P.U.: Bs 75.00'), findsOneWidget);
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
    'backup v10 validates nota_compra_items.moneda and ExportDataRepository reports per-line currency',
    () async {
      final root = await Directory.systemTemp.createTemp('agrohoy_p102_bk_');
      addTearDown(() => root.delete(recursive: true));
      final dbFile = File('${root.path}/agrohoy.sqlite');
      final db = AppDatabase(NativeDatabase(dbFile));
      final backupService = LocalBackupService(
        supportDirectoryProvider: () async => root,
      );
      try {
        final campId = await CampanasRepository(db).createCampana(
          nombre: 'Export Mixta',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-05-01',
        );
        final prodId = await CampanasRepository(db).createProductor(
          nombre: 'Marco',
        );
        final plotId = await CampanasRepository(db).createLote(
          campanaId: campId,
          productorId: prodId,
          nombreLote: 'Lote 1',
          hectareasScale2: 1000,
        );
        final supplierId = await ComprasRepository(
          db,
        ).createSupplier(name: 'Surtidor');
        final prodUsd = await CatalogoRepository(db).createProducto(
          nombreCanonico: 'Fungicida USD',
          unidad: 'L',
          categoria: 'FUNGICIDA',
        );
        final prodBob = await CatalogoRepository(db).createProducto(
          nombreCanonico: 'Aceite BOB',
          unidad: 'L',
          categoria: 'COADYUVANTE',
        );

        await ComprasRepository(db).createPurchase(
          PurchaseDraft(
            campaignId: campId,
            supplierId: supplierId,
            number: 'NV-EXP-MIX',
            date: '2026-05-02',
            currency: PurchaseCurrencies.bob,
            exchangeRate: 69600,
            declaredCents: 16548,
            lines: [
              PurchaseLineDraft(
                productId: prodUsd,
                quantity: 10000,
                unitPriceOriginal: 130000,
                currency: PurchaseCurrencies.usd,
              ),
              PurchaseLineDraft(
                productId: prodBob,
                quantity: 10000,
                unitPriceOriginal: 750000,
                currency: PurchaseCurrencies.bob,
              ),
            ],
          ),
        );

        await AplicacionesRepository(db).createApplication(
          ApplicationDraft(
            campaignId: campId,
            plotId: plotId,
            stageOrder: 1,
            stageName: 'Herbicida',
            area: 1000,
            date: '2026-05-05',
            items: [
              ApplicationItemDraft(
                productId: prodUsd,
                value: 10000,
              ),
              ApplicationItemDraft(
                productId: prodBob,
                value: 10000,
              ),
            ],
          ),
        );

        final snapshot = await ExportDataRepository(db).loadProducerSnapshot(
          campaignId: campId,
          producerId: prodId,
        );
        final usdLine = snapshot.noteAnnexLines.singleWhere(
          (l) => l.productName == 'Fungicida USD',
        );
        final bobLine = snapshot.noteAnnexLines.singleWhere(
          (l) => l.productName == 'Aceite BOB',
        );
        expect(usdLine.currency, PurchaseCurrencies.usd);
        expect(usdLine.exchangeRateScale4, 69600);
        expect(bobLine.currency, PurchaseCurrencies.bob);
        expect(bobLine.exchangeRateScale4, 10000);

        final exported = await backupService.createBackupZip(db: db);
        final validation = await backupService.validateBackupZip(
          File(exported.zipPath),
        );
        expect(validation.isValid, isTrue);
        expect(validation.schemaVersion, 12);
      } finally {
        await db.close();
      }
    },
  );
}
