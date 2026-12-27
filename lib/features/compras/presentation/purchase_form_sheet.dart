import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/collapsible_details_section.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/dirty_form_guard.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../../core/widgets/field_decimal_input.dart';
import '../../../core/widgets/field_feedback.dart';
import '../../../core/widgets/photo_viewer_dialog.dart';
import '../../../core/widgets/status_badge.dart';
import '../../apuntes/domain/field_note_models.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../catalogo/data/catalogo_providers.dart';
import '../../catalogo/domain/catalogo_models.dart';
import '../../ocr/data/product_alias_matcher.dart';
import '../../ocr/presentation/scan_queue_sheet.dart';
import '../../ocr/presentation/scan_review_evidence.dart';
import '../data/compras_repository.dart';
import 'compras_providers.dart';
import 'purchase_detail_sheet.dart';
import 'purchase_item_editor_sheet.dart';
import 'supplier_management_sheet.dart';

part 'purchase_line_editor_card.dart';

/// Immutable line item used by [PurchaseRepeatTemplate] when cloning a
/// previous purchase note into a fresh draft.
class PurchaseRepeatItemTemplate {
  const PurchaseRepeatItemTemplate({
    required this.product,
    required this.quantity,
    required this.unitPriceOriginal,
    required this.currency,
    required this.destination,
    this.thirdPartyName = '',
    this.futureCampaignId,
    required this.deliveryState,
    this.notes = '',
  });

  final Producto product;
  final int quantity;
  final int unitPriceOriginal;
  final String currency;
  final String destination;
  final String thirdPartyName;
  final String? futureCampaignId;
  final String deliveryState;
  final String notes;
}

/// Immutable template built from an existing purchase note to open
/// [PurchaseFormSheet] prefilled with supplier, rates, discount, and items.
class PurchaseRepeatTemplate {
  const PurchaseRepeatTemplate({
    required this.supplierId,
    required this.currency,
    required this.exchangeRateScale4,
    required this.discountCents,
    required this.items,
  });

  final String supplierId;
  final String currency;
  final int exchangeRateScale4;
  final int discountCents;
  final List<PurchaseRepeatItemTemplate> items;
}

/// Opens the quick purchase creation sheet for [campaign].
Future<bool> showPurchaseFormSheet(
  BuildContext context, {
  required Campana campaign,
  QueuedScanReview? scanReview,
  FieldNotePrefill? fieldNotePrefill,
  PurchaseRepeatTemplate? repeatFrom,
  String? initialSupplierId,
  Producto? initialProduct,
  String? initialQuantityText,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final rootNav =
      Navigator.maybeOf(context, rootNavigator: true) ??
      Navigator.maybeOf(context);
  final container = ProviderScope.containerOf(context, listen: false);
  final result =
      await showModalBottomSheet<
        ({String noteId, bool hasDiscrepancy, PurchaseNoteSummary? summary})?
      >(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => PurchaseFormSheet(
          campaign: campaign,
          scanReview: scanReview,
          fieldNotePrefill: fieldNotePrefill,
          repeatFrom: repeatFrom,
          initialSupplierId: initialSupplierId,
          initialProduct: initialProduct,
          initialQuantityText: initialQuantityText,
        ),
      );
  if (result != null && messenger != null && messenger.mounted) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 5),
          content: Text(
            result.hasDiscrepancy
                ? 'Nota guardada con alerta de discrepancia (> 0.50 Bs).'
                : 'Nota de compra guardada.',
          ),
          action: SnackBarAction(
            label: 'Ver',
            onPressed: () async {
              final match =
                  result.summary ??
                  await container
                      .read(comprasRepositoryProvider)
                      .getPurchaseNoteSummary(result.noteId);
              if (match != null && rootNav != null && rootNav.mounted) {
                final navCtx = rootNav.context;
                if (navCtx.mounted) {
                  await showPurchaseDetailSheet(navCtx, summary: match);
                }
              }
            },
          ),
        ),
      );
  }
  return result != null;
}

class PurchaseFormSheet extends ConsumerStatefulWidget {
  const PurchaseFormSheet({
    super.key,
    required this.campaign,
    this.scanReview,
    this.fieldNotePrefill,
    this.repeatFrom,
    this.initialSupplierId,
    this.initialProduct,
    this.initialQuantityText,
  });

  final Campana campaign;
  final QueuedScanReview? scanReview;
  final FieldNotePrefill? fieldNotePrefill;
  final PurchaseRepeatTemplate? repeatFrom;
  final String? initialSupplierId;
  final Producto? initialProduct;
  final String? initialQuantityText;

  @override
  ConsumerState<PurchaseFormSheet> createState() => _PurchaseFormSheetState();
}

