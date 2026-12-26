import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/aplicaciones/data/seed_treatment_repository.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/features/ventas/data/sale_photo_store.dart';
import 'package:agrohoy/features/ventas/data/ventas_repository.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

void main() {
  test('isDigitTransposition detects adjacent digit swaps like 43502 vs 43052 and rejects non-swaps', () {
    expect(isDigitTransposition(435020000, 430520000), isTrue);
    expect(isDigitTransposition(435200, 432500), isTrue); // 43.52 vs 43.25
    expect(isDigitTransposition(435020000, 435020000), isFalse);
    expect(isDigitTransposition(435020000, 435030000), isFalse);
    expect(isDigitTransposition(435020000, -430520000), isFalse);
    expect(isDigitTransposition(435020000, 430500000), isFalse);
  });

  test(
    'Prolega (5 trips) and Gravetal (8 trips + -450 kg adjustment + 43.502 vs 43.052 kg digit transposition) compute exact multi-producer sales, profitability, and yield anomaly alerts',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final campanasRepo = CampanasRepository(db);
      final catalogoRepo = CatalogoRepository(db);
      final comprasRepo = ComprasRepository(db);
      final inventarioRepo = InventarioRepository(db);
      final aplicacionesRepo = AplicacionesRepository(db);
      final seedRepo = SeedTreatmentRepository(db);
      final ventasRepo = VentasRepository(db);

      final campId = await campanasRepo.createCampana(
        nombre: 'Invierno 2026',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );

      // 3 producers: 40 ha, 30 ha, 30 ha (total 100 ha)
      final prodCarlos = await campanasRepo.createProductor(
        nombre: 'Carlos Mendoza',
      );
      final prodMaria = await campanasRepo.createProductor(
        nombre: 'María Flores',
      );
      final prodJorge = await campanasRepo.createProductor(
        nombre: 'Jorge Paredes',
      );

      final plotCarlos = await campanasRepo.createLote(
        campanaId: campId,
        productorId: prodCarlos,
        nombreLote: 'Lote Norte',
        hectareasScale2: 4000, // 40.00 ha
      );
      final plotMaria = await campanasRepo.createLote(
        campanaId: campId,
        productorId: prodMaria,
        nombreLote: 'Lote Sur',
        hectareasScale2: 3000, // 30.00 ha
      );
      final plotJorge = await campanasRepo.createLote(
        campanaId: campId,
        productorId: prodJorge,
        nombreLote: 'Lote Este',
        hectareasScale2: 3000, // 30.00 ha
      );

      // Inputs: foliar (with prepaid for Carlos) + inoculant
      final supplierId = await comprasRepo.createSupplier(name: 'Agro Salinas');
      final glifoId = await catalogoRepo.createProducto(
        nombreCanonico: 'Glifosato 480 SL',
        unidad: 'L',
        categoria: 'HERBICIDA',
      );
      final bellatorId = await catalogoRepo.createProducto(
        nombreCanonico: 'Bellator',
        unidad: 'L',
        categoria: 'INOCULANTE',
      );

      await inventarioRepo.createInitialBalance(
        campaignId: campId,
        productId: glifoId,
        quantity: 400000, // 40 L Carlos private prepaid @ 80 Bs
        unitCost: 800000,
        date: '2026-05-01',
        ownerProducerId: prodCarlos,
      );
      await comprasRepo.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supplierId,
          number: 'NV-10',
          date: '2026-05-02',
          currency: PurchaseCurrencies.bob,
          exchangeRate: 10000,
          declaredCents: 620000,
          lines: [
            PurchaseLineDraft(
              productId: glifoId,
              quantity: 600000, // 60 L @ 90 Bs = 5400 Bs
              unitPriceOriginal: 900000,
              destination: PurchaseDestinations.campanaActual,
            ),
            PurchaseLineDraft(
              productId: bellatorId,
              quantity: 100000, // 10 L @ 80 Bs = 800 Bs
              unitPriceOriginal: 800000,
              destination: PurchaseDestinations.siembraInoculante,
            ),
          ],
        ),
      );

      // Foliar: Carlos 40 L (prepaid -> gross 3200.00, net 0.00), María 30 L (gross/net 2700.00), Jorge 30 L (gross/net 2700.00)
      await aplicacionesRepo.createApplication(
        ApplicationDraft(
          campaignId: campId,
          plotId: plotCarlos,
          stageOrder: 1,
          stageName: 'Herbicida',
          area: 4000,
          date: '2026-05-05',
          items: [
            ApplicationItemDraft(
              productId: glifoId,
              value: 1000000,
              mode: ApplicationCalculationModes.dosisHa,
            ),
          ],
        ),
      );
      await aplicacionesRepo.createApplication(
        ApplicationDraft(
          campaignId: campId,
          plotId: plotMaria,
          stageOrder: 1,
          stageName: 'Herbicida',
          area: 3000,
          date: '2026-05-05',
          items: [
            ApplicationItemDraft(
              productId: glifoId,
              value: 1000000,
              mode: ApplicationCalculationModes.dosisHa,
            ),
          ],
        ),
      );
      await aplicacionesRepo.createApplication(
        ApplicationDraft(
          campaignId: campId,
          plotId: plotJorge,
          stageOrder: 1,
          stageName: 'Herbicida',
          area: 3000,
          date: '2026-05-05',
          items: [
            ApplicationItemDraft(
              productId: glifoId,
              value: 1000000,
              mode: ApplicationCalculationModes.dosisHa,
            ),
          ],
        ),
      );

      // Seed treatment: 2 L/tn Bellator -> Carlos 40*50=2tn (4L=320 Bs), María 30*50=1.5tn (3L=240 Bs), Jorge 30*50=1.5tn (3L=240 Bs)
      await seedRepo.createTreatment(
        SeedTreatmentDraft(
          campaignId: campId,
          plotId: plotCarlos,
          date: '2026-05-04',
          bagCount: 40,
          bagWeightKg: 500000,
          lines: [
            SeedTreatmentLineDraft(
              productId: bellatorId,
              dosePerTonneScale6: 2000000,
            ),
          ],
        ),
      );
      await seedRepo.createTreatment(
        SeedTreatmentDraft(
          campaignId: campId,
          plotId: plotMaria,
          date: '2026-05-04',
          bagCount: 30,
          bagWeightKg: 500000,
          lines: [
            SeedTreatmentLineDraft(
              productId: bellatorId,
              dosePerTonneScale6: 2000000,
            ),
          ],
        ),
      );
      await seedRepo.createTreatment(
        SeedTreatmentDraft(
          campaignId: campId,
          plotId: plotJorge,
          date: '2026-05-04',
          bagCount: 30,
          bagWeightKg: 500000,
          lines: [
            SeedTreatmentLineDraft(
              productId: bellatorId,
              dosePerTonneScale6: 2000000,
            ),
          ],
        ),
      );

      // 1) PROLEGA: 5 trips @ 2,500.00 Bs/TN
      // Carlos: 2 trips = 30,000 + 30,000 = 60,000 kg
      // María:  2 trips = 35,000 + 35,000 = 70,000 kg
      // Jorge:  1 trip  = 20,000 kg
      // Total Prolega = 150,000 kg = 150.000 TN * 2500 = 375,000.00 Bs (37500000 cents)
      final prolegaId = await ventasRepo.createLiquidation(
        SaleLiquidationDraft(
          campaignId: campId,
          industry: 'Prolega',
          collectionCenter: 'Planta Norte',
          grain: GrainTypes.soya,
          pricePerTonneScale4: 25000000,
          printedTotalCents: 37500000,
          paymentState: SalePaymentStates.pagada,
          paymentDate: '2026-08-25',
          items: [
            GrainDeliveryItemDraft(
              plotId: plotCarlos,
              entryDate: '2026-08-18',
              guideNumber: 'PR-001',
              plate: '1234ABC',
              netWeightKgScale4: 310000000, // 31,000 kg
              discountKgScale4: 10000000, // 1,000 kg -> 30,000 kg liquid
            ),
            GrainDeliveryItemDraft(
              plotId: plotCarlos,
              entryDate: '2026-08-18',
              guideNumber: 'PR-002',
              netWeightKgScale4: 300000000, // 30,000 kg
            ),
            GrainDeliveryItemDraft(
              plotId: plotMaria,
              entryDate: '2026-08-19',
              guideNumber: 'PR-003',
              netWeightKgScale4: 350000000, // 35,000 kg
            ),
            GrainDeliveryItemDraft(
              plotId: plotMaria,
              entryDate: '2026-08-19',
              guideNumber: 'PR-004',
              netWeightKgScale4: 350000000, // 35,000 kg
            ),
            GrainDeliveryItemDraft(
              plotId: plotJorge,
              entryDate: '2026-08-20',
              guideNumber: 'PR-005',
              netWeightKgScale4: 200000000, // 20,000 kg
            ),
          ],
        ),
      );

      final prolegaDetail = await ventasRepo
          .watchLiquidationDetail(prolegaId)
          .first;
      expect(prolegaDetail, isNotNull);
      expect(prolegaDetail!.items, hasLength(5));
      expect(prolegaDetail.audit.tripCount, 5);
      expect(prolegaDetail.audit.totalLiquidKgScale4, 1500000000);
      expect(prolegaDetail.audit.calculatedTotalCents, 37500000);
      expect(prolegaDetail.audit.hasDiscrepancy, isFalse);

      // 2) GRAVETAL: 8 trips + -450 kg adjustment @ 2,600.00 Bs/TN
      // Includes digit transposition on Carlos trip 1: printed 43,052 kg vs weighbridge ticket 43,502 kg!
      // Carlos: 43,052 + 20,000 + 20,000 + (-450 adj) = 82,602 kg -> total with Prolega = 142,602 kg (3.5651 TN/ha)
      // María:  20,000 + 20,000 + 10,000 = 50,000 kg -> total with Prolega = 120,000 kg (4.0000 TN/ha -> HIGH anomaly!)
      // Jorge:  10,000 + 10,000 = 20,000 kg -> total with Prolega = 40,000 kg (1.3333 TN/ha -> LOW anomaly!)
      // Campaign total = 302,602 kg / 100 ha = 3.0260 TN/ha average!
      // Gravetal liquid sum = 152,602 kg * 2,600 Bs/TN = 396,765.20 Bs (39676520 cents)
      final gravetalId = await ventasRepo.createLiquidation(
        SaleLiquidationDraft(
          campaignId: campId,
          industry: 'Gravetal',
          collectionCenter: 'Puerto Quijarro',
          grain: GrainTypes.soya,
          pricePerTonneScale4: 26000000,
          printedTotalCents: 39676520,
          items: [
            GrainDeliveryItemDraft(
              plotId: plotCarlos,
              entryDate: '2026-08-21',
              guideNumber: 'GR-101',
              netWeightKgScale4: 430520000, // 43,052 kg (digit swap vs 43,502!)
              auditedLiquidWeightKgScale4: 435020000,
            ),
            GrainDeliveryItemDraft(
              plotId: plotCarlos,
              entryDate: '2026-08-21',
              guideNumber: 'GR-102',
              netWeightKgScale4: 200000000,
            ),
            GrainDeliveryItemDraft(
              plotId: plotCarlos,
              entryDate: '2026-08-22',
              guideNumber: 'GR-103',
              netWeightKgScale4: 200000000,
            ),
            GrainDeliveryItemDraft(
              plotId: plotMaria,
              entryDate: '2026-08-22',
              guideNumber: 'GR-104',
              netWeightKgScale4: 200000000,
            ),
            GrainDeliveryItemDraft(
              plotId: plotMaria,
              entryDate: '2026-08-22',
              guideNumber: 'GR-105',
              netWeightKgScale4: 200000000,
            ),
            GrainDeliveryItemDraft(
              plotId: plotMaria,
              entryDate: '2026-08-23',
              guideNumber: 'GR-106',
              netWeightKgScale4: 100000000,
            ),
            GrainDeliveryItemDraft(
              plotId: plotJorge,
              entryDate: '2026-08-23',
              guideNumber: 'GR-107',
              netWeightKgScale4: 100000000,
            ),
            GrainDeliveryItemDraft(
              plotId: plotJorge,
              entryDate: '2026-08-23',
              guideNumber: 'GR-108',
              netWeightKgScale4: 100000000,
            ),
            GrainDeliveryItemDraft(
              plotId: plotCarlos,
              entryDate: '2026-08-24',
              guideNumber: 'GR-ADJ-450',
              netWeightKgScale4: -4500000, // -450 kg adjustment
              notes: 'Descuento por humedad posterior',
            ),
          ],
        ),
      );

      final gravetalDetail = await ventasRepo
          .watchLiquidationDetail(gravetalId)
          .first;
      expect(gravetalDetail, isNotNull);
      expect(gravetalDetail!.audit.tripCount, 8);
      expect(gravetalDetail.audit.adjustmentCount, 1);
      expect(gravetalDetail.audit.totalLiquidKgScale4, 1526020000);
      expect(gravetalDetail.audit.calculatedTotalCents, 39676520);
      expect(gravetalDetail.audit.hasDigitTransposition, isTrue);
      expect(gravetalDetail.audit.hasWeightDiscrepancy, isTrue);
      expect(gravetalDetail.audit.totalWeightAuditDiffKgScale4, -4500000);
      expect(
        gravetalDetail.audit.alerts.any(
          (a) => a.contains('inversión de dígitos'),
        ),
        isTrue,
      );

      // 3) Producer Profitability & Yield Anomaly report
      final report = await ventasRepo.getCampaignProfitability(campId);
      expect(report.totalHectareasScale2, 10000); // 100.00 ha
      expect(report.totalLiquidKgScale4, 3026020000); // 302.602 TN
      expect(report.campaignAverageYieldScale4, 30260); // 3.0260 TN/ha

      final carlosRow = report.rows.singleWhere(
        (r) => r.producerId == prodCarlos,
      );
      // Carlos: 60,000 * 2500 + 82,602 * 2600 = 150,000.00 + 214,765.20 = 364,765.20 Bs (36476520 cents)
      expect(carlosRow.liquidKgScale4, 1426020000);
      expect(carlosRow.yieldTonnesPerHaScale4, 35651); // 3.5651 TN/ha
      expect(carlosRow.grossRevenueCents, 36476520);
      expect(carlosRow.foliarGrossCents, 320000); // 3200.00 Bs prepaid
      expect(carlosRow.foliarNetCents, 0);
      expect(carlosRow.inoculantGrossCents, 32000); // 320.00 Bs
      expect(carlosRow.grossMarginAfterGrossInputsCents, 36124520);
      expect(carlosRow.cashMarginAfterNetInputsCents, 36444520);
      expect(carlosRow.yieldAnomalyStatus, YieldAnomalyStatus.normal);

      final mariaRow = report.rows.singleWhere(
        (r) => r.producerId == prodMaria,
      );
      // María: 70,000 * 2500 + 50,000 * 2600 = 175,000 + 130,000 = 305,000.00 Bs (30500000 cents)
      expect(mariaRow.liquidKgScale4, 1200000000);
      expect(mariaRow.yieldTonnesPerHaScale4, 40000); // 4.0000 TN/ha (+32.19%)
      expect(mariaRow.grossRevenueCents, 30500000);
      expect(mariaRow.foliarGrossCents, 270000);
      expect(mariaRow.inoculantGrossCents, 24000);
      expect(mariaRow.grossMarginAfterGrossInputsCents, 30206000);
      expect(mariaRow.yieldAnomalyStatus, YieldAnomalyStatus.anomalouslyHigh);

      final jorgeRow = report.rows.singleWhere(
        (r) => r.producerId == prodJorge,
      );
      // Jorge: 20,000 * 2500 + 20,000 * 2600 = 50,000 + 52,000 = 102,000.00 Bs (10200000 cents)
      expect(jorgeRow.liquidKgScale4, 400000000);
      expect(jorgeRow.yieldTonnesPerHaScale4, 13333); // 1.3333 TN/ha (-55.94%)
      expect(jorgeRow.grossRevenueCents, 10200000);
      expect(jorgeRow.foliarGrossCents, 270000);
      expect(jorgeRow.inoculantGrossCents, 24000);
      expect(jorgeRow.grossMarginAfterGrossInputsCents, 9906000);
      expect(jorgeRow.yieldAnomalyStatus, YieldAnomalyStatus.anomalouslyLow);

      expect(report.yieldAlerts, hasLength(2));

      // 4) Closed-campaign write guard on VentasRepository
      await (db.update(db.campanas)..where((t) => t.id.equals(campId))).write(
        const CampanasCompanion(estado: Value(CampanaEstados.cerrada)),
      );
      await expectLater(
        ventasRepo.updatePaymentStatus(
          gravetalId,
          paymentState: SalePaymentStates.pagada,
        ),
        throwsStateError,
      );
      await expectLater(ventasRepo.deleteLiquidation(gravetalId), throwsStateError);
    },
  );

  test('SalePhotoStore persists and cleans up ticket photos inside sale_photos dir', () async {
    final tempDir = await Directory.systemTemp.createTemp('agrohoy_sale_photo_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final sourceFile = File('${tempDir.path}/boleta.jpg');
    await sourceFile.writeAsBytes([1, 2, 3, 4, 5]);

    final store = SalePhotoStore(
      supportDirectoryProvider: () async => tempDir,
      uuidGenerator: () => 'photo-uuid-1',
    );
    final savedPath = await store.persistPickedImage(XFile(sourceFile.path));
    expect(File(savedPath).existsSync(), isTrue);
    expect(savedPath, contains('sale_photos'));

    await store.deleteIfManaged(savedPath);
    expect(File(savedPath).existsSync(), isFalse);
  });
}
