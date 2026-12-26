import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../data/operating_costs_repository.dart';
import '../domain/operating_cost_models.dart';

final operatingCostsRepositoryProvider = Provider<OperatingCostsRepository>((
  ref,
) {
  return OperatingCostsRepository(ref.watch(appDatabaseProvider));
});

final operatingParticipantsProvider = StreamProvider.autoDispose
    .family<List<OperatingParticipant>, String>((ref, campaignId) {
      return ref
          .watch(operatingCostsRepositoryProvider)
          .watchParticipants(campaignId);
    });

final operatingCostEntriesProvider = StreamProvider.autoDispose
    .family<List<OperatingCostEntry>, String>((ref, campaignId) {
      return ref
          .watch(operatingCostsRepositoryProvider)
          .watchEntries(campaignId);
    });