class _PurchaseFormSheetState extends ConsumerState<PurchaseFormSheet> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _numberController = TextEditingController();
  late final TextEditingController _dateController;
  final TextEditingController _exchangeRateController = TextEditingController(
    text: '6.96',
  );
  final TextEditingController _declaredController = TextEditingController();
  final TextEditingController _discountController = TextEditingController(
    text: '0.00',
  );
  final TextEditingController _notesController = TextEditingController();

  final List<PurchaseItemDraftData> _lines = <PurchaseItemDraftData>[];

  String? _selectedSupplierId;
  String _currency = PurchaseCurrencies.bob;
  XFile? _pendingPhoto;
  bool _isSaving = false;
  bool _allowPop = false;
  bool _registerInCashLedger = false;
  bool _isPickingPhoto = false;
  bool _confirmedScanRouting = false;
  bool _headerCollapsed = false;
  String? _errorMessage;

  late String? _initialSupplierId;
  late final String _initialDate;
  late final String _initialNumber;
  late final String _initialCurrency;
  late String _initialExchangeRate;
  late final String _initialDeclared;
  late final String _initialDiscount;
  late final String _initialNotes;
  late String _initialLinesSignature;
  bool _exchangeRateUserEdited = false;
  bool _applyingAutoExchangeRate = false;
  int? _scannedUsdTotalCents;
  bool _autoMatchedSupplier = false;
  bool _supplierUserEdited = false;
  bool _autoMatchedProducts = false;
  bool _linesUserEdited = false;
  bool _autoMatchScheduled = false;

  String _computeLinesSignature() => _lines
      .map(
        (l) =>
            '${l.selectedProduct?.id ?? ''}:${l.quantityText}:${l.priceText}:${l.currency}:${l.destination}:${l.deliveryState}:${l.destinationCampaignId ?? ''}:${l.thirdPartyName}:${l.notes}',
      )
      .join('|');

  bool get _isDirty =>
      _selectedSupplierId != _initialSupplierId ||
      _numberController.text != _initialNumber ||
      _dateController.text != _initialDate ||
      _currency != _initialCurrency ||
      _exchangeRateController.text != _initialExchangeRate ||
      _declaredController.text != _initialDeclared ||
      _discountController.text != _initialDiscount ||
      _notesController.text != _initialNotes ||
      _pendingPhoto != null ||
      _registerInCashLedger ||
      _computeLinesSignature() != _initialLinesSignature;

  bool _lastKnownDirty = false;

  void _syncDirtyState() {
    final current = _isDirty;
    if (current != _lastKnownDirty && mounted) {
      setState(() => _lastKnownDirty = current);
    }
  }

  @override
  void initState() {
    super.initState();
    _dateController = TextEditingController(text: todayCanonicalIsoDate());
    final extraction = widget.scanReview?.extraction;
    if (extraction != null) {
      final header = extraction.header;
      _numberController.text = header['number'] ?? '';
      _dateController.text = header['date'] ?? '';
      final currency = header['currency'];
      if (currency == PurchaseCurrencies.usd ||
          currency == PurchaseCurrencies.bob) {
        _currency = currency!;
      }
      _exchangeRateController.text = header['exchangeRate'] ?? '';
      final declared = ScaledDecimal.tryParse(
        header['total'] ?? '',
        scale: ScaledDecimal.centsScale,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      if (declared != null && currency == PurchaseCurrencies.bob) {
        _declaredController.text = ScaledDecimal.format(
          declared,
          scale: ScaledDecimal.centsScale,
        );
      } else if (declared != null && currency == PurchaseCurrencies.usd) {
        if (declared > 0) {
          _scannedUsdTotalCents = declared;
        }
        final rate = ScaledDecimal.tryParse(
          header['exchangeRate'] ?? '',
          scale: ScaledDecimal.priceScale,
          minValue: 1,
          maxValue: ScaledDecimal.maxPriceScale4,
        );
        if (rate != null) {
          try {
            final bob = ScaledDecimal.rescaleBigInt(
              BigInt.from(declared) * BigInt.from(rate),
              fromScale: ScaledDecimal.centsScale + ScaledDecimal.priceScale,
              toScale: ScaledDecimal.centsScale,
              maxValue: ScaledDecimal.maxCentsScale2,
            );
            _declaredController.text = ScaledDecimal.format(
              bob,
              scale: ScaledDecimal.centsScale,
            );
          } on ArgumentError {
            // Leave the mandatory field empty rather than guessing.
          }
        }
      }
      _notesController.text = header['notes'] ?? '';
      for (var i = 0; i < extraction.lines.length; i++) {
        final row = extraction.lines[i];
        final rawLineCurrency = row['currency'];
        final lineCurrency =
            (rawLineCurrency == PurchaseCurrencies.usd ||
                rawLineCurrency == PurchaseCurrencies.bob)
            ? rawLineCurrency!
            : _currency;
        final rawSubtotal = row['subtotal']?.trim();
        _lines.add(
          PurchaseItemDraftData(
            readName: row['label'],
            readNotes: row['notes'],
            readSubtotalText: (rawSubtotal == null || rawSubtotal.isEmpty)
                ? null
                : rawSubtotal,
            ocrWarnings: ScanReviewEvidence.lineWarnings(extraction, i),
            quantityText: row['quantity'] ?? '',
            priceText: row['unitPrice'] ?? '',
            currency: lineCurrency,
            deliveryState: PurchaseDeliveryStates.porRecoger,
          ),
        );
      }
    }
    final notePrefill = widget.fieldNotePrefill;
    if (notePrefill != null) {
      _dateController.text = notePrefill.date;
      _notesController.text = notePrefill.note;
      final estimated = notePrefill.estimatedAmountCents;
      if (estimated != null) {
        _declaredController.text = ScaledDecimal.format(
          estimated,
          scale: ScaledDecimal.centsScale,
        );
      }
    }
    final repeat = widget.repeatFrom;
    if (repeat != null) {
      _selectedSupplierId = repeat.supplierId;
      _currency =
          (repeat.currency == PurchaseCurrencies.usd ||
              repeat.currency == PurchaseCurrencies.bob)
          ? repeat.currency
          : PurchaseCurrencies.bob;
      if (repeat.exchangeRateScale4 > 0) {
        _exchangeRateController.text = ScaledDecimal.format(
          repeat.exchangeRateScale4,
          scale: ScaledDecimal.priceScale,
          trimTrailingZeros: true,
        );
      }
      _discountController.text = ScaledDecimal.format(
        repeat.discountCents,
        scale: ScaledDecimal.centsScale,
      );
      _dateController.text = todayCanonicalIsoDate();
      _numberController.text = '';
      _pendingPhoto = null;
      for (final item in repeat.items) {
        final safeDelivery =
            item.deliveryState == PurchaseDeliveryStates.devuelto
            ? PurchaseDeliveryStates.recibido
            : item.deliveryState;
        _lines.add(
          PurchaseItemDraftData(
            selectedProduct: item.product,
            quantityText: formatQuantityValue(item.quantity),
            priceText: ScaledDecimal.format(
              item.unitPriceOriginal,
              scale: ScaledDecimal.priceScale,
              trimTrailingZeros: true,
            ),
            currency: item.currency,
            destination: item.destination,
            deliveryState: safeDelivery,
            destinationCampaignId: item.futureCampaignId,
            thirdPartyName: item.thirdPartyName,
            notes: item.notes,
          ),
        );
      }
    }
    final requestedSupplierId = widget.initialSupplierId?.trim();
    if (requestedSupplierId != null &&
        requestedSupplierId.isNotEmpty &&
        _selectedSupplierId == null) {
      _selectedSupplierId = requestedSupplierId;
      _supplierUserEdited = true;
    }
    final requestedProduct = widget.initialProduct;
    if (requestedProduct != null && _lines.isEmpty) {
      _lines.add(
        PurchaseItemDraftData(
          selectedProduct: requestedProduct,
          quantityText: widget.initialQuantityText?.trim() ?? '',
          currency: _currency,
          deliveryState: PurchaseDeliveryStates.porRecoger,
        ),
      );
      _linesUserEdited = true;
    }
    _initialSupplierId = _selectedSupplierId;
    _initialDate = _dateController.text;
    _initialNumber = _numberController.text;
    _initialCurrency = _currency;
    _initialExchangeRate = _exchangeRateController.text;
    _initialDeclared = _declaredController.text;
    _initialDiscount = _discountController.text;
    _initialNotes = _notesController.text;
    _initialLinesSignature = _computeLinesSignature();
    _numberController.addListener(_syncDirtyState);
    _dateController.addListener(_syncDirtyState);
    _notesController.addListener(_syncDirtyState);
    _exchangeRateController.addListener(_onExchangeRateChanged);
    _declaredController.addListener(_onPreviewInputChanged);
    _discountController.addListener(_onPreviewInputChanged);
    final scannedUsdMissingRate =
        widget.scanReview != null &&
        _currency == PurchaseCurrencies.usd &&
        (extraction?.header['exchangeRate']?.trim().isEmpty ?? true);
    if ((widget.scanReview == null && widget.repeatFrom == null) ||
        scannedUsdMissingRate) {
      _loadLatestUsdExchangeRate();
    }
  }

  void _onExchangeRateChanged() {
    if (!_applyingAutoExchangeRate &&
        _exchangeRateController.text != _initialExchangeRate) {
      _exchangeRateUserEdited = true;
    }
    _onPreviewInputChanged();
  }

  Future<void> _loadLatestUsdExchangeRate() async {
    try {
      final rate = await ref
          .read(comprasRepositoryProvider)
          .latestUsdExchangeRate(widget.campaign.id);
      if (!mounted ||
          rate == null ||
          rate <= 0 ||
          _exchangeRateUserEdited) {
        return;
      }
      final formatted = ScaledDecimal.format(
        rate,
        scale: ScaledDecimal.priceScale,
        trimTrailingZeros: true,
      );
      _applyingAutoExchangeRate = true;
      try {
        _exchangeRateController.text = formatted;
        _initialExchangeRate = formatted;
      } finally {
        _applyingAutoExchangeRate = false;
      }
      setState(() {});
    } catch (_) {
      // Keep default TC if lookup fails.
    }
  }

  void _onPreviewInputChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _numberController.removeListener(_syncDirtyState);
    _dateController.removeListener(_syncDirtyState);
    _notesController.removeListener(_syncDirtyState);
    _exchangeRateController.removeListener(_onExchangeRateChanged);
    _declaredController.removeListener(_onPreviewInputChanged);
    _discountController.removeListener(_onPreviewInputChanged);
    _numberController.dispose();
    _dateController.dispose();
    _exchangeRateController.dispose();
    _declaredController.dispose();
    _discountController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _applyUpdatedExchangeRate(String? updatedRate) {
    if (updatedRate != null && updatedRate.trim().isNotEmpty) {
      _exchangeRateController.text = updatedRate.trim();
    }
  }

  Future<void> _openAddItemSheet(List<Campana> futureCampaigns) async {
    if (_isSaving) {
      return;
    }
    final result = await showPurchaseItemEditorSheet(
      context,
      campaignId: widget.campaign.id,
      defaultCurrency: _currency,
      exchangeRateText: _exchangeRateController.text,
      futureCampaigns: futureCampaigns,
      offerRecentPrice: widget.scanReview == null,
      onCommitAddAnother: (data, updatedRate) {
        if (!mounted) return;
        setState(() {
          _linesUserEdited = true;
          _applyUpdatedExchangeRate(updatedRate);
          _lines.add(data);
          _errorMessage = null;
          _confirmedScanRouting = false;
        });
      },
    );
    if (!mounted || result == null) {
      return;
    }
    if (result.action == PurchaseItemEditorAction.save) {
      setState(() {
        _linesUserEdited = true;
        _applyUpdatedExchangeRate(result.updatedExchangeRateText);
        _lines.add(result.data);
        _errorMessage = null;
        _confirmedScanRouting = false;
      });
    }
  }

  Future<void> _editLineAt(int index, List<Campana> futureCampaigns) async {
    if (_isSaving || index < 0 || index >= _lines.length) {
      return;
    }
    final result = await showPurchaseItemEditorSheet(
      context,
      campaignId: widget.campaign.id,
      defaultCurrency: _currency,
      exchangeRateText: _exchangeRateController.text,
      futureCampaigns: futureCampaigns,
      offerRecentPrice: widget.scanReview == null,
      existing: _lines[index],
    );
    if (!mounted || result == null) {
      return;
    }
    if (result.action == PurchaseItemEditorAction.remove) {
      _removeLine(index);
      return;
    }
    setState(() {
      _linesUserEdited = true;
      _applyUpdatedExchangeRate(result.updatedExchangeRateText);
      _lines[index] = result.data;
      _errorMessage = null;
      _confirmedScanRouting = false;
    });
    if (result.action == PurchaseItemEditorAction.split) {
      await _splitLine(index, futureCampaigns);
    }
  }

  void _removeLine(int index) {
    if (index < 0 || index >= _lines.length) {
      return;
    }
    setState(() {
      _linesUserEdited = true;
      _lines.removeAt(index);
      if (_lines.isEmpty) {
        _headerCollapsed = false;
      }
      _errorMessage = null;
    });
  }

  Future<void> _splitLine(int index, List<Campana> futureCampaigns) async {
    final source = _lines[index];
    final currentQty = ScaledDecimal.tryParseLocale(
      source.quantityText,
      scale: ScaledDecimal.quantityScale,
      minValue: 1,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
    if (currentQty == null || currentQty <= 1) {
      return;
    }

    final result = await showDialog<_SplitLineResult>(
      context: context,
      builder: (_) => _SplitPurchaseLineDialog(
        sourceLine: source,
        currentQuantity: currentQty,
        futureCampaigns: futureCampaigns,
      ),
    );
    if (result == null || !mounted) {
      return;
    }

    final remainingQty = ScaledDecimal.safeSubtract(
      currentQty,
      result.splitQuantity,
      minValue: 1,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
    final updatedSource = source.copyWith(
      quantityText: formatQuantityValue(remainingQty),
    );
    final cloned = source.copyWith(
      quantityText: formatQuantityValue(result.splitQuantity),
      destination: result.destination,
      deliveryState: result.deliveryState,
      destinationCampaignId:
          result.destination == PurchaseDestinations.campanaFutura
          ? result.destinationCampaignId
          : null,
      clearDestinationCampaign:
          result.destination != PurchaseDestinations.campanaFutura,
      thirdPartyName: result.destination == PurchaseDestinations.terceroPorCobrar
          ? (result.thirdPartyName ?? '')
          : '',
      saveAlias: false,
    );

    setState(() {
      _linesUserEdited = true;
      _lines[index] = updatedSource;
      _lines.insert(index + 1, cloned);
      _confirmedScanRouting = false;
    });
  }

  Future<void> _createSupplierInline() async {
    final createdId = await showSupplierFormSheet(context);
    if (createdId != null && mounted) {
      setState(() {
        _supplierUserEdited = true;
        _selectedSupplierId = createdId;
      });
    }
  }

  Future<void> _pickPhoto(ImageSource source) async {
    if (_isPickingPhoto || _isSaving) {
      return;
    }
    setState(() {
      _isPickingPhoto = true;
      _errorMessage = null;
    });
    try {
      final picked = await ref
          .read(purchasePhotoStoreProvider)
          .pickImage(source);
      if (!mounted) {
        return;
      }
      setState(() {
        _isPickingPhoto = false;
        if (picked != null) {
          _pendingPhoto = picked;
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _isPickingPhoto = false;
          _errorMessage =
              'No se pudo obtener la foto. Verifica permisos o intenta nuevamente.';
        });
      }
    }
  }

  bool get _hasAnyUsd =>
      _currency == PurchaseCurrencies.usd ||
      _lines.any((line) => line.currency == PurchaseCurrencies.usd);

  int? _parseExchangeRateScale4() {
    if (!_hasAnyUsd) {
      return 10000;
    }
    return ScaledDecimal.tryParseLocale(
      _exchangeRateController.text,
      scale: ScaledDecimal.priceScale,
      minValue: 1,
      maxValue: 9999999999,
    );
  }

  bool _isHeaderValid(List<Proveedor> suppliers) {
    if (_selectedSupplierId == null ||
        !suppliers.any((s) => s.id == _selectedSupplierId)) {
      return false;
    }
    final number = _numberController.text.trim();
    if (number.isEmpty || number.length > 60) {
      return false;
    }
    try {
      normalizeCanonicalIsoDate(_dateController.text);
    } on ArgumentError {
      return false;
    }
    if (_hasAnyUsd && _parseExchangeRateScale4() == null) {
      return false;
    }
    final declaredText = _declaredController.text.trim();
    if (declaredText.isEmpty) {
      return false;
    }
    final declared = ScaledDecimal.tryParseLocale(
      declaredText,
      scale: ScaledDecimal.centsScale,
      minValue: 0,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    return declared != null;
  }

  PurchasePreviewResult? _buildLivePreview() {
    if (_lines.isEmpty) {
      return null;
    }
    final exchangeRate = _parseExchangeRateScale4();
    if (exchangeRate == null) {
      return null;
    }
    final declaredText = _declaredController.text.trim();
    final declaredCents = declaredText.isEmpty
        ? 0
        : ScaledDecimal.tryParseLocale(
            declaredText,
            scale: ScaledDecimal.centsScale,
            minValue: 0,
            maxValue: ScaledDecimal.maxCentsScale2,
          );
    if (declaredCents == null) {
      return null;
    }
    final discountText = _discountController.text.trim();
    final discountCents = discountText.isEmpty
        ? 0
        : ScaledDecimal.tryParseLocale(
            discountText,
            scale: ScaledDecimal.centsScale,
            minValue: 0,
            maxValue: ScaledDecimal.maxCentsScale2,
          );
    if (discountCents == null) {
      return null;
    }

    final previewLines = <PurchaseLineDraft>[];
    for (final line in _lines) {
      final qty = ScaledDecimal.tryParseLocale(
        line.quantityText,
        scale: ScaledDecimal.quantityScale,
        minValue: 1,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
      final price = ScaledDecimal.tryParseLocale(
        line.priceText,
        scale: ScaledDecimal.priceScale,
        minValue: 0,
        maxValue: ScaledDecimal.maxPriceScale4,
      );
      if (qty == null || price == null) {
        return null;
      }
      previewLines.add(
        PurchaseLineDraft(
          productId: line.selectedProduct?.id ?? 'preview-product',
          quantity: qty,
          unitPriceOriginal: price,
          currency: line.currency,
          destination: line.destination,
          deliveryState: line.deliveryState,
          destinationCampaignId: line.destinationCampaignId,
          thirdPartyName: line.thirdPartyName,
        ),
      );
    }

    return PurchaseDraft(
      campaignId: widget.campaign.id,
      supplierId: _selectedSupplierId ?? 'preview-supplier',
      number: _numberController.text.trim().isEmpty
          ? 'PREVIEW'
          : _numberController.text.trim(),
      date: _dateController.text.trim().isEmpty
          ? todayCanonicalIsoDate()
          : _dateController.text.trim(),
      currency: _currency,
      exchangeRate: exchangeRate,
      declaredCents: declaredCents,
      discountCents: discountCents,
      lines: previewLines,
    ).preview();
  }

  Future<void> _showAuditModal(PurchasePreviewResult preview) {
    return showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PreviewAuditCard(preview: preview),
              const SizedBox(height: 12),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: () => Navigator.of(sheetContext).pop(),
                child: const Text('Cerrar'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (!_headerCollapsed && !(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    if (widget.scanReview != null && !_confirmedScanRouting) {
      setState(
        () => _errorMessage =
            'Confirma el destino y la entrega de las líneas antes de guardar.',
      );
      return;
    }

    final supplierId = _selectedSupplierId;
    if (supplierId == null || supplierId.isEmpty) {
      setState(() {
        _headerCollapsed = false;
        _errorMessage = 'Selecciona un proveedor.';
      });
      return;
    }

    final noteNumber = _numberController.text.trim();
    if (noteNumber.isEmpty || noteNumber.length > 60) {
      setState(() {
        _headerCollapsed = false;
        _errorMessage = noteNumber.isEmpty
            ? 'Ingresa el número de nota.'
            : 'Máximo 60 caracteres en el número de nota.';
      });
      return;
    }

    if (_lines.isEmpty) {
      setState(() {
        _errorMessage = 'Agrega al menos una línea a la nota.';
      });
      return;
    }

    for (var i = 0; i < _lines.length; i++) {
      if (_lines[i].selectedProduct == null) {
        setState(() {
          _errorMessage = 'Selecciona un producto en la línea ${i + 1}.';
        });
        return;
      }
    }

    final exchangeRate = _parseExchangeRateScale4();
    if (exchangeRate == null) {
      setState(() {
        _headerCollapsed = false;
        _errorMessage = 'Ingresa un tipo de cambio válido mayor a 0.';
      });
      return;
    }

    final declaredCents = ScaledDecimal.tryParseLocale(
      _declaredController.text,
      scale: ScaledDecimal.centsScale,
      minValue: 0,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    if (declaredCents == null) {
      setState(() {
        _headerCollapsed = false;
        _errorMessage = 'Ingresa un total declarado válido (máx. 2 decimales).';
      });
      return;
    }

    final discountText = _discountController.text.trim();
    final discountCents = discountText.isEmpty
        ? 0
        : ScaledDecimal.tryParseLocale(
            discountText,
            scale: ScaledDecimal.centsScale,
            minValue: 0,
            maxValue: ScaledDecimal.maxCentsScale2,
          );
    if (discountCents == null) {
      setState(() {
        _headerCollapsed = false;
        _errorMessage =
            'Ingresa un descuento comercial válido (máx. 2 decimales).';
      });
      return;
    }

    late final String canonicalDate;
    try {
      canonicalDate = normalizeCanonicalIsoDate(
        _dateController.text,
        fieldName: 'date',
      );
    } on ArgumentError {
      setState(() {
        _headerCollapsed = false;
        _errorMessage = 'Usa el formato de fecha AAAA-MM-DD.';
      });
      return;
    }

    final draftLines = <PurchaseLineDraft>[];
    for (var i = 0; i < _lines.length; i++) {
      final line = _lines[i];
      final qty = ScaledDecimal.tryParseLocale(
        line.quantityText,
        scale: ScaledDecimal.quantityScale,
        minValue: 1,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
      if (qty == null) {
        setState(() {
          _errorMessage = 'Cantidad inválida en la línea ${i + 1}.';
        });
        return;
      }
      final price = ScaledDecimal.tryParseLocale(
        line.priceText,
        scale: ScaledDecimal.priceScale,
        minValue: 0,
        maxValue: ScaledDecimal.maxPriceScale4,
      );
      if (price == null) {
        setState(() {
          _errorMessage = 'Precio unitario inválido en la línea ${i + 1}.';
        });
        return;
      }
      final thirdParty = line.thirdPartyName.trim();
      if (line.destination == PurchaseDestinations.terceroPorCobrar &&
          thirdParty.isEmpty) {
        setState(() {
          _errorMessage = 'Ingresa el nombre del tercero en la línea ${i + 1}.';
        });
        return;
      }
      final trimmedLineNotes = line.notes.trim().isNotEmpty
          ? line.notes.trim()
          : line.readNotes;

      draftLines.add(
        PurchaseLineDraft(
          productId: line.selectedProduct!.id,
          quantity: qty,
          unitPriceOriginal: price,
          currency: line.currency,
          destination: line.destination,
          deliveryState: line.deliveryState,
          destinationCampaignId:
              line.destination == PurchaseDestinations.campanaFutura
              ? line.destinationCampaignId
              : null,
          notes: trimmedLineNotes,
          thirdPartyName:
              line.destination == PurchaseDestinations.terceroPorCobrar
              ? thirdParty
              : null,
        ),
      );
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    final scan = widget.scanReview;
    final photoStore = ref.read(purchasePhotoStoreProvider);
    final purchaseRepository = ref.read(comprasRepositoryProvider);
    final catalog = ref.read(catalogoRepositoryProvider);
    String? persistedPhotoPath;

    try {
      final baseDraft = PurchaseDraft(
        campaignId: widget.campaign.id,
        supplierId: supplierId,
        number: noteNumber,
        date: canonicalDate,
        currency: _currency,
        exchangeRate: exchangeRate,
        declaredCents: declaredCents,
        discountCents: discountCents,
        notes: _notesController.text.trim().isEmpty
            ? null
            : _notesController.text.trim(),
        lines: draftLines,
      );
      final preview = baseDraft.preview();

      if (_pendingPhoto != null) {
        persistedPhotoPath = await photoStore.persistPickedImage(_pendingPhoto!);
      } else if (scan != null && scan.pages.isNotEmpty) {
        persistedPhotoPath = await photoStore.persistJpegBytes(scan.pages.first);
      } else {
        persistedPhotoPath = widget.fieldNotePrefill?.photoPath;
      }

      final finalDraft = PurchaseDraft(
        campaignId: baseDraft.campaignId,
        supplierId: baseDraft.supplierId,
        number: baseDraft.number,
        date: baseDraft.date,
        currency: baseDraft.currency,
        exchangeRate: baseDraft.exchangeRate,
        declaredCents: baseDraft.declaredCents,
        discountCents: baseDraft.discountCents,
        photoPath: persistedPhotoPath,
        notes: baseDraft.notes,
        lines: baseDraft.lines,
      );

      var hasDiscrepancy = preview.hasDiscrepancy;
      late final String createdNoteId;
      final notePrefill = widget.fieldNotePrefill;
      if (scan == null && notePrefill == null) {
        final saved = await purchaseRepository.createPurchase(
          finalDraft,
          registerInCashLedger: _registerInCashLedger,
        );
        hasDiscrepancy = saved.hasDiscrepancy;
        createdNoteId = saved.noteId;
      } else if (notePrefill != null) {
        createdNoteId = await notePrefill.confirm(() async {
          final result = await purchaseRepository.createPurchase(
            finalDraft,
            registerInCashLedger: _registerInCashLedger,
          );
          hasDiscrepancy = result.hasDiscrepancy;
          return result.noteId;
        });
      } else {
        createdNoteId = await scan!.confirm(() async {
          final result = await purchaseRepository.createPurchase(
            finalDraft,
            registerInCashLedger: _registerInCashLedger,
          );
          hasDiscrepancy = result.hasDiscrepancy;
          final aliases = <String, String>{};
          for (final line in _lines) {
            final alias = line.readName?.trim();
            if (line.saveAlias && alias != null && alias.isNotEmpty) {
              final productId = line.selectedProduct!.id;
              final key = alias.toLowerCase();
              final prior = aliases[key];
              if (prior == productId) continue;
              if (prior != null) {
                throw StateError(
                  'Un nombre leído no puede ser alias de dos productos.',
                );
              }
              aliases[key] = productId;
              await catalog.createAlias(productoId: productId, alias: alias);
            }
          }
          return result.noteId;
        });
      }

      PurchaseNoteSummary? createdSummary;
      try {
        createdSummary = await purchaseRepository.getPurchaseNoteSummary(
          createdNoteId,
        );
      } catch (_) {
        // Fallback lookup runs only if the user taps 'Ver'.
      }
      if (!mounted) {
        return;
      }
      triggerSuccessHaptic();
      _allowPop = true;
      Navigator.of(context).pop((
        noteId: createdNoteId,
        hasDiscrepancy: preview.hasDiscrepancy || hasDiscrepancy,
        summary: createdSummary,
      ));
    } catch (error) {
      await photoStore.deleteIfManaged(persistedPhotoPath);
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMessage = _mapPurchaseSaveError(error);
        });
      }
    }
  }

  String _mapPurchaseSaveError(Object error) {
    final text = error.toString().toLowerCase();
    if (text.contains('notas_compra') && text.contains('unique')) {
      return 'Ya existe una nota con ese número para este proveedor.';
    }
    return mapDatabaseErrorMessage(error);
  }

  void _scheduleScanAutoMatch(
    List<Proveedor> suppliers,
    List<ProductoWithAliases> catalogEntries,
  ) {
    if (widget.scanReview == null || _autoMatchScheduled) {
      return;
    }
    final needSupplier =
        !_autoMatchedSupplier &&
        !_supplierUserEdited &&
        _selectedSupplierId == null &&
        suppliers.isNotEmpty;
    final needProducts =
        !_autoMatchedProducts && !_linesUserEdited && catalogEntries.isNotEmpty;
    if (!needSupplier && !needProducts) {
      return;
    }
    _autoMatchScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _autoMatchScheduled = false;
      if (!mounted) {
        return;
      }
      final scan = widget.scanReview;
      if (scan == null) {
        return;
      }
      final wasDirtyBefore = _isDirty;
      var changed = false;

      if (!_autoMatchedSupplier &&
          !_supplierUserEdited &&
          _selectedSupplierId == null &&
          suppliers.isNotEmpty) {
        _autoMatchedSupplier = true;
        final rawSupplier = scan.extraction.header['supplier']?.trim();
        final matchedSupplier = _matchSupplierConservatively(
          rawSupplier,
          suppliers,
        );
        if (matchedSupplier != null) {
          _selectedSupplierId = matchedSupplier.id;
          changed = true;
        }
      }

      if (!_autoMatchedProducts &&
          !_linesUserEdited &&
          catalogEntries.isNotEmpty) {
        _autoMatchedProducts = true;
        const matcher = ProductAliasMatcher();
        final products = catalogEntries
            .map((e) => e.producto)
            .toList(growable: false);
        final aliases = catalogEntries
            .expand((e) => e.aliases)
            .toList(growable: false);
        for (var i = 0; i < _lines.length; i++) {
          final line = _lines[i];
          if (line.selectedProduct != null) continue;
          final rawName = line.readName?.trim();
          if (rawName == null || rawName.isEmpty) continue;
          final candidates = matcher.rankMatches(
            rawName,
            products: products,
            aliases: aliases,
            limit: 2,
          );
          if (candidates.isEmpty) continue;
          final top = candidates.first;
          final hasClearLead =
              candidates.length == 1 || top.score - candidates[1].score >= 10;
          if (top.score >= 80 && hasClearLead) {
            _lines[i] = line.copyWith(selectedProduct: top.product);
            changed = true;
          }
        }
      }

      if (changed) {
        if (!wasDirtyBefore) {
          _initialSupplierId = _selectedSupplierId;
          _initialLinesSignature = _computeLinesSignature();
        }
        setState(() {});
      }
    });
  }

  static Proveedor? _matchSupplierConservatively(
    String? rawSupplier,
    List<Proveedor> suppliers,
  ) {
    final trimmed = rawSupplier?.trim();
    if (trimmed == null || trimmed.isEmpty || suppliers.isEmpty) {
      return null;
    }
    final normalizedQuery = ProductAliasMatcher.normalize(trimmed);
    if (normalizedQuery.isEmpty) {
      return null;
    }
    final exactMatches = suppliers
        .where(
          (s) => ProductAliasMatcher.normalize(s.nombre) == normalizedQuery,
        )
        .toList(growable: false);
    if (exactMatches.length == 1) {
      return exactMatches.first;
    }
    final scored = [
      for (final supplier in suppliers)
        (
          supplier: supplier,
          score: ProductAliasMatcher.scoreText(trimmed, supplier.nombre),
        ),
    ]..sort((a, b) => b.score.compareTo(a.score));
    if (scored.isEmpty) {
      return null;
    }
    final top = scored.first;
    final hasClearLead =
        scored.length == 1 || top.score - scored[1].score >= 10;
    return top.score >= 80 && hasClearLead ? top.supplier : null;
  }

  @override
  Widget build(BuildContext context) {
    final suppliersAsync = ref.watch(suppliersStreamProvider);
    final campaignsAsync = ref.watch(campanasStreamProvider(''));
    final suppliers = suppliersAsync.value ?? const <Proveedor>[];
    final catalogEntries = widget.scanReview == null
        ? const <ProductoWithAliases>[]
        : (ref.watch(catalogoStreamProvider('')).value ??
              const <ProductoWithAliases>[]);
    _scheduleScanAutoMatch(suppliers, catalogEntries);
    final futureCampaigns = (campaignsAsync.value ?? const <Campana>[])
        .where((c) => c.id != widget.campaign.id)
        .toList(growable: false);
    final preview = _buildLivePreview();
    final headerValid = _isHeaderValid(suppliers);
    final effectiveCollapsed =
        _headerCollapsed && _lines.isNotEmpty && headerValid;

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.94;

    final effectiveSupplierId =
        suppliers.any((s) => s.id == _selectedSupplierId)
        ? _selectedSupplierId
        : null;
    final supplierName = suppliers
        .where((s) => s.id == effectiveSupplierId)
        .firstOrNull
        ?.nombre;

    return DirtyFormGuard(
      isDirty: _isDirty && !_allowPop,
      isSaving: _isSaving,
      child: SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 10, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Nueva nota de compra',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            'Campaña: ${widget.campaign.nombre}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (widget.scanReview != null &&
                        widget.scanReview!.pages.isNotEmpty)
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () => showMemoryPhotoViewerDialog(
                          context,
                          pages: widget.scanReview!.pages,
                          title: 'Factura escaneada',
                        ),
                        icon: const Icon(
                          Icons.photo_library_outlined,
                          size: 18,
                        ),
                        label: const Text('Ver foto'),
                      ),
                    IconButton(
                      tooltip: 'Cerrar',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      onPressed: _isSaving
                          ? null
                          : () => closeFormSheet(
                              context,
                              isDirty: _isDirty && !_allowPop,
                              isSaving: _isSaving,
                            ),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.scanReview case final scan?) ...[
                          ScanReviewEvidence(review: scan),
                          if (scan.extraction.header['supplier']
                              case final supplier?)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text('Proveedor leído: $supplier'),
                            ),
                        ],
                        if (_errorMessage != null) ...[
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: colorScheme.errorContainer,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.error_outline,
                                  color: colorScheme.onErrorContainer,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _errorMessage!,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: colorScheme.onErrorContainer,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (effectiveCollapsed)
                          Card(
                            clipBehavior: Clip.antiAlias,
                            color: colorScheme.surfaceContainerLow,
                            child: InkWell(
                              onTap: _isSaving
                                  ? null
                                  : () =>
                                        setState(() => _headerCollapsed = false),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${supplierName ?? ''} · #${_numberController.text.trim()} · ${_dateController.text.trim()}'
                                            '${_hasAnyUsd ? ' · TC ${_exchangeRateController.text.trim()}' : ''}',
                                            style: theme.textTheme.bodyMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            'Declarado: Bs ${_declaredController.text.trim()} · Tocar para editar cabecera',
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  color: colorScheme
                                                      .onSurfaceVariant,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const Icon(Icons.edit_outlined, size: 18),
                                  ],
                                ),
                              ),
                            ),
                          )
                        else ...[
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: DropdownButtonFormField<String>(
                                  initialValue: effectiveSupplierId,
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Proveedor *',
                                  ),
                                  items: suppliers
                                      .map(
                                        (supplier) => DropdownMenuItem<String>(
                                          value: supplier.id,
                                          child: Text(
                                            supplier.nombre,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      )
                                      .toList(growable: false),
                                  onChanged: _isSaving
                                      ? null
                                      : (value) => setState(() {
                                          _supplierUserEdited = true;
                                          _selectedSupplierId = value;
                                        }),
                                  validator: (value) {
                                    if (value == null || value.isEmpty) {
                                      return 'Selecciona un proveedor.';
                                    }
                                    return null;
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton.filledTonal(
                                tooltip: 'Nuevo proveedor',
                                constraints: const BoxConstraints(
                                  minWidth: 48,
                                  minHeight: 48,
                                ),
                                onPressed: _isSaving
                                    ? null
                                    : _createSupplierInline,
                                icon: const Icon(Icons.add_business_outlined),
                              ),
                            ],
                          ),
                          if (suppliers.isEmpty) ...[
                            const SizedBox(height: 6),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                onPressed: _isSaving
                                    ? null
                                    : _createSupplierInline,
                                icon: const Icon(Icons.add),
                                label: const Text('Crear primer proveedor'),
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _numberController,
                            enabled: !_isSaving,
                            decoration: const InputDecoration(
                              labelText: 'Nro. de nota *',
                              hintText: 'Ej. NV-0042',
                            ),
                            maxLength: 60,
                            validator: (value) {
                              final trimmed = value?.trim() ?? '';
                              if (trimmed.isEmpty) {
                                return 'Ingresa el número de nota.';
                              }
                              if (trimmed.length > 60) {
                                return 'Máximo 60 caracteres.';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 12),
                          FieldDateChips(
                            controller: _dateController,
                            label: 'Fecha *',
                            enabled: !_isSaving,
                            validator: (value) {
                              final trimmed = value?.trim() ?? '';
                              if (trimmed.isEmpty) {
                                return 'Ingresa la fecha.';
                              }
                              try {
                                normalizeCanonicalIsoDate(trimmed);
                                return null;
                              } on ArgumentError {
                                return 'Formato AAAA-MM-DD.';
                              }
                            },
                          ),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                            initialValue: _currency,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Moneda predeterminada *',
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: PurchaseCurrencies.bob,
                                child: Text(
                                  'BOB (Bs)',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              DropdownMenuItem(
                                value: PurchaseCurrencies.usd,
                                child: Text(
                                  'USD (\$)',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                            onChanged: _isSaving
                                ? null
                                : (value) {
                                    if (value != null && value != _currency) {
                                      setState(() {
                                        final previous = _currency;
                                        if (widget.scanReview != null) {
                                          _declaredController.clear();
                                          _confirmedScanRouting = false;
                                        }
                                        for (var i = 0; i < _lines.length; i++) {
                                          final line = _lines[i];
                                          if (line.currency == previous) {
                                            _lines[i] = line.copyWith(
                                              currency: value,
                                              priceText:
                                                  widget.scanReview != null
                                                  ? ''
                                                  : line.priceText,
                                            );
                                          }
                                        }
                                        _currency = value;
                                      });
                                    }
                                  },
                          ),
                          if (_hasAnyUsd) ...[
                            const SizedBox(height: 12),
                            FieldDecimalInput(
                              controller: _exchangeRateController,
                              enabled: !_isSaving,
                              showDecimalKey: true,
                              decoration: const InputDecoration(
                                labelText: 'Tipo de cambio *',
                                hintText: 'Ej. 6,96',
                              ),
                              validator: (value) {
                                if (!_hasAnyUsd) {
                                  return null;
                                }
                                final parsed = ScaledDecimal.tryParseLocale(
                                  value ?? '',
                                  scale: ScaledDecimal.priceScale,
                                  minValue: 1,
                                  maxValue: 9999999999,
                                );
                                if (parsed == null) {
                                  return 'Ingresa TC > 0.';
                                }
                                return null;
                              },
                            ),
                          ],
                          const SizedBox(height: 12),
                          FieldDecimalInput(
                            controller: _declaredController,
                            enabled: !_isSaving,
                            decoration: const InputDecoration(
                              labelText: 'Total declarado (Bs) *',
                              hintText: 'Ej. 1500,00',
                            ),
                            validator: (value) {
                              final trimmed = value?.trim() ?? '';
                              if (trimmed.isEmpty) {
                                return 'Ingresa el total declarado.';
                              }
                              final parsed = ScaledDecimal.tryParseLocale(
                                trimmed,
                                scale: ScaledDecimal.centsScale,
                                minValue: 0,
                                maxValue: ScaledDecimal.maxCentsScale2,
                              );
                              if (parsed == null) {
                                return 'Monto inválido (máx. 2 dec.).';
                              }
                              return null;
                            },
                          ),
                          Builder(
                            builder: (context) {
                              final rate = _parseExchangeRateScale4();
                              int? usdTotalBsCents;
                              if (widget.scanReview != null &&
                                  _currency == PurchaseCurrencies.usd &&
                                  _scannedUsdTotalCents != null &&
                                  rate != null &&
                                  rate > 0) {
                                try {
                                  usdTotalBsCents = ScaledDecimal.rescaleBigInt(
                                    BigInt.from(_scannedUsdTotalCents!) *
                                        BigInt.from(rate),
                                    fromScale:
                                        ScaledDecimal.centsScale +
                                        ScaledDecimal.priceScale,
                                    toScale: ScaledDecimal.centsScale,
                                    maxValue: ScaledDecimal.maxCentsScale2,
                                  );
                                } on ArgumentError {
                                  usdTotalBsCents = null;
                                }
                              }
                              final showCalculated =
                                  !_isSaving &&
                                  _lines.isNotEmpty &&
                                  preview != null &&
                                  preview.calculatedCents > 0;
                              final showUsdTotal =
                                  !_isSaving && usdTotalBsCents != null;
                              if (!showCalculated && !showUsdTotal) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Wrap(
                                  alignment: WrapAlignment.end,
                                  spacing: 8,
                                  runSpacing: 4,
                                  children: [
                                    if (showUsdTotal)
                                      ActionChip(
                                        materialTapTargetSize:
                                            MaterialTapTargetSize.padded,
                                        label: Text(
                                          'Usar total USD × TC (Bs ${ScaledDecimal.format(usdTotalBsCents, scale: ScaledDecimal.centsScale)})',
                                        ),
                                        onPressed: () {
                                          _declaredController.text =
                                              ScaledDecimal.format(
                                                usdTotalBsCents!,
                                                scale: ScaledDecimal.centsScale,
                                              );
                                        },
                                      ),
                                    if (showCalculated)
                                      TextButton.icon(
                                        style: TextButton.styleFrom(
                                          minimumSize: const Size(48, 48),
                                        ),
                                        onPressed: () {
                                          _declaredController.text =
                                              ScaledDecimal.format(
                                                preview.calculatedCents,
                                                scale: ScaledDecimal.centsScale,
                                              );
                                        },
                                        icon: const Icon(
                                          Icons.auto_fix_high_outlined,
                                          size: 18,
                                        ),
                                        label: const Text('Usar calculado'),
                                      ),
                                  ],
                                ),
                              );
                            },
                          ),
                          const SizedBox(height: 12),
                          CollapsibleDetailsSection(
                            initiallyExpanded:
                                widget.scanReview != null ||
                                widget.fieldNotePrefill != null ||
                                _notesController.text.trim().isNotEmpty ||
                                (_discountController.text.trim().isNotEmpty &&
                                    _discountController.text.trim() != '0.00' &&
                                    _discountController.text.trim() != '0,00'),
                            children: [
                              FieldDecimalInput(
                                controller: _discountController,
                                enabled: !_isSaving,
                                decoration: const InputDecoration(
                                  labelText: 'Descuento comercial (Bs)',
                                  hintText: '0,00',
                                  helperText:
                                      'Solo comercial (no devoluciones).',
                                ),
                                validator: (value) {
                                  final trimmed = value?.trim() ?? '';
                                  if (trimmed.isEmpty) {
                                    return null;
                                  }
                                  final parsed = ScaledDecimal.tryParseLocale(
                                    trimmed,
                                    scale: ScaledDecimal.centsScale,
                                    minValue: 0,
                                    maxValue: ScaledDecimal.maxCentsScale2,
                                  );
                                  if (parsed == null) {
                                    return 'Descuento inválido.';
                                  }
                                  return null;
                                },
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: _notesController,
                                enabled: !_isSaving,
                                decoration: const InputDecoration(
                                  labelText: 'Observaciones',
                                  hintText: 'Opcional',
                                ),
                                maxLines: 2,
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          if (widget.scanReview == null)
                            _PhotoAttachmentSection(
                              pendingPhoto: _pendingPhoto,
                              isBusy: _isPickingPhoto || _isSaving,
                              onPickCamera: () =>
                                  _pickPhoto(ImageSource.camera),
                              onPickGallery: () =>
                                  _pickPhoto(ImageSource.gallery),
                              onClear: () =>
                                  setState(() => _pendingPhoto = null),
                            ),
                          if (_lines.isNotEmpty && headerValid) ...[
                            const SizedBox(height: 6),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                ),
                                onPressed: _isSaving
                                    ? null
                                    : () => setState(
                                        () => _headerCollapsed = true,
                                      ),
                                icon: const Icon(Icons.unfold_less, size: 18),
                                label: const Text('Contraer cabecera'),
                              ),
                            ),
                          ],
                        ],
                        const SizedBox(height: 14),
                        Text(
                          'Ítems de la nota (${_lines.length})',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (widget.scanReview != null && _lines.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                ),
                                onPressed: _isSaving
                                    ? null
                                    : () {
                                        setState(() {
                                          _linesUserEdited = true;
                                          _confirmedScanRouting = false;
                                          for (
                                            var i = 0;
                                            i < _lines.length;
                                            i++
                                          ) {
                                            _lines[i] = _lines[i].copyWith(
                                              deliveryState:
                                                  PurchaseDeliveryStates
                                                      .recibido,
                                            );
                                          }
                                        });
                                        _syncDirtyState();
                                      },
                                icon: const Icon(
                                  Icons.inventory_2_outlined,
                                  size: 18,
                                ),
                                label: const Text('Todos recibidos'),
                              ),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                ),
                                onPressed: _isSaving
                                    ? null
                                    : () {
                                        setState(() {
                                          _linesUserEdited = true;
                                          _confirmedScanRouting = false;
                                          for (
                                            var i = 0;
                                            i < _lines.length;
                                            i++
                                          ) {
                                            _lines[i] = _lines[i].copyWith(
                                              deliveryState:
                                                  PurchaseDeliveryStates
                                                      .porRecoger,
                                            );
                                          }
                                        });
                                        _syncDirtyState();
                                      },
                                icon: const Icon(
                                  Icons.schedule_outlined,
                                  size: 18,
                                ),
                                label: const Text('Todos por recoger'),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 8),
                        if (_lines.isEmpty)
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: colorScheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: colorScheme.outlineVariant,
                              ),
                            ),
                            child: Text(
                              'Sin ítems todavía. Toca "Agregar ítem" para cargar productos de la nota.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          )
                        else
                          for (var i = 0; i < _lines.length; i++) ...[
                            Builder(
                              builder: (context) {
                                final line = _lines[i];
                                final parsedQty = ScaledDecimal.tryParseLocale(
                                  line.quantityText,
                                  scale: ScaledDecimal.quantityScale,
                                  minValue: 1,
                                  maxValue: ScaledDecimal.maxQuantityScale4,
                                );
                                return _CompactPurchaseLineCard(
                                  line: line,
                                  exchangeRateScale4:
                                      _parseExchangeRateScale4(),
                                  isSaving: _isSaving,
                                  canSplit: parsedQty != null && parsedQty > 1,
                                  onTap: () => _editLineAt(i, futureCampaigns),
                                  onSplit: () => _splitLine(i, futureCampaigns),
                                  onRemove: () => _removeLine(i),
                                );
                              },
                            ),
                            const SizedBox(height: 8),
                          ],
                        const SizedBox(height: 4),
                        FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: _isSaving
                              ? null
                              : () => _openAddItemSheet(futureCampaigns),
                          icon: const Icon(Icons.add),
                          label: const Text('Agregar ítem'),
                        ),
                        const SizedBox(height: 12),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Registrar también en Caja Común'),
                          subtitle: const Text(
                            'Actívalo solo si pagaste el total neto de esta nota.',
                          ),
                          value: _registerInCashLedger,
                          onChanged: _isSaving
                              ? null
                              : (value) => setState(
                                  () => _registerInCashLedger = value,
                                ),
                        ),
                        if (widget.scanReview != null)
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            value: _confirmedScanRouting,
                            title: const Text(
                              'Verifiqué el destino y la entrega de todas las líneas',
                            ),
                            onChanged: _isSaving
                                ? null
                                : (value) => setState(
                                    () =>
                                        _confirmedScanRouting = value ?? false,
                                  ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              _PurchaseStickySummaryBar(
                itemCount: _lines.length,
                preview: preview,
                onTap: preview == null ? null : () => _showAuditModal(preview),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: _isSaving
                            ? null
                            : () => closeFormSheet(
                                context,
                                isDirty: _isDirty && !_allowPop,
                                isSaving: _isSaving,
                              ),
                        child: const Text('Cancelar'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: _isSaving ? null : _save,
                        child: _isSaving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('Guardar nota'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

class _PhotoAttachmentSection extends StatelessWidget {
  const _PhotoAttachmentSection({
    required this.pendingPhoto,
    required this.isBusy,
    required this.onPickCamera,
    required this.onPickGallery,
    required this.onClear,
  });

  final XFile? pendingPhoto;
  final bool isBusy;
  final VoidCallback onPickCamera;
  final VoidCallback onPickGallery;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.photo_camera_outlined,
                  size: 18,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Foto de la nota (opcional)',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (pendingPhoto != null)
                  TextButton(
                    onPressed: isBusy ? null : onClear,
                    child: const Text('Quitar'),
                  ),
              ],
            ),
            if (pendingPhoto != null) ...[
              const SizedBox(height: 6),
              Text(
                'Adjunta: ${pendingPhoto!.name}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: isBusy ? null : onPickCamera,
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: const Text('Cámara'),
                ),
                OutlinedButton.icon(
                  onPressed: isBusy ? null : onPickGallery,
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Galería'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PreviewAuditCard extends StatelessWidget {
  const _PreviewAuditCard({required this.preview});

  final PurchasePreviewResult preview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasDiscrepancy = preview.hasDiscrepancy;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: hasDiscrepancy
            ? colorScheme.errorContainer
            : colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Resumen previo',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: hasDiscrepancy
                      ? colorScheme.onErrorContainer
                      : colorScheme.onSecondaryContainer,
                ),
              ),
              StatusBadge(
                label: hasDiscrepancy ? 'Discrepancia > 0.50 Bs' : 'Cuadrada',
                icon: hasDiscrepancy
                    ? Icons.warning_amber_rounded
                    : Icons.check_circle_outline,
                backgroundColor: hasDiscrepancy
                    ? colorScheme.error
                    : colorScheme.primary,
                foregroundColor: hasDiscrepancy
                    ? colorScheme.onError
                    : colorScheme.onPrimary,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [
              Text('Subtotal: Bs ${formatMoneyBs(preview.subtotalCents)}'),
              Text(
                'Descuento comercial: Bs ${formatMoneyBs(preview.discountCents)}',
              ),
              Text(
                'Calculado: Bs ${formatMoneyBs(preview.calculatedCents)}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text('Declarado: Bs ${formatMoneyBs(preview.declaredCents)}'),
              Text('Diferencia: Bs ${formatMoneyBs(preview.discrepancyCents)}'),
            ],
          ),
          if (hasDiscrepancy) ...[
            const SizedBox(height: 8),
            Text(
              'Advertencia no bloqueante: puedes guardar la nota y quedará marcada para revisión.',
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: colorScheme.onErrorContainer,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SplitLineResult {
  const _SplitLineResult({
    required this.splitQuantity,
    required this.destination,
    required this.deliveryState,
    this.destinationCampaignId,
    this.thirdPartyName,
  });

  final int splitQuantity;
  final String destination;
  final String deliveryState;
  final String? destinationCampaignId;
  final String? thirdPartyName;
}

class _SplitPurchaseLineDialog extends StatefulWidget {
  const _SplitPurchaseLineDialog({
    required this.sourceLine,
    required this.currentQuantity,
    required this.futureCampaigns,
  });

  final PurchaseItemDraftData sourceLine;
  final int currentQuantity;
  final List<Campana> futureCampaigns;

  @override
  State<_SplitPurchaseLineDialog> createState() =>
      _SplitPurchaseLineDialogState();
}

class _SplitPurchaseLineDialogState extends State<_SplitPurchaseLineDialog> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _splitQtyController = TextEditingController();
  final TextEditingController _thirdPartyNameController =
      TextEditingController();

  late String _destination;
  late String _deliveryState;
  String? _destinationCampaignId;

  @override
  void initState() {
    super.initState();
    _destination = widget.sourceLine.destination;
    _deliveryState = widget.sourceLine.deliveryState;
    _destinationCampaignId = widget.sourceLine.destinationCampaignId;
    _splitQtyController.addListener(_onQtyChanged);
  }

  void _onQtyChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _splitQtyController.removeListener(_onQtyChanged);
    _splitQtyController.dispose();
    _thirdPartyNameController.dispose();
    super.dispose();
  }

  void _confirm() {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final maxSplit = widget.currentQuantity - 1;
    final parsed = ScaledDecimal.tryParseLocale(
      _splitQtyController.text,
      scale: ScaledDecimal.quantityScale,
      minValue: 1,
      maxValue: maxSplit,
    );
    if (parsed == null) {
      return;
    }
    final thirdParty = _thirdPartyNameController.text.trim();
    Navigator.of(context).pop(
      _SplitLineResult(
        splitQuantity: parsed,
        destination: _destination,
        deliveryState: _deliveryState,
        destinationCampaignId:
            _destination == PurchaseDestinations.campanaFutura
            ? _destinationCampaignId
            : null,
        thirdPartyName: _destination == PurchaseDestinations.terceroPorCobrar
            ? thirdParty
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final source = widget.sourceLine;
    final product = source.selectedProduct;
    final unit = product?.unidad ?? 'und';
    final currencyLabel = source.currency == PurchaseCurrencies.usd
        ? '\$us'
        : 'Bs';
    final priceText = source.priceText.trim().isEmpty
        ? '0'
        : source.priceText.trim();
    final currentLabel = formatQuantityValue(widget.currentQuantity);
    final maxSplit = widget.currentQuantity - 1;

    final parsedSplit = ScaledDecimal.tryParseLocale(
      _splitQtyController.text,
      scale: ScaledDecimal.quantityScale,
      minValue: 1,
      maxValue: maxSplit,
    );
    final String? livePreviewText;
    if (parsedSplit != null) {
      final remainingQty = ScaledDecimal.safeSubtract(
        widget.currentQuantity,
        parsedSplit,
        minValue: 1,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
      livePreviewText =
          'Línea original: ${formatQuantityValue(remainingQty)} $unit · '
          'Nueva línea: ${formatQuantityValue(parsedSplit)} $unit';
    } else {
      livePreviewText = null;
    }

    return AlertDialog(
      title: const Text('Dividir línea'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                product?.nombreCanonico ?? 'Producto sin seleccionar',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Actual: $currentLabel $unit • $currencyLabel $priceText',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              FieldDecimalInput(
                controller: _splitQtyController,
                decoration: InputDecoration(
                  labelText: 'Cantidad a separar ($unit) *',
                  hintText: 'Menor a $currentLabel',
                  suffixText: unit,
                ),
                validator: (value) {
                  final raw = value?.trim() ?? '';
                  if (raw.isEmpty) {
                    return 'Ingresa la cantidad a separar.';
                  }
                  final parsed = ScaledDecimal.tryParseLocale(
                    raw,
                    scale: ScaledDecimal.quantityScale,
                    minValue: 1,
                    maxValue: maxSplit,
                  );
                  if (parsed == null) {
                    return 'Debe ser > 0 y < $currentLabel $unit.';
                  }
                  return null;
                },
              ),
              if (livePreviewText != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    livePreviewText,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onPrimaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _destination,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Destino de la parte separada *',
                ),
                items: PurchaseDestinations.values
                    .map(
                      (dest) => DropdownMenuItem<String>(
                        value: dest,
                        child: Text(purchaseDestinationLabel(dest)),
                      ),
                    )
                    .toList(growable: false),
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _destination = value);
                  }
                },
              ),
              if (_destination == PurchaseDestinations.terceroPorCobrar) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: _thirdPartyNameController,
                  decoration: const InputDecoration(
                    labelText: 'Nombre del tercero *',
                    hintText: 'Ej. Raúl Quispe',
                  ),
                  maxLength: 120,
                  validator: (value) {
                    if (_destination != PurchaseDestinations.terceroPorCobrar) {
                      return null;
                    }
                    final trimmed = value?.trim() ?? '';
                    if (trimmed.isEmpty) {
                      return 'Ingresa el nombre del tercero.';
                    }
                    if (trimmed.length > 120) {
                      return 'Máximo 120 caracteres.';
                    }
                    return null;
                  },
                ),
              ],
              if (_destination == PurchaseDestinations.campanaFutura &&
                  widget.futureCampaigns.isNotEmpty) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  initialValue:
                      widget.futureCampaigns.any(
                        (c) => c.id == _destinationCampaignId,
                      )
                      ? _destinationCampaignId
                      : null,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Campaña destino (opcional)',
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('Sin asignar'),
                    ),
                    ...widget.futureCampaigns.map(
                      (c) => DropdownMenuItem<String?>(
                        value: c.id,
                        child: Text(c.nombre, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ],
                  onChanged: (value) =>
                      setState(() => _destinationCampaignId = value),
                ),
              ],
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _deliveryState,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Estado entrega *',
                ),
                items: const [
                  DropdownMenuItem(
                    value: PurchaseDeliveryStates.recibido,
                    child: Text('Recibido'),
                  ),
                  DropdownMenuItem(
                    value: PurchaseDeliveryStates.porRecoger,
                    child: Text('Por recoger'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _deliveryState = value);
                  }
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _confirm,
          child: const Text('Dividir línea'),
        ),
      ],
    );
  }
}
