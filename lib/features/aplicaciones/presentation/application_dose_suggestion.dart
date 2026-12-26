import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/field_decimal_input.dart';
import 'application_providers.dart';

typedef _DoseHistoryKey = ({String campaignId, String productId});

final _fieldDoseProvider = FutureProvider.autoDispose
    .family<int?, _DoseHistoryKey>((ref, key) {
      return ref
          .watch(appRepositoryProvider)
          .latestFieldDose(
            campaignId: key.campaignId,
            productId: key.productId,
          );
    });

class ApplicationDoseSuggestion extends ConsumerWidget {
  const ApplicationDoseSuggestion({
    super.key,
    required this.campaignId,
    required this.productId,
    required this.controller,
  });

  final String campaignId;
  final String productId;
  final TextEditingController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recent = ref
        .watch(
          _fieldDoseProvider((campaignId: campaignId, productId: productId)),
        )
        .asData
        ?.value;
    if (recent == null) return const SizedBox.shrink();
    final formatted = ScaledDecimal.format(
      recent,
      scale: ScaledDecimal.doseScale,
      trimTrailingZeros: true,
    ).replaceFirst('.', ',');
    return RecentDecimalSuggestion(
      controller: controller,
      label: 'Usar última dosis',
      formattedValue: formatted,
    );
  }
}
