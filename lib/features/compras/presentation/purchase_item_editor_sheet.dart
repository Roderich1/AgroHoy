import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/dirty_form_guard.dart';
import '../../../core/widgets/field_decimal_input.dart';
import '../../catalogo/data/catalogo_providers.dart';
import '../../ocr/data/product_alias_matcher.dart';
import '../data/compras_repository.dart';
import 'compras_providers.dart';
import 'product_picker_sheet.dart';
import 'purchase_price_suggestion.dart';

/// Immutable value draft for one purchase note line edited through
/// [PurchaseItemEditorSheet].
class PurchaseItemDraftData {
  const PurchaseItemDraftData({
    this.selectedProduct,
    this.readName,
    this.readNotes,
    this.readSubtotalText,
    this.ocrWarnings = const <String>[],
    this.saveAlias = false,
    this.quantityText = '',
    this.priceText = '',
    this.currency = PurchaseCurrencies.bob,
    this.destination = PurchaseDestinations.campanaActual,
    this.deliveryState = PurchaseDeliveryStates.recibido,
    this.destinationCampaignId,
    this.thirdPartyName = '',
    this.notes = '',
  });

  final Producto? selectedProduct;
  final String? readName;
  final String? readNotes;
  final String? readSubtotalText;
  final List<String> ocrWarnings;
  final bool saveAlias;
  final String quantityText;
  final String priceText;
  final String currency;
  final String destination;
  final String deliveryState;
  final String? destinationCampaignId;
  final String thirdPartyName;
  final String notes;

  PurchaseItemDraftData copyWith({
    Producto? selectedProduct,
    bool clearProduct = false,
    String? readName,
    String? readNotes,
    String? readSubtotalText,
    bool clearReadSubtotal = false,
    List<String>? ocrWarnings,
    bool? saveAlias,
    String? quantityText,
    String? priceText,
    String? currency,
    String? destination,
    String? deliveryState,
    String? destinationCampaignId,
    bool clearDestinationCampaign = false,
    String? thirdPartyName,
    String? notes,
  }) {
    return PurchaseItemDraftData(
      selectedProduct: clearProduct
          ? null
          : (selectedProduct ?? this.selectedProduct),
      readName: readName ?? this.readName,
      readNotes: readNotes ?? this.readNotes,
      readSubtotalText: clearReadSubtotal
          ? null
          : (readSubtotalText ?? this.readSubtotalText),
      ocrWarnings: ocrWarnings ?? this.ocrWarnings,
      saveAlias: saveAlias ?? this.saveAlias,
      quantityText: quantityText ?? this.quantityText,
      priceText: priceText ?? this.priceText,
      currency: currency ?? this.currency,
      destination: destination ?? this.destination,
      deliveryState: deliveryState ?? this.deliveryState,
      destinationCampaignId: clearDestinationCampaign
          ? null
          : (destinationCampaignId ?? this.destinationCampaignId),
      thirdPartyName: thirdPartyName ?? this.thirdPartyName,
      notes: notes ?? this.notes,
    );
  }
}

enum PurchaseItemEditorAction { save, remove, split }

class PurchaseItemEditorResult {
  const PurchaseItemEditorResult({
    required this.action,
    required this.data,
    this.updatedExchangeRateText,
  });

  final PurchaseItemEditorAction action;
  final PurchaseItemDraftData data;
  final String? updatedExchangeRateText;
}

/// Opens the modal bottom sheet for creating or editing a purchase line.
Future<PurchaseItemEditorResult?> showPurchaseItemEditorSheet(
  BuildContext context, {
  required String campaignId,
  required String defaultCurrency,
  required String exchangeRateText,
  required List<Campana> futureCampaigns,
  required bool offerRecentPrice,
  PurchaseItemDraftData? existing,
  void Function(PurchaseItemDraftData data, String? updatedExchangeRateText)?
  onCommitAddAnother,
}) {
  return showModalBottomSheet<PurchaseItemEditorResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => PurchaseItemEditorSheet(
      campaignId: campaignId,
      defaultCurrency: defaultCurrency,
      exchangeRateText: exchangeRateText,
      futureCampaigns: futureCampaigns,
      offerRecentPrice: offerRecentPrice,
      existing: existing,
      onCommitAddAnother: onCommitAddAnother,
    ),
  );
}

