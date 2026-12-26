import '../../../core/utils/scaled_decimal.dart';

enum CashCategory {
  openingBalance('SALDO_INICIAL_CAJA', 'Saldo inicial de caja'),
  industryPayment('PAGO_INDUSTRIA', 'Pago de industria'),
  supplierRefund('DEVOLUCION_PROVEEDOR', 'Devolución de proveedor'),
  bankInterest('INTERES_BANCARIO', 'Interés bancario'),
  loanRepayment('RECUPERACION_PRESTAMO', 'Cobro de préstamo a tercero'),
  otherIncome('INGRESO_OTRO', 'Otro ingreso'),
  agriculturalExpense('GASTO_AGRICOLA', 'Gasto agrícola', isOutflow: true),
  personalExpense(
    'GASTO_PERSONAL',
    'Gasto personal o familiar',
    isOutflow: true,
  ),
  thirdPartyLoan('PRESTAMO_TERCERO', 'Préstamo a tercero', isOutflow: true),
  otherExpense('EGRESO_OTRO', 'Otro egreso', isOutflow: true),
  partnerAdvance('ANTICIPO_SOCIO', 'Aporte / anticipo recibido de socio'),
  partnerContribution('APORTE_SOCIO', 'Aporte de socio'),
  partnerWithdrawalAdvance(
    'RETIRO_ANTICIPO_SOCIO',
    'Retiro / anticipo pagado al socio',
    isOutflow: true,
  ),
  partnerRepayment(
    'PAGO_SOCIO',
    'Liquidación / pago final a socio',
    isOutflow: true,
  ),
  carryForward('ARRASTRE_CAMPANA', 'Arrastre de campaña anterior');

  const CashCategory(this.code, this.label, {this.isOutflow = false});

  final String code;
  final String label;
  final bool isOutflow;

  bool get requiresPartner =>
      this == partnerAdvance ||
      this == partnerContribution ||
      this == partnerWithdrawalAdvance ||
      this == partnerRepayment;

  bool get isOpening => this == openingBalance || this == carryForward;

  /// Historic inflow code remains readable, but new entries use APORTE_SOCIO.
  bool get isLegacy => this == partnerAdvance;

  static CashCategory fromCode(String code) =>
      values.firstWhere((value) => value.code == code);
}

enum CashOriginTable {
  purchaseNote('notas_compra'),
  saleLiquidation('liquidaciones_venta'),
  operatingCost('costos_operativos'),
  thirdPartyPayment('tercero_abonos');

  const CashOriginTable(this.code);

  final String code;

  static CashOriginTable fromCode(String code) =>
      values.firstWhere((value) => value.code == code);
}

/// Links a movement to the document that created it, not to a campaign carry.
final class CashMovementOrigin {
  const CashMovementOrigin({required this.table, required this.id});

  final CashOriginTable table;
  final String id;
}

/// Optional estimate of an already-identified 13% withholding, not a tax rule.
int estimateInterestWithholdingCents(int grossCents) {
  if (grossCents < 1 || grossCents > ScaledDecimal.maxCentsScale2) {
    throw ArgumentError.value(
      grossCents,
      'grossCents',
      'Invalid gross interest',
    );
  }
  // grossCents is bounded to 14 digits; the intermediate fits a signed int.
  return (grossCents * 13 + 50) ~/ 100;
}

final class CashLedgerEntry {
  const CashLedgerEntry({
    required this.id,
    required this.date,
    required this.category,
    required this.description,
    required this.grossCents,
    required this.withheldCents,
    required this.signedCents,
    required this.balanceCents,
    this.partnerId,
    this.partnerName,
    this.originCampaignName,
    this.origin,
    this.voidReason,
  });

  final String id;
  final String date;
  final CashCategory category;
  final String description;
  final int grossCents;
  final int withheldCents;
  final int signedCents;
  final int balanceCents;
  final String? partnerId;
  final String? partnerName;
  final String? originCampaignName;
  final CashMovementOrigin? origin;
  final String? voidReason;

  bool get isVoided => voidReason != null;
}

final class CashVerification {
  const CashVerification({
    required this.date,
    required this.reference,
    required this.observedCents,
    required this.recordedBookCents,
    required this.bookCents,
  });

  final String date;
  final String reference;
  final int observedCents;
  final int recordedBookCents;
  final int bookCents;

  bool get bookChanged => recordedBookCents != bookCents;
  int get differenceCents =>
      ScaledDecimal.safeSubtract(observedCents, bookCents);
}

final class CashPartnerBalance {
  const CashPartnerBalance({
    required this.producerId,
    required this.producerName,
    int? aporteCents,
    this.retiroAnticipoCents = 0,
    this.openingCarryCents = 0,
    int? pagoFinalCents,
    int? advanceCents,
    int? repaymentCents,
    required this.compensationInCents,
    required this.compensationOutCents,
  }) : aporteCents = aporteCents ?? advanceCents ?? 0,
       pagoFinalCents = pagoFinalCents ?? repaymentCents ?? 0;

  final String producerId;
  final String producerName;
  final int aporteCents;
  final int retiroAnticipoCents;
  final int openingCarryCents;
  final int pagoFinalCents;
  final int compensationInCents;
  final int compensationOutCents;

  // Compatibility for consumers of the v6 report model.
  int get advanceCents => aporteCents;
  int get repaymentCents => pagoFinalCents;

  /// Positive balances are claims in favor of the partner, not cash.
  int get balanceCents => ScaledDecimal.safeAdd(
    ScaledDecimal.safeSubtract(
      ScaledDecimal.safeSubtract(
        ScaledDecimal.safeAdd(aporteCents, openingCarryCents),
        retiroAnticipoCents,
      ),
      pagoFinalCents,
    ),
    ScaledDecimal.safeSubtract(compensationInCents, compensationOutCents),
  );
}

final class CashPartnerCompensation {
  const CashPartnerCompensation({
    required this.id,
    required this.date,
    this.fromProducerId = '',
    required this.fromProducerName,
    this.toProducerId = '',
    required this.toProducerName,
    required this.description,
    required this.amountCents,
    this.voidReason,
  });

  final String id;
  final String date;
  final String fromProducerId;
  final String fromProducerName;
  final String toProducerId;
  final String toProducerName;
  final String description;
  final int amountCents;
  final String? voidReason;

  bool get isVoided => voidReason != null;
}

final class CashLedgerSnapshot {
  CashLedgerSnapshot({
    required this.campaignId,
    required this.campaignName,
    required Iterable<CashLedgerEntry> entries,
    required Iterable<CashPartnerBalance> partnerBalances,
    required Iterable<CashPartnerCompensation> compensations,
    required Iterable<CashVerification> verifications,
    required this.openingCents,
    required this.incomeCents,
    required this.expenseCents,
    required this.closingCents,
  }) : entries = List.unmodifiable(entries),
       partnerBalances = List.unmodifiable(partnerBalances),
       compensations = List.unmodifiable(compensations),
       verifications = List.unmodifiable(verifications);

  final String campaignId;
  final String campaignName;
  final List<CashLedgerEntry> entries;
  final List<CashPartnerBalance> partnerBalances;
  final List<CashPartnerCompensation> compensations;
  final List<CashVerification> verifications;
  final int openingCents;
  final int incomeCents;
  final int expenseCents;
  final int closingCents;

  CashVerification? get verification => verifications.lastOrNull;
}
