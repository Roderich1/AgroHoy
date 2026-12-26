import '../../caja_comun/domain/cash_ledger.dart';
import '../../costos_operativos/domain/operating_cost_models.dart';
import '../../ventas/domain/producer_profitability.dart';
import '../domain/integral_report_data.dart';

/// Builds immutable [IntegralReportData] snapshots directly from live domain
/// totals without recomputing margins, taxes, or running balances.
/// The legacy [partnerBalance] argument is retained for source compatibility;
/// settlement totals all come from the consistent [profitability] snapshot.
IntegralReportData buildProducerIntegralSettlement({
  required String campaignName,
  required String producerName,
  required String producerId,
  required ProducerProfitabilityRow profitability,
  required List<OperatingCostEntry> operatingEntries,
  CashPartnerBalance? partnerBalance,
}) {
  final summaryRows = <List<IntegralReportCell>>[
    [
      const IntegralReportText('Ingreso bruto de cosecha'),
      IntegralReportMoney(profitability.grossRevenueCents),
    ],
    [
      const IntegralReportText('Agroquímicos foliares (bruto)'),
      IntegralReportMoney(profitability.foliarGrossCents),
    ],
    [
      const IntegralReportText('Agroquímicos foliares (neto)'),
      IntegralReportMoney(profitability.foliarNetCents),
    ],
    [
      const IntegralReportText('Inoculantes / semilla (bruto)'),
      IntegralReportMoney(profitability.inoculantGrossCents),
    ],
    [
      const IntegralReportText('Inoculantes / semilla (neto)'),
      IntegralReportMoney(profitability.inoculantNetCents),
    ],
    [
      const IntegralReportText('Margen bruto tras insumos'),
      IntegralReportMoney(profitability.grossMarginAfterGrossInputsCents),
    ],
    [
      const IntegralReportText('Costos operativos no agroquímicos'),
      IntegralReportMoney(profitability.operatingCostCents),
    ],
    [
      const IntegralReportText('Venta de semilla a terceros'),
      IntegralReportMoney(profitability.seedSaleRevenueCents),
    ],
    [
      const IntegralReportText('Margen técnico del cultivo (con prepagados)'),
      IntegralReportMoney(profitability.realNetMarginCents),
    ],
    [
      const IntegralReportText(
        'Resultado de campaña sin recobrar insumos prepagados',
      ),
      IntegralReportMoney(profitability.campaignCashResultCents),
    ],
    [
      const IntegralReportText('Saldo cuenta de socio'),
      IntegralReportMoney(profitability.partnerAccountNetCents),
    ],
    [
      const IntegralReportText(
        'Saldo neto a liquidar hoy (respetando prepagados, anticipos y cruces)',
      ),
      IntegralReportMoney(profitability.netPayableTodayCents),
    ],
  ];

  final costRows = <List<IntegralReportCell>>[];
  for (final entry in operatingEntries) {
    if (entry.voidReason != null) {
      continue;
    }
    for (final allocation in entry.allocations) {
      if (allocation.producerId != producerId) {
        continue;
      }
      costRows.add([
        IntegralReportText(entry.date),
        IntegralReportText(entry.kind.label),
        IntegralReportText(entry.detail),
        IntegralReportText(entry.reference ?? ''),
        IntegralReportMoney(
          entry.kind.isRevenue
              ? allocation.amountCents
              : -allocation.amountCents,
        ),
      ]);
    }
  }

  return IntegralReportData(
    title: 'Liquidación integral por productor',
    campaignName: campaignName,
    subject: producerName,
    fileStem: 'integral_${producerName}_$campaignName',
    sections: [
      IntegralReportSection(
        title: 'Resumen',
        headers: const ['Concepto', 'Importe (Bs)'],
        rows: summaryRows,
      ),
      IntegralReportSection(
        title: 'Costos operativos',
        headers: const [
          'Fecha',
          'Categoría',
          'Detalle',
          'Referencia',
          'Importe (Bs)',
        ],
        rows: costRows,
      ),
    ],
  );
}

