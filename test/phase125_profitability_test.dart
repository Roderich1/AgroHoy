import 'dart:convert';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/utils/scaled_decimal.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/costos_operativos/data/operating_costs_repository.dart';
import 'package:agrohoy/features/costos_operativos/domain/operating_cost_models.dart';
import 'package:agrohoy/features/exportacion/data/integral_report_builder.dart';
import 'package:agrohoy/features/exportacion/data/integral_report_export_service.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/features/ventas/data/ventas_repository.dart';
import 'package:drift/native.dart';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pdf_text_extraction.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('technical margin, cash result and payable stay distinct in exports', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final setup = await _seed(db);
    final cash = CashLedgerRepository(db);
    final costs = OperatingCostsRepository(db);
    final sales = VentasRepository(db);
    final product = await CatalogoRepository(db).createProducto(
      nombreCanonico: 'Herbicida',
      unidad: 'L',
      categoria: 'HERBICIDA',
    );
    await InventarioRepository(db).createInitialBalance(
      campaignId: setup.campaign,
      productId: product,
      quantity: 10000,
      unitCost: 400000,
      date: '2026-05-01',
      ownerProducerId: setup.ana,
    );
    await AplicacionesRepository(db).createApplication(
      ApplicationDraft(
        campaignId: setup.campaign,
        plotId: setup.plot,
        stageOrder: 1,
        stageName: 'Herbicida',
        area: 100,
        date: '2026-05-05',
        items: [ApplicationItemDraft(productId: product, value: 10000)],
      ),
    );
    await costs.save(
      OperatingCostDraft(
        campaignId: setup.campaign,
        date: '2026-05-06',
        kind: OperatingCostKind.machinery,
        detail: 'Tractor',
        quantityScale4: 10000,
        unitPriceScale4: 250100,
        allocationBasis: OperatingAllocationBasis.direct,
        producerIds: {setup.ana},
      ),
    );
    await cash.recordMovement(
      campaignId: setup.campaign,
      category: CashCategory.partnerWithdrawalAdvance,
      date: '2026-05-08',
      description: 'Anticipo de Ana',
      grossCents: 1000,
      partnerId: setup.ana,
    );
    await cash.recordCompensation(
      campaignId: setup.campaign,
      date: '2026-05-09',
      fromProducerId: setup.beto,
      toProducerId: setup.ana,
      amountCents: 523,
      description: 'Ajuste de grano',
    );
    await CampanasRepository(db).deleteLote(setup.betoPlot);
    await sales.createLiquidation(_draft(setup.campaign, setup.plot));
    final report = await sales.getCampaignProfitability(setup.campaign);
    final ana = report.rows.singleWhere((row) => row.producerId == setup.ana);
    final beto = report.rows.singleWhere((row) => row.producerId == setup.beto);
    expect(ana.foliarGrossCents, 4000);
    expect(ana.foliarNetCents, 0);
    expect(ana.operatingCostCents, 2501);
    expect(ana.realNetMarginCents, 93499);
    expect(ana.campaignCashResultCents, 97499);
    expect(ana.partnerAccountNetCents, -477);
    expect(ana.netPayableTodayCents, 97022);
    expect(beto.hectareasScale2, 0);
    expect(beto.netPayableTodayCents, -523);

    final snapshot = buildProducerIntegralSettlement(
      campaignName: 'Campaña QA',
      producerName: 'Ana',
      producerId: setup.ana,
      profitability: ana,
      operatingEntries: const [],
    );
    final exporter = IntegralReportExportService();
    final excel = Excel.decodeBytes(exporter.buildExcel(snapshot))
        .tables
        .values
        .first;
    final expected = {
      'Margen técnico del cultivo (con prepagados)': 93499,
      'Saldo neto a liquidar hoy (respetando prepagados, anticipos y cruces)':
          97022,
    };
    for (final entry in expected.entries) {
      final row = excel.rows.singleWhere(
        (row) => row.firstOrNull?.value == TextCellValue(entry.key),
      );
      final value = row[1]?.value;
      expect(value, isA<DoubleCellValue>());
      expect(
        ScaledDecimal.parse(
          (value as DoubleCellValue).value.toString(),
          scale: 2,
        ),
        entry.value,
      );
    }
    final pdf = await exporter.buildPdf(snapshot, compress: false);
    final text = readEmbeddedFontTextRuns(latin1.decode(pdf))
        .join(' ')
        .replaceAll(RegExp(r'\s+'), ' ');
    expect(text, contains('Margen técnico del cultivo (con prepagados)'));
    expect(
      text,
      contains(
        'Saldo neto a liquidar hoy (respetando prepagados, anticipos y cruces)',
      ),
    );
    expect(text, contains('934.99'));
    expect(text, contains('970.22'));
  });

  test(
    'paid sale posts only by opt-in and rolls back if cash insert fails',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final setup = await _seed(db);
      final sales = VentasRepository(db);
      await sales.createLiquidation(
        _draft(setup.campaign, setup.plot, paid: true),
      );
      expect(await db.select(db.cajaMovimientos).get(), isEmpty);

      await expectLater(
        sales.createLiquidation(
          _draft(setup.campaign, setup.plot),
          registerInCashLedger: true,
        ),
        throwsArgumentError,
      );
      await db.customStatement('''
      CREATE TRIGGER deny_cash_sale BEFORE INSERT ON caja_movimientos
      BEGIN SELECT RAISE(ABORT, 'QA rejects cash insert'); END;
    ''');
      await expectLater(
        sales.createLiquidation(
          _draft(setup.campaign, setup.plot, paid: true),
          registerInCashLedger: true,
        ),
        throwsA(
          predicate((error) => '$error'.contains('QA rejects cash insert')),
        ),
      );
      expect(await db.select(db.liquidacionesVenta).get(), hasLength(1));
      expect(await db.select(db.entregaGranoItems).get(), hasLength(1));
      expect(await db.select(db.cajaMovimientos).get(), isEmpty);
      await db.customStatement('DROP TRIGGER deny_cash_sale');
      final id = await sales.createLiquidation(
        _draft(setup.campaign, setup.plot, paid: true),
        registerInCashLedger: true,
      );
      final movement = await db.select(db.cajaMovimientos).getSingle();
      expect(movement.montoBrutoBs, 100000);
      expect(movement.fecha, '2026-05-10');
      expect(movement.categoria, 'PAGO_INDUSTRIA');
      expect(movement.origenTabla, 'liquidaciones_venta');
      expect(movement.origenId, id);
      await expectLater(
        CashLedgerRepository(db).recordMovement(
          campaignId: setup.campaign,
          category: CashCategory.industryPayment,
          date: '2026-05-10',
          description: 'Intento duplicado',
          grossCents: 100000,
          origin: CashMovementOrigin(
            table: CashOriginTable.saleLiquidation,
            id: id,
          ),
        ),
        throwsStateError,
      );
      expect(await db.select(db.cajaMovimientos).get(), hasLength(1));
    },
  );
}

