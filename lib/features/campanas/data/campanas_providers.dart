import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../domain/campana_models.dart';
import 'campanas_repository.dart';

final campanasRepositoryProvider = Provider<CampanasRepository>((ref) {
  return CampanasRepository(ref.watch(appDatabaseProvider));
});

final campanasStreamProvider = StreamProvider.autoDispose
    .family<List<Campana>, String>((ref, query) {
      return ref.watch(campanasRepositoryProvider).watchCampanas(query: query);
    });

final productoresStreamProvider = StreamProvider.autoDispose
    .family<List<Productor>, String>((ref, query) {
      return ref
          .watch(campanasRepositoryProvider)
          .watchProductores(query: query);
    });

final lotesStreamProvider = StreamProvider.autoDispose
    .family<List<PlotWithRelations>, String>((ref, query) {
      return ref.watch(campanasRepositoryProvider).watchLotes(query: query);
    });

/// Global active campaign selection shared across all campaign-scoped screens.
class SelectedCampaignNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? campaignId) {
    final normalized = campaignId?.trim();
    state = (normalized == null || normalized.isEmpty) ? null : normalized;
  }
}

final selectedCampaignIdProvider =
    NotifierProvider<SelectedCampaignNotifier, String?>(
      SelectedCampaignNotifier.new,
    );

/// Resolves the preferred campaign inside [candidates], falling back to the
/// first `ACTIVA` campaign or `candidates.first` when unavailable.
Campana? resolveSelectedCampaign(
  List<Campana> candidates,
  String? preferredId,
) {
  if (candidates.isEmpty) {
    return null;
  }
  final target = preferredId?.trim();
  if (target != null && target.isNotEmpty) {
    for (final campaign in candidates) {
      if (campaign.id == target) {
        return campaign;
      }
    }
  }
  for (final campaign in candidates) {
    if (campaign.estado == CampanaEstados.activa) {
      return campaign;
    }
  }
  return candidates.first;
}
