import 'package:flutter/foundation.dart';

import '../../../core/utils/scaled_decimal.dart';
import '../../caja_comun/domain/cash_ledger.dart';
import '../../ventas/domain/sale_audit.dart';

@immutable
class NotebookLineItem {
  const NotebookLineItem({
    required this.date,
    required this.title,
    required this.subtitle,
    required this.amountCents,
    this.isPositive = false,
  });

  final String date;
  final String title;
  final String subtitle;
  final int amountCents;
  final bool isPositive;
}

/// Consolidated immutable single-screen ledger for one producer in one
/// campaign, strictly reusing integer cents (zero `double`).
@immutable
class ProducerNotebookSummary {
  const ProducerNotebookSummary({
    required this.producerId,
    required this.producerName,
    required this.campaignId,
    required this.campaignName,
    required this.hectareasScale2,
    required this.liquidKgScale4,
    required this.yieldTonnesPerHaScale4,
    required this.grossRevenueCents,
    required this.grainLines,
    required this.foliarGrossCents,
    required this.foliarNetCents,
    required this.inoculantGrossCents,
    required this.inoculantNetCents,
    required this.prepaidDiscountCents,
    required this.inputLines,
    required this.operatingCostCents,
    required this.seedSaleRevenueCents,
    required this.workLines,
    required this.partnerAccountNetCents,
    required this.partnerBalance,
    required this.cashAndCrossLines,
    required this.realNetMarginCents,
    required this.campaignCashResultCents,
    required this.netPayableTodayCents,
  });

  final String producerId;
  final String producerName;
  final String campaignId;
  final String campaignName;
  final int hectareasScale2;
  final int liquidKgScale4;
  final int yieldTonnesPerHaScale4;

  // Block 1: Soya vendida
  final int grossRevenueCents;
  final List<NotebookLineItem> grainLines;

  // Block 2: Insumos (Venenos e Inoculantes)
  final int foliarGrossCents;
  final int foliarNetCents;
  final int inoculantGrossCents;
  final int inoculantNetCents;
  final int prepaidDiscountCents;
  final List<NotebookLineItem> inputLines;

  int get totalInputsGrossCents =>
      ScaledDecimal.safeAdd(foliarGrossCents, inoculantGrossCents);
  int get totalInputsNetCents =>
      ScaledDecimal.safeAdd(foliarNetCents, inoculantNetCents);

  // Block 3: Trabajos y Costos
  final int operatingCostCents;
  final int seedSaleRevenueCents;
  final List<NotebookLineItem> workLines;

  int get workNetImpactCents =>
      ScaledDecimal.safeSubtract(seedSaleRevenueCents, operatingCostCents);

  // Block 4: Anticipos, Arrastres y Cruces
  final int partnerAccountNetCents;
  final CashPartnerBalance? partnerBalance;
  final List<NotebookLineItem> cashAndCrossLines;

  // Footer totals sourced from ProducerProfitabilityRow
  final int realNetMarginCents;
  final int campaignCashResultCents;
  final int netPayableTodayCents;
}

/// Formats a clean, WhatsApp-friendly plain-text summary (no broken markdown).
String buildProducerWhatsAppSummary(ProducerNotebookSummary summary) {
  String bs(int cents) => 'Bs ${ScaledDecimal.format(cents, scale: 2)}';
  String signedBs(int cents) =>
      cents >= 0 ? '+${bs(cents)}' : '-${bs(cents.abs())}';

  final haText = ScaledDecimal.formatHectares(summary.hectareasScale2);
  final tnText = formatTonnesFromKgScale4(summary.liquidKgScale4);
  final yieldText = ScaledDecimal.formatYieldTonnesPerHa(
    summary.yieldTonnesPerHaScale4,
  );
  final statusText = summary.netPayableTodayCents >= 0
      ? 'A favor de ${summary.producerName}'
      : 'Saldo a cubrir por ${summary.producerName}';

  final buffer = StringBuffer()
    ..writeln('Resumen de campaña - AgroHoy')
    ..writeln('Socio: ${summary.producerName}')
    ..writeln('Campaña: ${summary.campaignName}')
    ..writeln('Superficie: $haText ha | Soya: $tnText TN ($yieldText TN/ha)')
    ..writeln('--------------------------------')
    ..writeln('1. Soya vendida: ${signedBs(summary.grossRevenueCents)}')
    ..writeln(
      '2. Insumos (neto a cobrar): -${bs(summary.totalInputsNetCents)}',
    )
    ..writeln('   Bruto insumos: ${bs(summary.totalInputsGrossCents)}');
  if (summary.prepaidDiscountCents > 0) {
    buffer.writeln(
      '   Descuento prepagado: ${bs(summary.prepaidDiscountCents)}',
    );
  }
  buffer
    ..writeln('3. Trabajos y costos: ${signedBs(summary.workNetImpactCents)}')
    ..writeln(
      '4. Anticipos, arrastres y cruces: ${signedBs(summary.partnerAccountNetCents)}',
    )
    ..writeln('--------------------------------')
    ..writeln(
      'Margen técnico del cultivo: ${bs(summary.realNetMarginCents)}',
    )
    ..writeln(
      'Saldo final a liquidar hoy: ${bs(summary.netPayableTodayCents)}',
    )
    ..writeln('($statusText)');

  return buffer.toString().trimRight();
}
