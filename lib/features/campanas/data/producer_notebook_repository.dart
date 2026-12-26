import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../aplicaciones/data/aplicaciones_repository.dart';
import '../../aplicaciones/data/seed_treatment_repository.dart';
import '../../caja_comun/data/cash_ledger_repository.dart';
import '../../caja_comun/domain/cash_ledger.dart';
import '../../costos_operativos/data/operating_costs_repository.dart';
import '../../ventas/data/ventas_repository.dart';
import '../domain/producer_notebook_summary.dart';

/// Builds a live [ProducerNotebookSummary] strictly from existing domain
/// repositories inside AgroHoy.
class ProducerNotebookRepository {
  ProducerNotebookRepository(this._db);

  final AppDatabase _db;

  Future<ProducerNotebookSummary> loadSummary({
    required String campaignId,
    required String producerId,
  }) async {
    final campaign = await (_db.select(
      _db.campanas,
    )..where((t) => t.id.equals(campaignId))).getSingleOrNull();
    if (campaign == null) {
      throw StateError('No se encontró la campaña.');
    }
    final producer = await (_db.select(
      _db.productores,
    )..where((t) => t.id.equals(producerId))).getSingleOrNull();
    if (producer == null) {
      throw StateError('No se encontró el productor.');
    }

    final ventasRepo = VentasRepository(_db);
    final profitability = await ventasRepo.getCampaignProfitability(campaignId);
    final row = profitability.rows.firstWhere(
      (r) => r.producerId == producerId,
      orElse: () => ProducerProfitabilityRow(
        producerId: producerId,
        producerName: producer.nombre,
        hectareasScale2: 0,
        tripCount: 0,
        liquidKgScale4: 0,
        yieldTonnesPerHaScale4: 0,
        grossRevenueCents: 0,
        foliarGrossCents: 0,
        foliarNetCents: 0,
        inoculantGrossCents: 0,
        inoculantNetCents: 0,
        totalInputsGrossCents: 0,
        totalInputsNetCents: 0,
        prepaidDiscountCents: 0,
        grossMarginAfterGrossInputsCents: 0,
        cashMarginAfterNetInputsCents: 0,
        marginPerHaCents: 0,
        yieldDeviationBasisPoints: null,
        yieldAnomalyStatus: YieldAnomalyStatus.noHarvest,
      ),
    );

    // Block 1: Grain deliveries
    final grainLines = <NotebookLineItem>[];
    final liquidations = await ventasRepo.watchLiquidations(campaignId).first;
    for (final liqSummary in liquidations) {
      final detail = await ventasRepo
          .watchLiquidationDetail(liqSummary.liquidation.id)
          .first;
      if (detail == null) continue;
      for (final item in detail.items) {
        if (item.item.productorId != producerId) continue;
        grainLines.add(
          NotebookLineItem(
            date: item.item.fechaIngreso,
            title: '${detail.liquidation.industria} · Guía ${item.item.nroGuia}',
            subtitle:
                '${formatTonnesFromKgScale4(item.item.pesoLiquidoKg)} TN · ${item.plotName}',
            amountCents: item.item.totalBs,
            isPositive: true,
          ),
        );
      }
    }

    // Block 2: Foliar applications & seed treatments
    final inputLines = <NotebookLineItem>[];
    final apps = await AplicacionesRepository(
      _db,
    ).watchApplications(campaignId, producerId: producerId).first;
    for (final app in apps) {
      inputLines.add(
        NotebookLineItem(
          date: app.date,
          title: '${app.stageName} · ${app.plotName}',
          subtitle:
            'Bruto Bs ${ScaledDecimal.format(app.grossCents, scale: 2)} · '
            'Prepag. Bs ${ScaledDecimal.format(app.prepaidDiscountCents, scale: 2)}',
          amountCents: app.netCents,
        ),
      );
    }
    final treatments = await SeedTreatmentRepository(
      _db,
    ).watchTreatments(campaignId, producerId: producerId).first;
    for (final treatment in treatments) {
      inputLines.add(
        NotebookLineItem(
          date: treatment.date,
          title: 'Tratamiento semilla · ${treatment.plotName}',
          subtitle:
            'Bruto Bs ${ScaledDecimal.format(treatment.grossCents, scale: 2)} · '
            'Prepag. Bs ${ScaledDecimal.format(treatment.prepaidDiscountCents, scale: 2)}',
          amountCents: treatment.netCents,
        ),
      );
    }

    // Block 3: Operating costs & third-party seed sales
    final workLines = <NotebookLineItem>[];
    final operatingEntries = await OperatingCostsRepository(
      _db,
    ).watchEntries(campaignId).first;
    for (final entry in operatingEntries) {
      if (entry.voidReason != null) continue;
      for (final allocation in entry.allocations) {
        if (allocation.producerId != producerId) continue;
        workLines.add(
          NotebookLineItem(
            date: entry.date,
            title: entry.detail,
            subtitle:
                '${entry.kind.label} · ${entry.allocationBasis.label}',
            amountCents: allocation.amountCents,
            isPositive: entry.kind.isRevenue,
          ),
        );
      }
    }

    // Block 4: Partner account movements, opening carryover, and compensations
    final cashSnapshot = await CashLedgerRepository(
      _db,
    ).getSnapshot(campaignId);
    CashPartnerBalance? partnerBalance;
    for (final balance in cashSnapshot.partnerBalances) {
      if (balance.producerId == producerId) {
        partnerBalance = balance;
        break;
      }
    }
    final cashAndCrossLines = <NotebookLineItem>[];
    if (partnerBalance != null && partnerBalance.openingCarryCents != 0) {
      cashAndCrossLines.add(
        NotebookLineItem(
          date: campaign.fechaInicio,
          title: 'Saldo arrastrado de campaña anterior',
          subtitle: 'Arrastre contable de socio',
          amountCents: partnerBalance.openingCarryCents.abs(),
          isPositive: partnerBalance.openingCarryCents >= 0,
        ),
      );
    }
    for (final entry in cashSnapshot.entries) {
      if (entry.isVoided) continue;
      if (!entry.category.requiresPartner) continue;
      if (entry.partnerId != producerId) continue;
      cashAndCrossLines.add(
        NotebookLineItem(
          date: entry.date,
          title: entry.description,
          subtitle: entry.category.label,
          amountCents: entry.signedCents.abs(),
          isPositive: entry.signedCents >= 0,
        ),
      );
    }
    for (final comp in cashSnapshot.compensations) {
      if (comp.isVoided) continue;
      if (comp.toProducerId == producerId) {
        cashAndCrossLines.add(
          NotebookLineItem(
            date: comp.date,
            title: 'Cruce recibido de ${comp.fromProducerName}',
            subtitle: comp.description,
            amountCents: comp.amountCents,
            isPositive: true,
          ),
        );
      } else if (comp.fromProducerId == producerId) {
        cashAndCrossLines.add(
          NotebookLineItem(
            date: comp.date,
            title: 'Cruce cedido a ${comp.toProducerName}',
            subtitle: comp.description,
            amountCents: comp.amountCents,
            isPositive: false,
          ),
        );
      }
    }

    return ProducerNotebookSummary(
      producerId: producerId,
      producerName: producer.nombre,
      campaignId: campaignId,
      campaignName: campaign.nombre,
      hectareasScale2: row.hectareasScale2,
      liquidKgScale4: row.liquidKgScale4,
      yieldTonnesPerHaScale4: row.yieldTonnesPerHaScale4,
      grossRevenueCents: row.grossRevenueCents,
      grainLines: List<NotebookLineItem>.unmodifiable(grainLines),
      foliarGrossCents: row.foliarGrossCents,
      foliarNetCents: row.foliarNetCents,
      inoculantGrossCents: row.inoculantGrossCents,
      inoculantNetCents: row.inoculantNetCents,
      prepaidDiscountCents: row.prepaidDiscountCents,
      inputLines: List<NotebookLineItem>.unmodifiable(inputLines),
      operatingCostCents: row.operatingCostCents,
      seedSaleRevenueCents: row.seedSaleRevenueCents,
      workLines: List<NotebookLineItem>.unmodifiable(workLines),
      partnerAccountNetCents: row.partnerAccountNetCents,
      partnerBalance: partnerBalance,
      cashAndCrossLines: List<NotebookLineItem>.unmodifiable(cashAndCrossLines),
      realNetMarginCents: row.realNetMarginCents,
      campaignCashResultCents: row.campaignCashResultCents,
      netPayableTodayCents: row.netPayableTodayCents,
    );
  }
}