class PurchaseItemEditorSheet extends ConsumerStatefulWidget {
  const PurchaseItemEditorSheet({
    super.key,
    required this.campaignId,
    required this.defaultCurrency,
    required this.exchangeRateText,
    required this.futureCampaigns,
    required this.offerRecentPrice,
    this.existing,
    this.onCommitAddAnother,
  });

  final String campaignId;
  final String defaultCurrency;
  final String exchangeRateText;
  final List<Campana> futureCampaigns;
  final bool offerRecentPrice;
  final PurchaseItemDraftData? existing;
  final void Function(
    PurchaseItemDraftData data,
    String? updatedExchangeRateText,
  )?
  onCommitAddAnother;

  @override
  ConsumerState<PurchaseItemEditorSheet> createState() =>
      _PurchaseItemEditorSheetState();
}

class _PurchaseItemEditorSheetState
    extends ConsumerState<PurchaseItemEditorSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _qtyController;
  late final TextEditingController _priceController;
  late final TextEditingController _thirdPartyNameController;
  late final TextEditingController _notesController;
  late final TextEditingController _exchangeRateController;

  Producto? _selectedProduct;
  String? _readName;
  String? _readNotes;
  String? _readSubtotalText;
  bool _saveAlias = false;
  late String _currency;
  late String _destination;
  late String _deliveryState;
  String? _destinationCampaignId;
  String? _errorMessage;
  String? _infoMessage;
  bool _allowPop = false;

  String? _initialProductId;
  late String _initialQtyText;
  late String _initialPriceText;
  late String _initialCurrency;
  late String _initialDestination;
  late String _initialDeliveryState;
  String? _initialDestinationCampaignId;
  late String _initialThirdPartyName;
  late String _initialNotes;
  late String _initialExchangeRate;
  late bool _initialSaveAlias;

  bool get _isEditMode => widget.existing != null;

  bool get _isDirty =>
      _selectedProduct?.id != _initialProductId ||
      _qtyController.text != _initialQtyText ||
      _priceController.text != _initialPriceText ||
      _currency != _initialCurrency ||
      _destination != _initialDestination ||
      _deliveryState != _initialDeliveryState ||
      _destinationCampaignId != _initialDestinationCampaignId ||
      _thirdPartyNameController.text != _initialThirdPartyName ||
      _notesController.text != _initialNotes ||
      _exchangeRateController.text != _initialExchangeRate ||
      _saveAlias != _initialSaveAlias;

  void _captureInitialSnapshot() {
    _initialProductId = _selectedProduct?.id;
    _initialQtyText = _qtyController.text;
    _initialPriceText = _priceController.text;
    _initialCurrency = _currency;
    _initialDestination = _destination;
    _initialDeliveryState = _deliveryState;
    _initialDestinationCampaignId = _destinationCampaignId;
    _initialThirdPartyName = _thirdPartyNameController.text;
    _initialNotes = _notesController.text;
    _initialExchangeRate = _exchangeRateController.text;
    _initialSaveAlias = _saveAlias;
  }

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _selectedProduct = existing?.selectedProduct;
    _readName = existing?.readName;
    _readNotes = existing?.readNotes;
    _readSubtotalText = existing?.readSubtotalText;
    _saveAlias = existing?.saveAlias ?? false;
    _currency = existing?.currency ?? widget.defaultCurrency;
    _destination = existing?.destination ?? PurchaseDestinations.campanaActual;
    _deliveryState = existing?.deliveryState ?? PurchaseDeliveryStates.recibido;
    _destinationCampaignId = existing?.destinationCampaignId;
    _qtyController = TextEditingController(text: existing?.quantityText ?? '');
    _priceController = TextEditingController(text: existing?.priceText ?? '');
    _thirdPartyNameController = TextEditingController(
      text: existing?.thirdPartyName ?? '',
    );
    _notesController = TextEditingController(text: existing?.notes ?? '');
    final initialRate = widget.exchangeRateText.trim().isEmpty
        ? '6.96'
        : widget.exchangeRateText.trim();
    _exchangeRateController = TextEditingController(text: initialRate);
    _captureInitialSnapshot();

    _qtyController.addListener(_onFieldChanged);
    _priceController.addListener(_onFieldChanged);
    _exchangeRateController.addListener(_onFieldChanged);
    _thirdPartyNameController.addListener(_onFieldChanged);
    _notesController.addListener(_onFieldChanged);
  }

  void _onFieldChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _qtyController.removeListener(_onFieldChanged);
    _priceController.removeListener(_onFieldChanged);
    _exchangeRateController.removeListener(_onFieldChanged);
    _thirdPartyNameController.removeListener(_onFieldChanged);
    _notesController.removeListener(_onFieldChanged);
    _qtyController.dispose();
    _priceController.dispose();
    _thirdPartyNameController.dispose();
    _notesController.dispose();
    _exchangeRateController.dispose();
    super.dispose();
  }

  int? _parsedExchangeRateScale4() {
    if (_currency != PurchaseCurrencies.usd) {
      return 10000;
    }
    return ScaledDecimal.tryParseLocale(
      _exchangeRateController.text,
      scale: ScaledDecimal.priceScale,
      minValue: 1,
      maxValue: 9999999999,
    );
  }

  int? _parsedQtyScale4() {
    return ScaledDecimal.tryParseLocale(
      _qtyController.text,
      scale: ScaledDecimal.quantityScale,
      minValue: 1,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
  }

  Future<bool> _shouldPreEnableSaveAlias(Producto picked) async {
    final rawRead = _readName?.trim();
    if (rawRead == null || rawRead.isEmpty) return false;
    final normRead = ProductAliasMatcher.normalize(rawRead);
    if (normRead.isEmpty) return false;
    if (normRead == ProductAliasMatcher.normalize(picked.nombreCanonico)) {
      return false;
    }
    try {
      final cached = ref.read(catalogoStreamProvider('')).value;
      final entries =
          cached ??
          await ref
              .read(catalogoRepositoryProvider)
              .watchCatalogo(query: '')
              .first;
      for (final entry in entries) {
        if (entry.producto.id != picked.id) continue;
        final alreadyAliased = entry.aliases.any(
          (alias) => ProductAliasMatcher.normalize(alias.alias) == normRead,
        );
        return !alreadyAliased;
      }
      return true;
    } catch (_) {
      return true;
    }
  }

  Future<void> _pickProduct() async {
    final picked = await showProductPickerSheet(
      context,
      selectedProductId: _selectedProduct?.id,
      campaignId: widget.campaignId,
    );
    if (picked != null && mounted) {
      final changedProduct = picked.id != _selectedProduct?.id;
      final autoAlias = changedProduct
          ? await _shouldPreEnableSaveAlias(picked)
          : _saveAlias;
      if (!mounted) return;
      setState(() {
        _selectedProduct = picked;
        _saveAlias = autoAlias;
        _errorMessage = null;
        _infoMessage = null;
      });
    }
  }

  PurchaseItemDraftData? _validateAndBuild({bool requireProduct = true}) {
    setState(() {
      _infoMessage = null;
    });
    if (!(_formKey.currentState?.validate() ?? false)) {
      return null;
    }
    if (requireProduct && _selectedProduct == null) {
      setState(() {
        _errorMessage = 'Selecciona un producto del catálogo.';
      });
      return null;
    }
    if (_currency == PurchaseCurrencies.usd &&
        _parsedExchangeRateScale4() == null) {
      setState(() {
        _errorMessage = 'Ingresa un tipo de cambio válido mayor a 0.';
      });
      return null;
    }
    final thirdParty = _thirdPartyNameController.text.trim();
    if (_destination == PurchaseDestinations.terceroPorCobrar &&
        thirdParty.isEmpty) {
      setState(() {
        _errorMessage = 'Ingresa el nombre del tercero.';
      });
      return null;
    }
    setState(() => _errorMessage = null);
    return PurchaseItemDraftData(
      selectedProduct: _selectedProduct,
      readName: _readName,
      readNotes: _readNotes,
      readSubtotalText: _readSubtotalText,
      ocrWarnings: const <String>[],
      saveAlias: _saveAlias,
      quantityText: _qtyController.text.trim(),
      priceText: _priceController.text.trim(),
      currency: _currency,
      destination: _destination,
      deliveryState: _deliveryState,
      destinationCampaignId: _destination == PurchaseDestinations.campanaFutura
          ? _destinationCampaignId
          : null,
      thirdPartyName: _destination == PurchaseDestinations.terceroPorCobrar
          ? thirdParty
          : '',
      notes: _notesController.text.trim(),
    );
  }

  String? get _updatedRateForReturn => _currency == PurchaseCurrencies.usd
      ? _exchangeRateController.text.trim()
      : null;

  void _saveAndClose() {
    final built = _validateAndBuild();
    if (built == null) {
      return;
    }
    _allowPop = true;
    Navigator.of(context).pop(
      PurchaseItemEditorResult(
        action: PurchaseItemEditorAction.save,
        data: built,
        updatedExchangeRateText: _updatedRateForReturn,
      ),
    );
  }

  void _saveAndAddAnother() {
    final callback = widget.onCommitAddAnother;
    if (callback == null) {
      return;
    }
    final built = _validateAndBuild();
    if (built == null) {
      return;
    }
    final rate = _updatedRateForReturn;
    callback(built, rate);
    setState(() {
      _selectedProduct = null;
      _readName = null;
      _readNotes = null;
      _readSubtotalText = null;
      _saveAlias = false;
      _qtyController.clear();
      _priceController.clear();
      _thirdPartyNameController.clear();
      _notesController.clear();
      _destination = PurchaseDestinations.campanaActual;
      _deliveryState = PurchaseDeliveryStates.recibido;
      _destinationCampaignId = null;
      _errorMessage = null;
      _infoMessage = 'Ítem agregado. Carga el siguiente.';
      _captureInitialSnapshot();
    });
  }

  void _splitAndClose() {
    final built = _validateAndBuild(requireProduct: false);
    if (built == null) {
      return;
    }
    _allowPop = true;
    Navigator.of(context).pop(
      PurchaseItemEditorResult(
        action: PurchaseItemEditorAction.split,
        data: built,
        updatedExchangeRateText: _updatedRateForReturn,
      ),
    );
  }

  void _removeAndClose() {
    _allowPop = true;
    Navigator.of(context).pop(
      PurchaseItemEditorResult(
        action: PurchaseItemEditorAction.remove,
        data: widget.existing ?? const PurchaseItemDraftData(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final product = _selectedProduct;
    final unitSuffix = product == null ? '' : ' (${product.unidad})';
    final currencyUnit = _currency == PurchaseCurrencies.usd ? 'USD' : 'Bs';
    final rateScale4 = _parsedExchangeRateScale4();
    final parsedQty = _parsedQtyScale4();
    final canSplit = _isEditMode && parsedQty != null && parsedQty > 1;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.92;

    String? usdEquivText;
    if (_currency == PurchaseCurrencies.usd && rateScale4 != null) {
      final parsedOrig = ScaledDecimal.tryParseLocale(
        _priceController.text,
        scale: ScaledDecimal.priceScale,
        minValue: 0,
        maxValue: ScaledDecimal.maxPriceScale4,
      );
      if (parsedOrig != null) {
        try {
          final bsScale4 = PurchaseDraft.unitPriceBs(
            unitPriceOriginal: parsedOrig,
            currency: PurchaseCurrencies.usd,
            exchangeRate: rateScale4,
          );
          final bsCents = ScaledDecimal.rescaleBigInt(
            BigInt.from(bsScale4),
            fromScale: ScaledDecimal.priceScale,
            toScale: ScaledDecimal.centsScale,
            maxValue: ScaledDecimal.maxCentsScale2,
          );
          final unitLabel = product == null ? '' : ' / ${product.unidad}';
          usdEquivText =
              'Equivale a Bs ${ScaledDecimal.format(bsCents, scale: ScaledDecimal.centsScale).replaceAll('.', ',')}$unitLabel';
        } on RangeError {
          usdEquivText = null;
        } on ArgumentError {
          usdEquivText = null;
        }
      }
    }

    final showAddAnother = !_isEditMode && widget.onCommitAddAnother != null;
    final dirty = _isDirty && !_allowPop;

    return DirtyFormGuard(
      isDirty: dirty,
      isSaving: false,
      child: SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 10, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _isEditMode ? 'Editar ítem' : 'Agregar ítem',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Cerrar',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: () => closeFormSheet(
                          context,
                          isDirty: dirty,
                          isSaving: false,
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
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_infoMessage != null) ...[
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: semantic.successBg,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              _infoMessage!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: semantic.successFg,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                        if (_errorMessage != null) ...[
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: colorScheme.errorContainer,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              _errorMessage!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onErrorContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                        if (_readName != null && _readName!.trim().isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              'Producto leído: $_readName',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        if (_readNotes != null && _readNotes!.trim().isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              'Anotación: $_readNotes',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: _pickProduct,
                          icon: const Icon(Icons.search),
                          label: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              product == null
                                  ? 'Buscar producto (nombre o alias) *'
                                  : '${product.nombreCanonico} (${product.unidad})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        if (product != null &&
                            _readName != null &&
                            _readName!.trim().isNotEmpty &&
                            ProductAliasMatcher.normalize(_readName!) !=
                                ProductAliasMatcher.normalize(
                                  product.nombreCanonico,
                                ))
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            value: _saveAlias,
                            onChanged: (value) =>
                                setState(() => _saveAlias = value ?? false),
                            title: const Text('Guardar nombre leído como alias'),
                          ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'Moneda:',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 48),
                              child: SegmentedButton<String>(
                                showSelectedIcon: false,
                                style: const ButtonStyle(
                                  tapTargetSize: MaterialTapTargetSize.padded,
                                  visualDensity: VisualDensity.compact,
                                ),
                                segments: const [
                                  ButtonSegment<String>(
                                    value: PurchaseCurrencies.bob,
                                    label: Text('Bs'),
                                  ),
                                  ButtonSegment<String>(
                                    value: PurchaseCurrencies.usd,
                                    label: Text('\$us'),
                                  ),
                                ],
                                selected: <String>{_currency},
                                onSelectionChanged: (selection) {
                                  if (selection.isNotEmpty) {
                                    setState(() {
                                      _currency = selection.first;
                                      _errorMessage = null;
                                    });
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                        if (_currency == PurchaseCurrencies.usd) ...[
                          const SizedBox(height: 10),
                          FieldDecimalInput(
                            controller: _exchangeRateController,
                            showDecimalKey: true,
                            decoration: const InputDecoration(
                              labelText: 'Tipo de cambio *',
                              hintText: 'Ej. 6,96',
                            ),
                            validator: (value) {
                              if (_currency != PurchaseCurrencies.usd) {
                                return null;
                              }
                              final parsed = ScaledDecimal.tryParseLocale(
                                value ?? '',
                                scale: ScaledDecimal.priceScale,
                                minValue: 1,
                                maxValue: 9999999999,
                              );
                              return parsed == null ? 'Ingresa TC > 0' : null;
                            },
                          ),
                        ],
                        const SizedBox(height: 10),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: FieldDecimalInput(
                                controller: _qtyController,
                                decoration: InputDecoration(
                                  labelText: 'Cantidad$unitSuffix *',
                                  hintText: 'Ej. 20',
                                ),
                                validator: (value) {
                                  final parsed = ScaledDecimal.tryParseLocale(
                                    value ?? '',
                                    scale: ScaledDecimal.quantityScale,
                                    minValue: 1,
                                    maxValue: ScaledDecimal.maxQuantityScale4,
                                  );
                                  return parsed == null ? 'Cantidad > 0' : null;
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: FieldDecimalInput(
                                controller: _priceController,
                                showDecimalKey: true,
                                decoration: InputDecoration(
                                  labelText: 'Precio unit. ($currencyUnit) *',
                                  hintText: 'Ej. 80,00',
                                ),
                                validator: (value) {
                                  final trimmed = value?.trim() ?? '';
                                  if (trimmed.isEmpty) {
                                    return 'Ingresa precio';
                                  }
                                  final parsed = ScaledDecimal.tryParseLocale(
                                    trimmed,
                                    scale: ScaledDecimal.priceScale,
                                    minValue: 0,
                                    maxValue: ScaledDecimal.maxPriceScale4,
                                  );
                                  return parsed == null
                                      ? 'Precio inválido'
                                      : null;
                                },
                              ),
                            ),
                          ],
                        ),
                        if (usdEquivText != null) ...[
                          const SizedBox(height: 4),
                          Align(
                            alignment: Alignment.centerRight,
                            child: Text(
                              usdEquivText,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        if (widget.offerRecentPrice && product != null)
                          PurchasePriceSuggestion(
                            campaignId: widget.campaignId,
                            productId: product.id,
                            currency: _currency,
                            controller: _priceController,
                          ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          key: ValueKey<String>('dest_$_destination'),
                          initialValue: _destination,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Destino *',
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
                              setState(() {
                                _destination = value;
                                _errorMessage = null;
                              });
                            }
                          },
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                          key: ValueKey<String>('deliv_$_deliveryState'),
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
                        if (_destination ==
                            PurchaseDestinations.terceroPorCobrar) ...[
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _thirdPartyNameController,
                            decoration: const InputDecoration(
                              labelText: 'Nombre del tercero *',
                              hintText: 'Ej. Ing. Pérez',
                            ),
                            maxLength: 120,
                            validator: (value) {
                              if (_destination !=
                                  PurchaseDestinations.terceroPorCobrar) {
                                return null;
                              }
                              final trimmed = value?.trim() ?? '';
                              if (trimmed.isEmpty) {
                                return 'Ingresa el nombre del tercero.';
                              }
                              return null;
                            },
                          ),
                        ],
                        if (_destination ==
                                PurchaseDestinations.campanaFutura &&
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
                                  child: Text(
                                    c.nombre,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ],
                            onChanged: (value) =>
                                setState(() => _destinationCampaignId = value),
                          ),
                        ],
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _notesController,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText: 'Observaciones (opcional)',
                          ),
                        ),
                        if (_isEditMode) ...[
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.end,
                            children: [
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                ),
                                onPressed: canSplit ? _splitAndClose : null,
                                icon: const Icon(Icons.call_split, size: 18),
                                label: const Text('Dividir'),
                              ),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: colorScheme.error,
                                  minimumSize: const Size(48, 48),
                                ),
                                onPressed: _removeAndClose,
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                ),
                                label: const Text('Quitar'),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                  child: showAddAnother
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            FilledButton.tonalIcon(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(48),
                              ),
                              onPressed: _saveAndAddAnother,
                              icon: const Icon(Icons.playlist_add),
                              label: const Text('Guardar y agregar otro'),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      minimumSize: const Size.fromHeight(48),
                                    ),
                                    onPressed: () => closeFormSheet(
                                      context,
                                      isDirty: dirty,
                                      isSaving: false,
                                    ),
                                    child: const Text('Cancelar'),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: FilledButton(
                                    style: FilledButton.styleFrom(
                                      minimumSize: const Size.fromHeight(48),
                                    ),
                                    onPressed: _saveAndClose,
                                    child: const Text('Guardar'),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        )
                      : Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(48),
                                ),
                                onPressed: () => closeFormSheet(
                                  context,
                                  isDirty: dirty,
                                  isSaving: false,
                                ),
                                child: const Text('Cancelar'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(48),
                                ),
                                onPressed: _saveAndClose,
                                child: const Text('Guardar'),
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
    ),
    );
  }
}
