import 'package:flutter/foundation.dart';

import '../../../core/utils/scaled_decimal.dart';
import 'sale_audit.dart';

/// Yield anomaly classification comparing a producer's harvested yield (`TN/ha`)
/// against the campaign area-weighted average across harvested producers.
enum YieldAnomalyStatus { noHarvest, normal, anomalouslyLow, anomalouslyHigh }

/// Default threshold (`2000` bps = `20.00%`) for flagging inter-producer yield
/// variations within the same campaign.
const int defaultYieldAnomalyThresholdBps = 2000;

/// Derives exact scale-4 yield (`TN/ha`) from scale-4 kg (= scale-7 tonnes)
/// and scale-2 hectares (`100 = 1.00 ha`).
int computeYieldTonnesPerHaScale4({
  required int liquidKgScale4,
  required int hectareasScale2,
}) {
  if (hectareasScale2 <= 0) {
    return 0;
  }
  final denominator = BigInt.from(hectareasScale2) * BigInt.from(10);
  final numerator = BigInt.from(liquidKgScale4);
  final half = denominator ~/ BigInt.two;
  final BigInt rounded;
  if (numerator.isNegative) {
    rounded = -((-numerator + half) ~/ denominator);
  } else {
    rounded = (numerator + half) ~/ denominator;
  }
  if (!rounded.isValidInt) {
    throw RangeError('Yield overflow: $rounded');
  }
  return rounded.toInt();
}

/// Raw per-producer aggregates passed into [CampaignProfitabilityReport.build].
@immutable
class ProducerProfitabilityInput {
  const ProducerProfitabilityInput({
    required this.producerId,
    required this.producerName,
    required this.hectareasScale2,
    required this.tripCount,
    required this.liquidKgScale4,
    required this.grossRevenueCents,
    required this.foliarGrossCents,
    required this.foliarNetCents,
    required this.inoculantGrossCents,
    required this.inoculantNetCents,
    this.operatingCostCents = 0,
    this.seedSaleRevenueCents = 0,
    this.partnerAccountNetCents = 0,
  });

  final String producerId;
  final String producerName;
  final int hectareasScale2;
  final int tripCount;
  final int liquidKgScale4;
  final int grossRevenueCents;
  final int foliarGrossCents;
  final int foliarNetCents;
  final int inoculantGrossCents;
  final int inoculantNetCents;
  final int operatingCostCents;
  final int seedSaleRevenueCents;
  final int partnerAccountNetCents;
}

/// Per-producer comparative profitability row uniting harvest revenue and
/// input costs (foliar agrochemicals gross/net + seed-treatment inoculants).
@immutable
class ProducerProfitabilityRow {
  const ProducerProfitabilityRow({
    required this.producerId,
    required this.producerName,
    required this.hectareasScale2,
    required this.tripCount,
    required this.liquidKgScale4,
    required this.yieldTonnesPerHaScale4,
    required this.grossRevenueCents,
    required this.foliarGrossCents,
    required this.foliarNetCents,
    required this.inoculantGrossCents,
    required this.inoculantNetCents,
    required this.totalInputsGrossCents,
    required this.totalInputsNetCents,
    required this.prepaidDiscountCents,
    required this.grossMarginAfterGrossInputsCents,
    required this.cashMarginAfterNetInputsCents,
    required this.marginPerHaCents,
    required this.yieldDeviationBasisPoints,
    required this.yieldAnomalyStatus,
    this.operatingCostCents = 0,
    this.seedSaleRevenueCents = 0,
    this.partnerAccountNetCents = 0,
    int? realNetMarginCents,
  }) : realNetMarginCents =
           realNetMarginCents ??
           (grossMarginAfterGrossInputsCents +
               seedSaleRevenueCents -
               operatingCostCents);

  final String producerId;
  final String producerName;
  final int hectareasScale2;
  final int tripCount;
  final int liquidKgScale4;

