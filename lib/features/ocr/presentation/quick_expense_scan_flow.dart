import 'package:flutter/material.dart';

import '../../caja_comun/presentation/cash_movement_form_sheet.dart';
import '../../costos_operativos/presentation/operating_cost_form_sheet.dart';
import 'scan_queue_sheet.dart';
import 'scan_review_evidence.dart';

enum _QuickExpenseTarget { operatingCost, cashMovement }

/// Opens the private OCR scan queue for loose receipts (`quick_expense`).
/// Human confirmation is required before choosing whether to persist the
/// extraction as an operating cost or a common cash movement.
Future<void> showQuickExpenseScanQueue(
  BuildContext context, {
  required String campaignId,
}) {
  return showScanQueueSheet(
    context,
    campaignId: campaignId,
    kind: 'quick_expense',
    onReview: (reviewContext, review) async {
      final target = await showModalBottomSheet<_QuickExpenseTarget>(
        context: reviewContext,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (sheetContext) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '¿Cómo registrar este gasto?',
                  style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                ScanReviewEvidence(review: review),
                const SizedBox(height: 16),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () => Navigator.pop(
                    sheetContext,
                    _QuickExpenseTarget.operatingCost,
                  ),
                  icon: const Icon(Icons.calculate_outlined),
                  label: const Text('Guardar como Costo Operativo'),
                ),
                const SizedBox(height: 10),
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () => Navigator.pop(
                    sheetContext,
                    _QuickExpenseTarget.cashMovement,
                  ),
                  icon: const Icon(Icons.account_balance_wallet_outlined),
                  label: const Text('Guardar como Movimiento de Caja'),
                ),
              ],
            ),
          ),
        ),
      );
      if (!reviewContext.mounted || target == null) return false;
      final bool? saved;
      if (target == _QuickExpenseTarget.operatingCost) {
        saved = await showOperatingCostFormSheet(
          reviewContext,
          campaignId: campaignId,
          scanReview: review,
        );
      } else {
        saved = await showCashMovementFormSheet(
          reviewContext,
          campaignId: campaignId,
          scanReview: review,
        );
      }
      return saved ?? false;
    },
  );
}
