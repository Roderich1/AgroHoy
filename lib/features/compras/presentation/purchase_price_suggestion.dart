import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/field_decimal_input.dart';
import 'compras_providers.dart';

typedef _PriceHistoryKey = ({
  String campaignId,
  String productId,
  String currency,
});

final _purchaseUnitPriceProvider = FutureProvider.autoDispose
    .family<int?, _PriceHistoryKey>((ref, key) {
      return ref
          .watch(comprasRepositoryProvider)
          .latestPurchaseUnitPrice(
            campaignId: key.campaignId,
            productId: key.productId,
            currency: key.currency,
          );
    });

class PurchasePriceSuggestion extends ConsumerWidget {
  const PurchasePriceSuggestion({
    super.key,
    required this.campaignId,
    required this.productId,
    required this.currency,
    required this.controller,
  });

  final String campaignId;
  final String productId;
  final String currency;
  final TextEditingController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recent = ref
        .watch(
          _purchaseUnitPriceProvider((
            campaignId: campaignId,
            productId: productId,
            currency: currency,
          )),
        )
        .asData
        ?.value;
    if (recent == null) return const SizedBox.shrink();
    final formatted = ScaledDecimal.format(
      recent,
      scale: ScaledDecimal.priceScale,
      trimTrailingZeros: true,
    ).replaceFirst('.', ',');
    return RecentDecimalSuggestion(
      controller: controller,
      label: 'Usar último precio',
      formattedValue: formatted,
    );
  }
}