  /// Scale-4 yield in metric tonnes per hectare (`25000` = `2.5000 TN/ha`).
  final int yieldTonnesPerHaScale4;
  final int grossRevenueCents;
  final int foliarGrossCents;
  final int foliarNetCents;
  final int inoculantGrossCents;
  final int inoculantNetCents;
  final int totalInputsGrossCents;
  final int totalInputsNetCents;
  final int prepaidDiscountCents;

  /// `grossRevenueCents - (foliarGrossCents + inoculantGrossCents)`.
  final int grossMarginAfterGrossInputsCents;

  /// `grossRevenueCents - (foliarNetCents + inoculantNetCents)`.
  final int cashMarginAfterNetInputsCents;

  /// Non-agrochemical operating costs allocated to this producer.
  final int operatingCostCents;

  /// Third-party seed sale revenue allocated to this producer.
  final int seedSaleRevenueCents;

  /// `grossMarginAfterGrossInputsCents + seedSaleRevenueCents - operatingCostCents`.
  final int realNetMarginCents;

  /// Claim balance from the partner account; positive is owed to the partner.
  final int partnerAccountNetCents;

  /// Production balance using only inputs that are still chargeable.
  int get campaignCashResultCents => ScaledDecimal.safeSubtract(
    ScaledDecimal.safeAdd(
      ScaledDecimal.safeSubtract(
        grossRevenueCents,
        ScaledDecimal.safeAdd(foliarNetCents, inoculantNetCents),
      ),
      seedSaleRevenueCents,
    ),
    operatingCostCents,
  );

  /// Positive is payable to the partner; negative is chargeable to the partner.
  int get netPayableTodayCents =>
      ScaledDecimal.safeAdd(campaignCashResultCents, partnerAccountNetCents);

  /// Exact scale-2 cents per hectare derived from [grossMarginAfterGrossInputsCents].
  final int marginPerHaCents;

  /// Signed basis points (`10000 = 100.00%`) vs campaign weighted yield average.
  final int? yieldDeviationBasisPoints;
  final YieldAnomalyStatus yieldAnomalyStatus;
}

/// Automatic alert highlighting anomalous yield variation for one producer.
@immutable
class YieldAnomalyAlert {
  const YieldAnomalyAlert({
    required this.producerId,
    required this.producerName,
    required this.status,
    required this.producerYieldScale4,
    required this.campaignAverageYieldScale4,
    required this.deviationBasisPoints,
    required this.message,
  });

  final String producerId;
  final String producerName;
  final YieldAnomalyStatus status;
  final int producerYieldScale4;
  final int campaignAverageYieldScale4;
  final int deviationBasisPoints;
  final String message;
}

/// Campaign-level profitability report and yield anomaly summary across N producers.
@immutable
class CampaignProfitabilityReport {
  const CampaignProfitabilityReport({
    required this.campaignId,
    required this.rows,
    required this.yieldAlerts,
    required this.totalHectareasScale2,
    required this.totalLiquidKgScale4,
    required this.campaignAverageYieldScale4,
    required this.totalGrossRevenueCents,
    required this.totalFoliarGrossCents,
    required this.totalFoliarNetCents,
    required this.totalInoculantGrossCents,
    required this.totalInoculantNetCents,
    required this.totalGrossMarginCents,
    required this.totalCashMarginCents,
    this.totalOperatingCostCents = 0,
    this.totalSeedSaleRevenueCents = 0,
    int? totalRealNetMarginCents,
  }) : totalRealNetMarginCents =
           totalRealNetMarginCents ??
           (totalGrossMarginCents +
               totalSeedSaleRevenueCents -
               totalOperatingCostCents);