Future<
  ({String campaign, String ana, String beto, String plot, String betoPlot})
>
_seed(AppDatabase db) async {
  final campaigns = CampanasRepository(db);
  final campaign = await campaigns.createCampana(
    nombre: 'Campaña QA',
    estado: CampanaEstados.activa,
    fechaInicio: '2026-05-01',
  );
  final ana = await campaigns.createProductor(nombre: 'Ana');
  final beto = await campaigns.createProductor(nombre: 'Beto');
  final plot = await campaigns.createLote(
    campanaId: campaign,
    productorId: ana,
    nombreLote: 'A',
    hectareasScale2: 100,
  );
  final betoPlot = await campaigns.createLote(
    campanaId: campaign,
    productorId: beto,
    nombreLote: 'B',
    hectareasScale2: 100,
  );
  return (
    campaign: campaign,
    ana: ana,
    beto: beto,
    plot: plot,
    betoPlot: betoPlot,
  );
}

SaleLiquidationDraft _draft(
  String campaign,
  String plot, {
  bool paid = false,
}) => SaleLiquidationDraft(
  campaignId: campaign,
  industry: 'Industria QA',
  paymentState: paid ? SalePaymentStates.pagada : SalePaymentStates.pendiente,
  paymentDate: paid ? '2026-05-10' : null,
  pricePerTonneScale4: 10000000,
  printedTotalCents: 100000,
  items: [
    GrainDeliveryItemDraft(
      plotId: plot,
      entryDate: '2026-05-09',
      guideNumber: '001',
      netWeightKgScale4: 10000000,
    ),
  ],
);
