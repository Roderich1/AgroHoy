import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../data/sale_photo_store.dart';
import '../data/ventas_repository.dart';

final ventasRepositoryProvider = Provider<VentasRepository>((ref) {
  return VentasRepository(ref.watch(appDatabaseProvider));
});

final salePhotoStoreProvider = Provider<SalePhotoStore>((ref) {
  return SalePhotoStore();
});

final campaignLiquidationsProvider = StreamProvider.autoDispose
    .family<List<SaleLiquidationSummary>, String>((ref, campaignId) {
      return ref.watch(ventasRepositoryProvider).watchLiquidations(campaignId);
    });

final liquidationDetailProvider = StreamProvider.autoDispose
    .family<SaleLiquidationDetail?, String>((ref, liquidationId) {
      return ref
          .watch(ventasRepositoryProvider)
          .watchLiquidationDetail(liquidationId);
    });

final campaignProfitabilityProvider = StreamProvider.autoDispose
    .family<CampaignProfitabilityReport, String>((ref, campaignId) {
      return ref
          .watch(ventasRepositoryProvider)
          .watchCampaignProfitability(campaignId);
    });