  final String campaignId;
  final List<ProducerProfitabilityRow> rows;
  final List<YieldAnomalyAlert> yieldAlerts;
  final int totalHectareasScale2;
  final int totalLiquidKgScale4;
  final int campaignAverageYieldScale4;
  final int totalGrossRevenueCents;
  final int totalFoliarGrossCents;
  final int totalFoliarNetCents;
  final int totalInoculantGrossCents;
  final int totalInoculantNetCents;
  final int totalGrossMarginCents;
  final int totalCashMarginCents;
  final int totalOperatingCostCents;
  final int totalSeedSaleRevenueCents;
  final int totalRealNetMarginCents;

  factory CampaignProfitabilityReport.build({
    required String campaignId,
    required List<ProducerProfitabilityInput> inputs,
    int anomalyThresholdBps = defaultYieldAnomalyThresholdBps,
  }) {
    if (anomalyThresholdBps <= 0) {
      throw ArgumentError.value(
        anomalyThresholdBps,
        'anomalyThresholdBps',
        'Must be positive',
      );
    }

    var totalHa = 0;
    var totalKg = 0;
    var harvestedHa = 0;
    var harvestedKg = 0;
    var harvestedProducerCount = 0;
    var totalRevenue = 0;
    var totalFoliarGross = 0;
    var totalFoliarNet = 0;
    var totalInocGross = 0;
    var totalInocNet = 0;
    var totalOperatingCost = 0;
    var totalSeedSaleRevenue = 0;

    for (final input in inputs) {
      totalHa = ScaledDecimal.safeAdd(
        totalHa,
        input.hectareasScale2,
        minValue: 0,
        maxValue: ScaledDecimal.maxAreaScale2,
      );
      totalKg = ScaledDecimal.safeAdd(
        totalKg,
        input.liquidKgScale4,
        minValue: -ScaledDecimal.maxQuantityScale4,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
      if (input.liquidKgScale4 > 0 && input.hectareasScale2 > 0) {
        harvestedProducerCount++;
        harvestedHa = ScaledDecimal.safeAdd(
          harvestedHa,
          input.hectareasScale2,
          minValue: 0,
          maxValue: ScaledDecimal.maxAreaScale2,
        );
        harvestedKg = ScaledDecimal.safeAdd(
          harvestedKg,
          input.liquidKgScale4,
          minValue: 0,
          maxValue: ScaledDecimal.maxQuantityScale4,
        );
      }
      totalRevenue = ScaledDecimal.safeAdd(
        totalRevenue,
        input.grossRevenueCents,
        minValue: -ScaledDecimal.maxCentsScale2,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      totalFoliarGross = ScaledDecimal.safeAdd(
        totalFoliarGross,
        input.foliarGrossCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      totalFoliarNet = ScaledDecimal.safeAdd(
        totalFoliarNet,
        input.foliarNetCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      totalInocGross = ScaledDecimal.safeAdd(
        totalInocGross,
        input.inoculantGrossCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      totalInocNet = ScaledDecimal.safeAdd(
        totalInocNet,
        input.inoculantNetCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      totalOperatingCost = ScaledDecimal.safeAdd(
        totalOperatingCost,
        input.operatingCostCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      totalSeedSaleRevenue = ScaledDecimal.safeAdd(
        totalSeedSaleRevenue,
        input.seedSaleRevenueCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
    }

    final avgYieldScale4 = harvestedHa > 0
        ? computeYieldTonnesPerHaScale4(
            liquidKgScale4: harvestedKg,
            hectareasScale2: harvestedHa,
          )
        : 0;

    final rows = <ProducerProfitabilityRow>[];
    final alerts = <YieldAnomalyAlert>[];

    for (final input in inputs) {
      final yieldScale4 = computeYieldTonnesPerHaScale4(
        liquidKgScale4: input.liquidKgScale4,
        hectareasScale2: input.hectareasScale2,
      );
      final totalInputsGross = ScaledDecimal.safeAdd(
        input.foliarGrossCents,
        input.inoculantGrossCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      final totalInputsNet = ScaledDecimal.safeAdd(
        input.foliarNetCents,
        input.inoculantNetCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      final prepaidDiscount = ScaledDecimal.safeSubtract(
        totalInputsGross,
        totalInputsNet,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      final grossMargin = ScaledDecimal.safeSubtract(
        input.grossRevenueCents,
        totalInputsGross,
        minValue: -ScaledDecimal.maxCentsScale2,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      final cashMargin = ScaledDecimal.safeSubtract(
        input.grossRevenueCents,
        totalInputsNet,
        minValue: -ScaledDecimal.maxCentsScale2,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      final realNetMargin = ScaledDecimal.safeSubtract(
        ScaledDecimal.safeAdd(
          grossMargin,
          input.seedSaleRevenueCents,
          minValue: -ScaledDecimal.maxCentsScale2,
          maxValue: ScaledDecimal.maxCentsScale2,
        ),
        input.operatingCostCents,
        minValue: -ScaledDecimal.maxCentsScale2,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      final marginPerHa = _marginPerHaCents(
        marginCents: grossMargin,
        hectareasScale2: input.hectareasScale2,
      );

      final int? deviationBps;
      final YieldAnomalyStatus anomalyStatus;
      if (input.liquidKgScale4 <= 0) {
        deviationBps = null;
        anomalyStatus = YieldAnomalyStatus.noHarvest;
      } else if (harvestedProducerCount < 2 || avgYieldScale4 <= 0) {
        deviationBps = null;
        anomalyStatus = YieldAnomalyStatus.normal;
      } else {
        deviationBps = _computeDeviationBps(
          value: yieldScale4,
          baseline: avgYieldScale4,
        );
        if (deviationBps <= -anomalyThresholdBps) {
          anomalyStatus = YieldAnomalyStatus.anomalouslyLow;
        } else if (deviationBps >= anomalyThresholdBps) {
          anomalyStatus = YieldAnomalyStatus.anomalouslyHigh;
        } else {
          anomalyStatus = YieldAnomalyStatus.normal;
        }
      }

      if (anomalyStatus == YieldAnomalyStatus.anomalouslyLow ||
          anomalyStatus == YieldAnomalyStatus.anomalouslyHigh) {
        final bpsVal = deviationBps!;
        final pctText = ScaledDecimal.format(bpsVal.abs(), scale: 2);
        final direction = anomalyStatus == YieldAnomalyStatus.anomalouslyLow
            ? 'por debajo'
            : 'por encima';
        alerts.add(
          YieldAnomalyAlert(
            producerId: input.producerId,
            producerName: input.producerName,
            status: anomalyStatus,
            producerYieldScale4: yieldScale4,
            campaignAverageYieldScale4: avgYieldScale4,
            deviationBasisPoints: bpsVal,
            message:
                '${input.producerName}: ${ScaledDecimal.formatYieldTonnesPerHa(yieldScale4)} TN/ha '
                '($pctText% $direction del promedio ${ScaledDecimal.formatYieldTonnesPerHa(avgYieldScale4)} TN/ha).',
          ),
        );
      }

      rows.add(
        ProducerProfitabilityRow(
          producerId: input.producerId,
          producerName: input.producerName,
          hectareasScale2: input.hectareasScale2,
          tripCount: input.tripCount,
          liquidKgScale4: input.liquidKgScale4,
          yieldTonnesPerHaScale4: yieldScale4,
          grossRevenueCents: input.grossRevenueCents,
          foliarGrossCents: input.foliarGrossCents,
          foliarNetCents: input.foliarNetCents,
          inoculantGrossCents: input.inoculantGrossCents,
          inoculantNetCents: input.inoculantNetCents,
          totalInputsGrossCents: totalInputsGross,
          totalInputsNetCents: totalInputsNet,
          prepaidDiscountCents: prepaidDiscount,
          grossMarginAfterGrossInputsCents: grossMargin,
          cashMarginAfterNetInputsCents: cashMargin,
          operatingCostCents: input.operatingCostCents,
          seedSaleRevenueCents: input.seedSaleRevenueCents,
          partnerAccountNetCents: input.partnerAccountNetCents,
          realNetMarginCents: realNetMargin,
          marginPerHaCents: marginPerHa,
          yieldDeviationBasisPoints: deviationBps,
          yieldAnomalyStatus: anomalyStatus,
        ),
      );
    }

    final totalGrossInputs = ScaledDecimal.safeAdd(
      totalFoliarGross,
      totalInocGross,
      minValue: 0,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    final totalNetInputs = ScaledDecimal.safeAdd(
      totalFoliarNet,
      totalInocNet,
      minValue: 0,
      maxValue: ScaledDecimal.maxCentsScale2,
    );

    final totalGrossMargin = ScaledDecimal.safeSubtract(
      totalRevenue,
      totalGrossInputs,
      minValue: -ScaledDecimal.maxCentsScale2,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    final totalCashMargin = ScaledDecimal.safeSubtract(
      totalRevenue,
      totalNetInputs,
      minValue: -ScaledDecimal.maxCentsScale2,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    final totalRealNetMargin = ScaledDecimal.safeSubtract(
      ScaledDecimal.safeAdd(
        totalGrossMargin,
        totalSeedSaleRevenue,
        minValue: -ScaledDecimal.maxCentsScale2,
        maxValue: ScaledDecimal.maxCentsScale2,
      ),
      totalOperatingCost,
      minValue: -ScaledDecimal.maxCentsScale2,
      maxValue: ScaledDecimal.maxCentsScale2,
    );

    return CampaignProfitabilityReport(
      campaignId: campaignId,
      rows: List<ProducerProfitabilityRow>.unmodifiable(rows),
      yieldAlerts: List<YieldAnomalyAlert>.unmodifiable(alerts),
      totalHectareasScale2: totalHa,
      totalLiquidKgScale4: totalKg,
      campaignAverageYieldScale4: avgYieldScale4,
      totalGrossRevenueCents: totalRevenue,
      totalFoliarGrossCents: totalFoliarGross,
      totalFoliarNetCents: totalFoliarNet,
      totalInoculantGrossCents: totalInocGross,
      totalInoculantNetCents: totalInocNet,
      totalGrossMarginCents: totalGrossMargin,
      totalCashMarginCents: totalCashMargin,
      totalOperatingCostCents: totalOperatingCost,
      totalSeedSaleRevenueCents: totalSeedSaleRevenue,
      totalRealNetMarginCents: totalRealNetMargin,
    );
  }

  /// Helper exposing formatted tonnes string for UI convenience.
  String formatTotalTonnes({int decimals = 3}) =>
      formatTonnesFromKgScale4(totalLiquidKgScale4, decimals: decimals);

  static int _marginPerHaCents({
    required int marginCents,
    required int hectareasScale2,
  }) {
    if (hectareasScale2 <= 0 || marginCents == 0) {
      return 0;
    }
    final numerator = BigInt.from(marginCents) * BigInt.from(100);
    final denominator = BigInt.from(hectareasScale2);
    final half = denominator ~/ BigInt.two;
    final BigInt rounded = numerator.isNegative
        ? -((-numerator + half) ~/ denominator)
        : (numerator + half) ~/ denominator;
    if (!rounded.isValidInt) {
      throw RangeError('Margin per ha overflow: $rounded');
    }
    return rounded.toInt();
  }

  static int _computeDeviationBps({required int value, required int baseline}) {
    final numerator = BigInt.from(value - baseline) * BigInt.from(10000);
    final denominator = BigInt.from(baseline);
    final half = denominator ~/ BigInt.two;
    final BigInt rounded = numerator.isNegative
        ? -((-numerator + half) ~/ denominator)
        : (numerator + half) ~/ denominator;
    if (!rounded.isValidInt) {
      throw RangeError('Yield deviation bps overflow: $rounded');
    }
    return rounded.toInt();
  }
}
