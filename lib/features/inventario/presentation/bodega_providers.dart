import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../campanas/domain/campana_models.dart';
import '../data/inventario_repository.dart';
import '../data/pending_shortages_repository.dart';
import '../domain/kardex_movement_detail.dart';

export '../domain/kardex_movement_detail.dart';

typedef KardexFilterKey = ({
  String campaignId,
  String? productId,
  String? type,
});

typedef EnrichedKardexFilterKey = ({
  String campaignId,
  String? productId,
  String? type,
  bool includeTechnicalMarkers,
});

final inventarioRepositoryProvider = Provider<InventarioRepository>((ref) {
  return InventarioRepository(ref.watch(appDatabaseProvider));
});

final pendingShortagesRepositoryProvider = Provider<PendingShortagesRepository>(
  (ref) {
    return PendingShortagesRepository(ref.watch(appDatabaseProvider));
  },
);

final stockLayersProvider = StreamProvider.autoDispose
    .family<List<LoteStock>, String>((ref, campaignId) {
      return ref
          .watch(inventarioRepositoryProvider)
          .watchStockLayers(campaignId);
    });

final recentCampaignProductIdsProvider = StreamProvider.autoDispose
    .family<List<String>, String>((ref, campaignId) {
      return ref
          .watch(inventarioRepositoryProvider)
          .watchRecentCampaignProductIds(campaignId);
    });

final pendingShortagesProvider = StreamProvider.autoDispose
    .family<List<PendingShortage>, String>((ref, campaignId) {
      return ref
          .watch(pendingShortagesRepositoryProvider)
          .watchByProduct(campaignId);
    });

final kardexStreamProvider = StreamProvider.autoDispose
    .family<List<MovimientoKardex>, KardexFilterKey>((ref, filter) {
      return ref
          .watch(inventarioRepositoryProvider)
          .watchKardex(
            filter.campaignId,
            productId: filter.productId,
            type: filter.type,
          );
    });

final enrichedKardexStreamProvider = StreamProvider.autoDispose
    .family<List<KardexMovementDetail>, EnrichedKardexFilterKey>((
      ref,
      filter,
    ) {
      return ref
          .watch(inventarioRepositoryProvider)
          .watchEnrichedKardex(
            filter.campaignId,
            productId: filter.productId,
            type: filter.type,
            includeTechnicalMarkers: filter.includeTechnicalMarkers,
          );
    });

/// Filters active campaigns and sorts them deterministically with the newest first.
List<Campana> selectActiveCampaigns(List<Campana> campaigns) {
  final active = campaigns
      .where((c) => c.estado == CampanaEstados.activa)
      .toList();
  active.sort((a, b) {
    final startCmp = b.fechaInicio.compareTo(a.fechaInicio);
    if (startCmp != 0) {
      return startCmp;
    }
    final createdCmp = b.createdAt.compareTo(a.createdAt);
    if (createdCmp != 0) {
      return createdCmp;
    }
    final nameCmp = a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase());
    if (nameCmp != 0) {
      return nameCmp;
    }
    return a.id.compareTo(b.id);
  });
  return List<Campana>.unmodifiable(active);
}

/// Formats a scale-4 quantity without losing decimal precision.
String formatScaledQuantity(int quantityScale4, {String? unit}) {
  final formatted = ScaledDecimal.format(
    quantityScale4,
    scale: ScaledDecimal.quantityScale,
    trimTrailingZeros: true,
  );
  if (unit == null || unit.isEmpty) {
    return formatted;
  }
  return '$formatted $unit';
}

/// Formats a signed scale-4 quantity with an explicit '+' prefix for entries.
String formatSignedQuantity(int quantityScale4, {String? unit}) {
  final base = formatScaledQuantity(quantityScale4, unit: unit);
  return quantityScale4 > 0 ? '+$base' : base;
}

/// Formats a scale-4 unit cost in Bs, keeping at least 2 decimal places while
/// preserving up to 4 exact decimals when present.
String formatUnitCostBs(int priceScale4) {
  final formatted = ScaledDecimal.format(
    priceScale4,
    scale: ScaledDecimal.priceScale,
    trimTrailingZeros: true,
  );
  final dotIndex = formatted.indexOf('.');
  if (dotIndex == -1) {
    return '$formatted.00';
  }
  final decimals = formatted.length - dotIndex - 1;
  return decimals == 1 ? '${formatted}0' : formatted;
}

/// Formats scale-2 monetary cents in Bs.
String formatCentsBs(int centsScale2) {
  return ScaledDecimal.format(centsScale2, scale: ScaledDecimal.centsScale);
}

/// Computes exact scale-2 value in cents across active stock layers.
int computeLayersTotalCents(Iterable<LoteStock> layers) {
  var totalScale8 = BigInt.zero;
  for (final lot in layers) {
    totalScale8 +=
        BigInt.from(lot.cantidadDisponible) * BigInt.from(lot.costoUnitBs);
  }
  return ScaledDecimal.rescaleBigInt(
    totalScale8,
    fromScale: ScaledDecimal.quantityScale + ScaledDecimal.priceScale,
    toScale: ScaledDecimal.centsScale,
    minValue: 0,
    maxValue: ScaledDecimal.maxCentsScale2,
  );
}

/// Formats UTC microsecond timestamps into local `YYYY-MM-DD HH:mm`.
String formatKardexTimestamp(int microsUtc) {
  final local = DateTime.fromMicrosecondsSinceEpoch(
    microsUtc,
    isUtc: true,
  ).toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$y-$m-$d $hh:$mm';
}

/// Neutral Spanish labels for `movimientos_kardex.tipo`.
String kardexMovementTypeLabel(String tipo) {
  switch (tipo) {
    case KardexMovementTypes.saldoInicial:
      return 'Saldo inicial';
    case KardexMovementTypes.compra:
      return 'Compra';
    case KardexMovementTypes.devolucion:
      return 'Devolución';
    case KardexMovementTypes.aplicacion:
      return 'Aplicación';
    case KardexMovementTypes.prestamoTercero:
      return 'Préstamo a tercero';
    case KardexMovementTypes.ajusteConteo:
      return 'Ajuste por conteo';
    default:
      return tipo;
  }
}
