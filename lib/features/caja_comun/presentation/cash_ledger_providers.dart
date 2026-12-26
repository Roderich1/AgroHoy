import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../data/cash_ledger_repository.dart';
import '../domain/cash_ledger.dart';

final cashLedgerRepositoryProvider = Provider<CashLedgerRepository>((ref) {
  return CashLedgerRepository(ref.watch(appDatabaseProvider));
});

final cashLedgerSnapshotProvider = StreamProvider.autoDispose
    .family<CashLedgerSnapshot, String>((ref, campaignId) {
      return ref.watch(cashLedgerRepositoryProvider).watchSnapshot(campaignId);
    });

final cashPartnersProvider = FutureProvider.autoDispose
    .family<List<Productor>, String>((ref, campaignId) {
      return ref.watch(cashLedgerRepositoryProvider).listPartners(campaignId);
    });

final cashCarryOriginsProvider = FutureProvider.autoDispose
    .family<List<Campana>, String>((ref, campaignId) {
      return ref
          .watch(cashLedgerRepositoryProvider)
          .listCarryOrigins(campaignId);
    });
