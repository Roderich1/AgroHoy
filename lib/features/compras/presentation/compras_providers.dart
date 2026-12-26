import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../campanas/domain/campana_models.dart';
import '../data/compras_repository.dart';
import '../data/purchase_photo_store.dart';

final comprasRepositoryProvider = Provider<ComprasRepository>((ref) {
  return ComprasRepository(ref.watch(appDatabaseProvider));
});

final purchasePhotoStoreProvider = Provider<PurchasePhotoStore>((ref) {
  return PurchasePhotoStore();
});

final suppliersStreamProvider = StreamProvider.autoDispose<List<Proveedor>>((
  ref,
) {
  return ref.watch(comprasRepositoryProvider).watchSuppliers();
});

final purchaseNotesStreamProvider = StreamProvider.autoDispose
    .family<List<PurchaseNoteSummary>, String>((ref, campaignId) {
      return ref
          .watch(comprasRepositoryProvider)
          .watchPurchaseNotes(campaignId);
    });

final pendingPickupStreamProvider = StreamProvider.autoDispose
    .family<List<PurchaseLineSummary>, String>((ref, campaignId) {
      return ref
          .watch(comprasRepositoryProvider)
          .watchPendingPickup(campaignId);
    });

final returnsStreamProvider = StreamProvider.autoDispose
    .family<List<PurchaseLineSummary>, String>((ref, campaignId) {
      return ref.watch(comprasRepositoryProvider).watchReturns(campaignId);
    });

final thirdPartyReceivablesStreamProvider = StreamProvider.autoDispose
    .family<List<PurchaseLineSummary>, String>((ref, campaignId) {
      return ref
          .watch(comprasRepositoryProvider)
          .watchThirdPartyReceivables(campaignId);
    });

/// Filters active campaigns and sorts newest first deterministically.
List<Campana> selectActiveCampaignsNewestFirst(List<Campana> campaigns) {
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
    final byName = a.nombre.compareTo(b.nombre);
    if (byName != 0) {
      return byName;
    }
    return a.id.compareTo(b.id);
  });
  return List<Campana>.unmodifiable(active);
}

/// Formats [DateTime.now()] as a canonical ISO calendar date (`YYYY-MM-DD`).
String todayCanonicalIsoDate() => formatCanonicalIsoDate(DateTime.now());

/// Formats a [DateTime] as a canonical ISO calendar date (`YYYY-MM-DD`).
String formatCanonicalIsoDate(DateTime date) {
  final year = date.year.toString().padLeft(4, '0');
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

/// Human-readable Spanish label for a purchase line destination.
String purchaseDestinationLabel(String destination) {
  switch (destination) {
    case PurchaseDestinations.campanaActual:
      return 'Campaña actual';
    case PurchaseDestinations.campanaFutura:
      return 'Campaña futura';
    case PurchaseDestinations.terceroPorCobrar:
      return 'Tercero por cobrar';
    case PurchaseDestinations.siembraInoculante:
      return 'Siembra / Inoculante';
    default:
      return destination;
  }
}

/// Human-readable Spanish label for a purchase line delivery state.
String purchaseDeliveryStateLabel(String state) {
  switch (state) {
    case PurchaseDeliveryStates.recibido:
      return 'Recibido';
    case PurchaseDeliveryStates.porRecoger:
      return 'Por recoger';
    case PurchaseDeliveryStates.devuelto:
      return 'Devuelto';
    default:
      return state;
  }
}

/// Formats a scale-2 monetary amount in bolivianos without floating point.
String formatMoneyBs(int centsScale2) {
  return ScaledDecimal.format(centsScale2, scale: ScaledDecimal.centsScale);
}

/// Formats a scale-4 quantity trimming trailing decimal zeros.
String formatQuantityValue(int quantityScale4) {
  return ScaledDecimal.format(
    quantityScale4,
    scale: ScaledDecimal.quantityScale,
    trimTrailingZeros: true,
  );
}

/// Formats a scale-4 unit price or exchange rate with at least 2 decimal digits.
String formatPriceScale4(int priceScale4) {
  final trimmed = ScaledDecimal.format(
    priceScale4,
    scale: ScaledDecimal.priceScale,
    trimTrailingZeros: true,
  );
  final dotIndex = trimmed.indexOf('.');
  if (dotIndex < 0) {
    return '$trimmed.00';
  }
  final decimals = trimmed.length - dotIndex - 1;
  if (decimals == 1) {
    return '${trimmed}0';
  }
  return trimmed;
}

/// Computes the receivable subtotal in scale-2 cents for a purchase line.
int lineNetSubtotalCents(NotaCompraItem item) {
  final persisted = item.subtotalNetoBs;
  if (persisted != null) {
    return persisted;
  }
  final remaining = ScaledDecimal.safeSubtract(
    item.cantidadComprada,
    item.cantidadDevuelta,
    minValue: 0,
    maxValue: ScaledDecimal.maxQuantityScale4,
  );
  return PurchaseDraft.lineSubtotalCents(
    netQuantity: remaining,
    unitPriceBs: item.precioUnitBs,
  );
}