/// Builds an immutable common cash closing report directly from [snapshot].
IntegralReportData buildCommonCashClosingReport({
  required CashLedgerSnapshot snapshot,
}) {
  final verification = snapshot.verification;

  final summaryRows = <List<IntegralReportCell>>[
    [
      const IntegralReportText('Saldo inicial y arrastres de caja'),
      IntegralReportMoney(snapshot.openingCents),
    ],
    [
      const IntegralReportText('Ingresos registrados'),
      IntegralReportMoney(snapshot.incomeCents),
    ],
    [
      const IntegralReportText('Egresos registrados'),
      IntegralReportMoney(snapshot.expenseCents),
    ],
    [
      const IntegralReportText('Saldo corrido calculado'),
      IntegralReportMoney(snapshot.closingCents),
    ],
    [
      const IntegralReportText('Saldo real verificado'),
      IntegralReportMoney(verification?.observedCents),
    ],
    [
      const IntegralReportText('Diferencia de verificación'),
      IntegralReportMoney(verification?.differenceCents),
    ],
  ];

  final movementRows = <List<IntegralReportCell>>[
    for (final entry in snapshot.entries)
      if (!entry.isVoided)
        [
          IntegralReportText(entry.date),
          IntegralReportText(entry.category.label),
          IntegralReportText(entry.description),
          IntegralReportText(
            entry.partnerName ?? entry.originCampaignName ?? '',
          ),
          IntegralReportMoney(entry.grossCents),
          IntegralReportMoney(entry.withheldCents),
          IntegralReportMoney(entry.signedCents),
          IntegralReportMoney(entry.balanceCents),
        ],
  ];

  final partnerRows = <List<IntegralReportCell>>[
    for (final partner in snapshot.partnerBalances)
      [
        IntegralReportText(partner.producerName),
        IntegralReportMoney(partner.aporteCents),
        IntegralReportMoney(partner.retiroAnticipoCents),
        IntegralReportMoney(partner.pagoFinalCents),
        IntegralReportMoney(partner.openingCarryCents),
        IntegralReportMoney(partner.compensationInCents),
        IntegralReportMoney(partner.compensationOutCents),
        IntegralReportMoney(partner.balanceCents),
      ],
  ];

  final verificationRows = <List<IntegralReportCell>>[
    for (final v in snapshot.verifications)
      [
        IntegralReportText(v.date),
        IntegralReportText(v.reference),
        IntegralReportMoney(v.bookCents),
        IntegralReportMoney(v.observedCents),
        IntegralReportMoney(v.differenceCents),
      ],
  ];

  return IntegralReportData(
    title: 'Cierre de caja común',
    campaignName: snapshot.campaignName,
    fileStem: 'cierre_caja_${snapshot.campaignName}',
    sections: [
      IntegralReportSection(
        title: 'Resumen',
        headers: const ['Concepto', 'Importe (Bs)'],
        rows: summaryRows,
      ),
      IntegralReportSection(
        title: 'Movimientos',
        headers: const [
          'Fecha',
          'Categoría',
          'Descripción',
          'Socio / Origen',
          'Bruto (Bs)',
          'Retención (Bs)',
          'Neto (Bs)',
          'Saldo (Bs)',
        ],
        rows: movementRows,
      ),
      IntegralReportSection(
        title: 'Socios',
        headers: const [
          'Socio',
          'Aportes (Bs)',
          'Retiros/anticipos (Bs)',
          'Pagos finales (Bs)',
          'Arrastre (Bs)',
          'Comp. recibida (Bs)',
          'Comp. entregada (Bs)',
          'Saldo (Bs)',
        ],
        rows: partnerRows,
      ),
      IntegralReportSection(
        title: 'Verificaciones',
        headers: const [
          'Fecha',
          'Referencia',
          'Saldo libros (Bs)',
          'Saldo real (Bs)',
          'Diferencia (Bs)',
        ],
        rows: verificationRows,
      ),
    ],
  );
}
