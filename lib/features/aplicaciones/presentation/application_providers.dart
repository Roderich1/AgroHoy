import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../campanas/domain/campana_models.dart';
import '../data/aplicaciones_repository.dart';
import '../data/campana_etapas_repository.dart';

typedef ApplicationsFilterKey = ({
  String campaignId,
  String? producerId,
  String? plotId,
  int? stageOrder,
  String? stageName,
});

/// Stable repository provider wired to the shared [appDatabaseProvider].
final appRepositoryProvider = Provider<AplicacionesRepository>((ref) {
  return AplicacionesRepository(ref.watch(appDatabaseProvider));
});

/// Repository managing per-campaign agronomic stages (`campana_etapas`).
final campanaEtapasRepositoryProvider = Provider<CampanaEtapasRepository>((ref) {
  return CampanaEtapasRepository(ref.watch(appDatabaseProvider));
});

/// Reactive ordered list of agronomic stages for a campaign.
final campanaEtapasStreamProvider = StreamProvider.autoDispose
    .family<List<CampanaEtapa>, String>((ref, campaignId) {
      return ref.watch(campanaEtapasRepositoryProvider).watchStages(campaignId);
    });

/// Reactive filtered list of field application summaries for a campaign.
final applicationsStreamProvider = StreamProvider.autoDispose
    .family<List<ApplicationSummary>, ApplicationsFilterKey>((ref, filter) {
      return ref
          .watch(appRepositoryProvider)
          .watchApplications(
            filter.campaignId,
            producerId: filter.producerId,
            plotId: filter.plotId,
            stageOrder: filter.stageOrder,
            stageName: filter.stageName,
          );
    });

/// Reactive full detail stream for a single application.
final applicationDetailProvider = StreamProvider.autoDispose
    .family<ApplicationDetail?, String>((ref, applicationId) {
      return ref.watch(appRepositoryProvider).watchDetail(applicationId);
    });

/// Filters active campaigns and sorts newest first deterministically.
List<Campana> selectActiveApplicationCampaigns(List<Campana> campaigns) {
  final active = campaigns
      .where((c) => c.estado == CampanaEstados.activa)
      .toList(growable: true);
  active.sort((a, b) {
    final byDate = b.fechaInicio.compareTo(a.fechaInicio);
    if (byDate != 0) {
      return byDate;
    }
    final byCreated = b.createdAt.compareTo(a.createdAt);
    if (byCreated != 0) {
      return byCreated;
    }
    final byName = a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase());
    if (byName != 0) {
      return byName;
    }
    return a.id.compareTo(b.id);
  });
  return List<Campana>.unmodifiable(active);
}
