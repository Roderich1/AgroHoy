part of 'compras_repository.dart';

class _NormalizedHeader {
  const _NormalizedHeader({
    required this.campaignId,
    required this.supplierId,
    required this.number,
    required this.date,
    required this.currency,
    required this.exchangeRate,
    required this.declaredCents,
    required this.discountCents,
    required this.photoPath,
    required this.notes,
  });

  final String campaignId;
  final String supplierId;
  final String number;
  final String date;
  final String currency;
  final int exchangeRate;
  final int declaredCents;
  final int discountCents;
  final String? photoPath;
  final String? notes;
}

class _NormalizedLineDraft {
  const _NormalizedLineDraft({
    required this.productId,
    required this.quantity,
    required this.unitPriceOriginal,
    required this.currency,
    required this.destination,
    required this.deliveryState,
    required this.destinationCampaignId,
    required this.thirdPartyName,
    required this.notes,
  });

  final String productId;
  final int quantity;
  final int unitPriceOriginal;
  final String currency;
  final String destination;
  final String deliveryState;
  final String? destinationCampaignId;
  final String? thirdPartyName;
  final String? notes;
}

class _NotePostingState {
  const _NotePostingState({
    required this.note,
    required this.items,
    required this.isPosted,
  });

  final NotaCompra note;
  final List<NotaCompraItem> items;
  final bool isPosted;
}

class _PurchaseNoteGroupBuilder {
  _PurchaseNoteGroupBuilder({required this.note, required this.supplier});

  final NotaCompra note;
  final Proveedor supplier;
  final Map<String, NotaCompraItem> itemsById = <String, NotaCompraItem>{};
  final Set<String> searchTerms = <String>{};
}

class _PersistedNoteTotals {
  const _PersistedNoteTotals({
    required this.grossCents,
    required this.netCents,
  });

  final int grossCents;
  final int netCents;
}
