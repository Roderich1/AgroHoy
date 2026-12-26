import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/dirty_form_guard.dart';
import '../../../core/widgets/field_decimal_input.dart';
import '../../catalogo/data/catalogo_providers.dart';
import '../../compras/presentation/product_picker_sheet.dart';
import '../../inventario/presentation/bodega_providers.dart';
import '../data/seed_treatment_repository.dart';
import '../domain/application_models.dart'
    show ApplicationLotOption, LotSelectionCatalog;
import 'application_ui.dart';
import 'lot_allocation_picker_sheet.dart';
import 'seed_treatments_sheet.dart';

/// Rich result returned by [showSeedTreatmentItemEditorWithMeta].
class SeedTreatmentItemEditorResult {
  const SeedTreatmentItemEditorResult({
    this.draft,
    this.product,
    this.lotMeta = const <String, ApplicationLotOption>{},
    this.removed = false,
  });

  final SeedTreatmentLineDraft? draft;
  final Producto? product;
  final Map<String, ApplicationLotOption> lotMeta;
  final bool removed;
}

/// Opens a reusable modal bottom sheet to add a new seed-treatment line or
/// replace an existing active line with full manual/FIFO lot selection support.
///
/// Backwards-compatible wrapper used by `SeedTreatmentDetail`.
Future<SeedTreatmentLineDraft?> showSeedTreatmentItemEditorSheet(
  BuildContext context, {
  required String campaignId,
  required String plotId,
  required SeedTreatmentBasis basis,
  SeedTreatmentItemDetail? existingItem,
  bool initialAllowCommonPrepaid = false,
  StockShortagePolicy initialShortagePolicy = StockShortagePolicy.block,
}) async {
  final result = await showSeedTreatmentItemEditorWithMeta(
    context,
    campaignId: campaignId,
    plotId: plotId,
    basis: basis,
    existingItem: existingItem,
    initialAllowCommonPrepaid: initialAllowCommonPrepaid,
    initialShortagePolicy: initialShortagePolicy,
  );
  if (result == null || result.removed) {
    return null;
  }
  return result.draft;
}

/// Rich modal editor for seed-treatment lines supporting
/// `Guardar y agregar otro`, `Quitar`, and nullable plot/basis.
Future<SeedTreatmentItemEditorResult?> showSeedTreatmentItemEditorWithMeta(
  BuildContext context, {
  required String campaignId,
  String? plotId,
  SeedTreatmentBasis? basis,
  SeedTreatmentItemDetail? existingItem,
  SeedTreatmentLineDraft? initialDraft,
  Producto? initialProduct,
  Map<String, ApplicationLotOption> initialManualLotMeta =
      const <String, ApplicationLotOption>{},
  bool initialAllowCommonPrepaid = false,
  StockShortagePolicy initialShortagePolicy = StockShortagePolicy.block,
  bool allowAddAnother = false,
  bool allowRemove = false,
  void Function(
    SeedTreatmentLineDraft draft,
    Producto product,
    Map<String, ApplicationLotOption> lotMeta,
  )?
  onCommitAddAnother,
}) {
  return showModalBottomSheet<SeedTreatmentItemEditorResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => SeedTreatmentItemEditorSheet(
      campaignId: campaignId,
      plotId: plotId,
      basis: basis,
      existingItem: existingItem,
      initialDraft: initialDraft,
      initialProduct: initialProduct,
      initialManualLotMeta: initialManualLotMeta,
      initialAllowCommonPrepaid: initialAllowCommonPrepaid,
      initialShortagePolicy: initialShortagePolicy,
      allowAddAnother: allowAddAnother,
      allowRemove: allowRemove,
      onCommitAddAnother: onCommitAddAnother,
    ),
  );
}

class SeedTreatmentItemEditorSheet extends ConsumerStatefulWidget {
  const SeedTreatmentItemEditorSheet({
    super.key,
    required this.campaignId,
    this.plotId,
    this.basis,
    this.existingItem,
    this.initialDraft,
    this.initialProduct,
    this.initialManualLotMeta = const <String, ApplicationLotOption>{},
    this.initialAllowCommonPrepaid = false,
    this.initialShortagePolicy = StockShortagePolicy.block,
    this.allowAddAnother = false,
    this.allowRemove = false,
    this.onCommitAddAnother,
  });

  final String campaignId;
  final String? plotId;
  final SeedTreatmentBasis? basis;
  final SeedTreatmentItemDetail? existingItem;
  final SeedTreatmentLineDraft? initialDraft;
  final Producto? initialProduct;
  final Map<String, ApplicationLotOption> initialManualLotMeta;
  final bool initialAllowCommonPrepaid;
  final StockShortagePolicy initialShortagePolicy;
  final bool allowAddAnother;
  final bool allowRemove;
  final void Function(
    SeedTreatmentLineDraft draft,
    Producto product,
    Map<String, ApplicationLotOption> lotMeta,
  )?
  onCommitAddAnother;

  @override
  ConsumerState<SeedTreatmentItemEditorSheet> createState() =>
      _SeedTreatmentItemEditorSheetState();
}

class _SeedTreatmentItemEditorSheetState
    extends ConsumerState<SeedTreatmentItemEditorSheet> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _valueController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();

  Producto? _selectedProduct;
  String? _initialProductId;
  String _mode = SeedTreatmentCalculationModes.dosisTnSemilla;
  late bool _allowCommonPrepaid;
  late StockShortagePolicy _shortagePolicy;
  List<ManualLotAllocation> _manualAllocations = const <ManualLotAllocation>[];
  Map<String, ApplicationLotOption> _manualLotMeta =
      const <String, ApplicationLotOption>{};
  String? _errorMessage;
  String? _infoMessage;
  bool _isPickingLots = false;
  bool _allowPop = false;
  int _stockCheckSeq = 0;
  int? _availableStockScale4;

  String? _initialSnapshotProductId;
  late String _initialMode;
  late String _initialValueText;
  late String _initialNotesText;
  late bool _initialAllowCommonPrepaidSnapshot;
  late StockShortagePolicy _initialShortagePolicySnapshot;
  late String _initialManualSignature;

  String _manualSignature(List<ManualLotAllocation> allocations) =>
      allocations.map((a) => '${a.lotId}:${a.quantityScale4}').join('|');

  void _captureInitialSnapshot() {
    _initialSnapshotProductId = _selectedProduct?.id ?? _initialProductId;
    _initialMode = _mode;
    _initialValueText = _valueController.text;
    _initialNotesText = _notesController.text;
    _initialAllowCommonPrepaidSnapshot = _allowCommonPrepaid;
    _initialShortagePolicySnapshot = _shortagePolicy;
    _initialManualSignature = _manualSignature(_manualAllocations);
  }

  bool get _isDirty =>
      (_selectedProduct?.id ?? _initialProductId) !=
          _initialSnapshotProductId ||
      _mode != _initialMode ||
      _valueController.text != _initialValueText ||
      _notesController.text != _initialNotesText ||
      _allowCommonPrepaid != _initialAllowCommonPrepaidSnapshot ||
      _shortagePolicy != _initialShortagePolicySnapshot ||
      _manualSignature(_manualAllocations) != _initialManualSignature;

  bool get _isEditMode =>
      widget.existingItem != null || widget.initialDraft != null;

  @override
  void initState() {
    super.initState();
    _allowCommonPrepaid = widget.initialAllowCommonPrepaid;
    _shortagePolicy = widget.initialShortagePolicy;
    final existing = widget.existingItem;
    final initialDraft = widget.initialDraft;

    if (initialDraft != null) {
      _selectedProduct = widget.initialProduct;
      _initialProductId = initialDraft.productId;
      _mode = initialDraft.mode;
      _allowCommonPrepaid = initialDraft.allowCommonPrepaid;
      _shortagePolicy = initialDraft.shortagePolicy;
      _manualAllocations = List<ManualLotAllocation>.of(
        initialDraft.manualAllocations,
      );
      _manualLotMeta = Map<String, ApplicationLotOption>.of(
        widget.initialManualLotMeta,
      );
      if (initialDraft.mode == SeedTreatmentCalculationModes.dosisTnSemilla &&
          initialDraft.dosePerTonneScale6 != null) {
        _valueController.text = ScaledDecimal.format(
          initialDraft.dosePerTonneScale6!,
          scale: ScaledDecimal.doseScale,
          trimTrailingZeros: true,
        );
      } else if (initialDraft.quantityScale4 != null) {
        _valueController.text = ScaledDecimal.format(
          initialDraft.quantityScale4!,
          scale: ScaledDecimal.quantityScale,
          trimTrailingZeros: true,
        );
      }
      _notesController.text = initialDraft.notes ?? '';
      if (_selectedProduct == null) {
        _hydrateInitialProduct(initialDraft.productId);
      }
      _refreshLiveStock();
    } else if (existing != null) {
      _initialProductId = existing.productId;
      _mode = existing.mode;
      if (existing.mode == SeedTreatmentCalculationModes.dosisTnSemilla &&
          existing.dosePerTonneScale6 != null) {
        _valueController.text = ScaledDecimal.format(
          existing.dosePerTonneScale6!,
          scale: ScaledDecimal.doseScale,
          trimTrailingZeros: true,
        );
      } else {
        _valueController.text = ScaledDecimal.format(
          existing.quantityScale4,
          scale: ScaledDecimal.quantityScale,
          trimTrailingZeros: true,
        );
      }
      _notesController.text = existing.notes ?? '';
      if (existing.pendingQuantityScale4 > 0) {
        _shortagePolicy = StockShortagePolicy.pendingInvoice;
      }
      _hydrateInitialProduct(existing.productId);
      _refreshLiveStock();
    }
    _captureInitialSnapshot();
    _valueController.addListener(_onValueChanged);
    _notesController.addListener(_onValueChanged);
  }

  Future<void> _refreshLiveStock() async {
    final seq = ++_stockCheckSeq;
    final productId = _selectedProduct?.id ?? _initialProductId;
    if (productId == null || productId.trim().isEmpty) {
      if (mounted && _availableStockScale4 != null) {
        setState(() => _availableStockScale4 = null);
      }
      return;
    }
    try {
      int total = 0;
      final plotId = widget.plotId?.trim();
      if (plotId != null && plotId.isNotEmpty) {
        final catalog = await ref
            .read(seedTreatmentRepositoryProvider)
            .inspectSelectableLots(
              plotId: plotId,
              productId: productId,
              allowCommonPrepaid: _allowCommonPrepaid,
            );
        for (final lot in catalog.eligibleLots) {
          total = ScaledDecimal.safeAdd(
            total,
            lot.quantity,
            minValue: 0,
            maxValue: ScaledDecimal.maxQuantityScale4,
          );
        }
      } else {
        final layers = await ref
            .read(inventarioRepositoryProvider)
            .watchStockLayers(
              widget.campaignId,
              productId: productId,
              allowCommonPrepaid: _allowCommonPrepaid,
            )
            .first;
        for (final lot in layers) {
          total = ScaledDecimal.safeAdd(
            total,
            lot.cantidadDisponible,
            minValue: 0,
            maxValue: ScaledDecimal.maxQuantityScale4,
          );
        }
      }
      if (!mounted || seq != _stockCheckSeq) {
        return;
      }
      setState(() => _availableStockScale4 = total);
    } catch (_) {
      if (!mounted || seq != _stockCheckSeq) {
        return;
      }
      setState(() => _availableStockScale4 = null);
    }
  }

  Future<void> _hydrateInitialProduct(String productId) async {
    final product = await ref
        .read(catalogoRepositoryProvider)
        .getProductoById(productId);
    if (!mounted || product == null || _initialProductId != productId) {
      return;
    }
    setState(() {
      _selectedProduct ??= product;
    });
    _refreshLiveStock();
  }

  void _onValueChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _valueController.removeListener(_onValueChanged);
    _notesController.removeListener(_onValueChanged);
    _valueController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  int? _parsedValueScaled() {
    final text = _valueController.text.trim();
    if (text.isEmpty) {
      return null;
    }
    final isDose = _mode == SeedTreatmentCalculationModes.dosisTnSemilla;
    return ScaledDecimal.tryParseLocale(
      text,
      scale: isDose ? ScaledDecimal.doseScale : ScaledDecimal.quantityScale,
      minValue: 1,
      maxValue: isDose
          ? ScaledDecimal.maxDoseScale6
          : ScaledDecimal.maxQuantityScale4,
    );
  }

  int? _derivedQuantityScale4() {
    final raw = _parsedValueScaled();
    if (raw == null) {
      return null;
    }
    if (_mode == SeedTreatmentCalculationModes.cantidadFija) {
      return raw <= ScaledDecimal.maxQuantityScale4 ? raw : null;
    }
    final basis = widget.basis;
    if (basis == null) {
      return null;
    }
    if (raw > ScaledDecimal.maxDoseScale6) {
      return null;
    }
    try {
      final qty = basis.quantityForDose(raw);
      return qty > 0 && qty <= ScaledDecimal.maxQuantityScale4 ? qty : null;
    } on ArgumentError {
      return null;
    }
  }

  int? _equivalentDosePerTonneScale6(int quantityScale4) {
    final basis = widget.basis;
    if (basis == null) {
      return null;
    }
    final denom = basis.tonnesScale7;
    if (denom <= BigInt.zero || quantityScale4 <= 0) {
      return null;
    }
    final num = BigInt.from(quantityScale4) * BigInt.from(1000000000);
    final half = denom ~/ BigInt.two;
    final rounded = (num + half) ~/ denom;
    if (!rounded.isValidInt || rounded <= BigInt.zero) {
      return null;
    }
    final value = rounded.toInt();
    return value <= ScaledDecimal.maxDoseScale6 ? value : null;
  }

  void _clearManualAllocations() {
    _manualAllocations = const <ManualLotAllocation>[];
    _manualLotMeta = const <String, ApplicationLotOption>{};
  }

  Future<void> _pickProduct() async {
    final picked = await showProductPickerSheet(
      context,
      selectedProductId: _selectedProduct?.id ?? _initialProductId,
      campaignId: widget.campaignId,
    );
    if (!mounted || picked == null) {
      return;
    }
    setState(() {
      if (_selectedProduct?.id != picked.id) {
        _clearManualAllocations();
      }
      _selectedProduct = picked;
      _initialProductId = picked.id;
      _errorMessage = null;
      _infoMessage = null;
    });
    _refreshLiveStock();
  }

  Future<void> _pickManualLots() async {
    final plotId = widget.plotId;
    final product = _selectedProduct;
    final targetQty = _derivedQuantityScale4();
    if (plotId == null ||
        plotId.trim().isEmpty ||
        product == null ||
        targetQty == null ||
        _isPickingLots) {
      return;
    }
    setState(() {
      _isPickingLots = true;
      _errorMessage = null;
    });
    try {
      final repo = ref.read(seedTreatmentRepositoryProvider);
      final LotSelectionCatalog catalog = await repo.inspectSelectableLots(
        plotId: plotId,
        productId: product.id,
        allowCommonPrepaid: _allowCommonPrepaid,
      );
      if (!mounted) {
        return;
      }
      setState(() => _isPickingLots = false);
      var effectiveAllowCommon = _allowCommonPrepaid;
      var latestLots = catalog.eligibleLots;
      final picked = await showLotAllocationPickerSheet(
        context,
        productName: product.nombreCanonico,
        unit: product.unidad,
        targetQuantityScale4: targetQty,
        lots: catalog.eligibleLots,
        shortagePolicy: _shortagePolicy,
        initialAllocations: _manualAllocations,
        allowCommonPrepaid: _allowCommonPrepaid,
        hasHiddenCommonPrepaid: catalog.hasHiddenCommonPrepaid,
        foreignBlockedLots: catalog.foreignOwnerBlockedLots,
        onReloadLots: (includeCommon) async {
          final reloaded = await repo.listSelectableLots(
            plotId: plotId,
            productId: product.id,
            allowCommonPrepaid: includeCommon,
          );
          latestLots = reloaded;
          return reloaded;
        },
        onAllowCommonPrepaidChanged: (value) {
          effectiveAllowCommon = value;
        },
      );
      if (!mounted || picked == null) {
        return;
      }
      setState(() {
        _allowCommonPrepaid = effectiveAllowCommon;
        if (picked.isEmpty) {
          _clearManualAllocations();
        } else {
          _manualAllocations = picked;
          _manualLotMeta = <String, ApplicationLotOption>{
            for (final lot in latestLots) lot.lotId: lot,
          };
        }
      });
      _refreshLiveStock();
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isPickingLots = false;
        _errorMessage = mapSeedTreatmentErrorMessage(error);
      });
    }
  }

  SeedTreatmentLineDraft? _validateAndBuild() {
    setState(() => _infoMessage = null);
    final productId = _selectedProduct?.id ?? _initialProductId;
    if (productId == null || productId.trim().isEmpty) {
      setState(() {
        _errorMessage = 'Selecciona un producto del catálogo.';
      });
      return null;
    }
    if (!(_formKey.currentState?.validate() ?? false)) {
      return null;
    }
    final rawValue = _parsedValueScaled();
    if (rawValue == null) {
      setState(() {
        _errorMessage = 'Ingresa un valor válido mayor a 0.';
      });
      return null;
    }
    final derivedQty = _derivedQuantityScale4();
    if (_manualAllocations.isNotEmpty && derivedQty != null) {
      var manualSum = 0;
      for (final entry in _manualAllocations) {
        manualSum = ScaledDecimal.safeAdd(
          manualSum,
          entry.quantityScale4,
          minValue: 0,
          maxValue: ScaledDecimal.maxQuantityScale4,
        );
      }
      final mismatch =
          manualSum != derivedQty &&
          !(_shortagePolicy == StockShortagePolicy.pendingInvoice &&
              manualSum < derivedQty);
      if (mismatch) {
        setState(() {
          _errorMessage =
              'El reparto manual debe coincidir con la cantidad calculada o volver a FIFO.';
        });
        return null;
      }
    }

    final isDoseMode = _mode == SeedTreatmentCalculationModes.dosisTnSemilla;
    final trimmedNotes = _notesController.text.trim();
    setState(() => _errorMessage = null);
    return SeedTreatmentLineDraft(
      productId: productId,
      mode: _mode,
      dosePerTonneScale6: isDoseMode ? rawValue : null,
      quantityScale4: isDoseMode ? null : rawValue,
      allowCommonPrepaid: _allowCommonPrepaid,
      shortagePolicy: _shortagePolicy,
      manualAllocations: _manualAllocations,
      notes: trimmedNotes.isEmpty ? null : trimmedNotes,
    );
  }

  void _submit() {
    final draft = _validateAndBuild();
    if (draft == null) {
      return;
    }
    _allowPop = true;
    Navigator.of(context).pop(
      SeedTreatmentItemEditorResult(
        draft: draft,
        product: _selectedProduct,
        lotMeta: _manualLotMeta,
      ),
    );
  }

  void _submitAndAddAnother() {
    final callback = widget.onCommitAddAnother;
    if (callback == null) {
      return;
    }
    final draft = _validateAndBuild();
    final product = _selectedProduct;
    if (draft == null || product == null) {
      return;
    }
    callback(draft, product, _manualLotMeta);
    setState(() {
      _selectedProduct = null;
      _initialProductId = null;
      _availableStockScale4 = null;
      _stockCheckSeq++;
      _valueController.clear();
      _notesController.clear();
      _clearManualAllocations();
      _errorMessage = null;
      _infoMessage = 'Insumo agregado. Carga el siguiente.';
      _captureInitialSnapshot();
    });
  }

  void _remove() {
    _allowPop = true;
    Navigator.of(context).pop(
      const SeedTreatmentItemEditorResult(removed: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final existing = widget.existingItem;
    final isEdit = _isEditMode;
    final product = _selectedProduct;
    final unit = product?.unidad ?? existing?.unit;
    final displayProductLabel = product != null
        ? '${product.nombreCanonico} (${product.unidad})'
        : existing != null
        ? '${existing.productName} (${existing.unit})'
        : 'Buscar producto del catálogo *';
    final isDoseMode = _mode == SeedTreatmentCalculationModes.dosisTnSemilla;
    final derivedQty = _derivedQuantityScale4();
    final eqDose = !isDoseMode && derivedQty != null
        ? _equivalentDosePerTonneScale6(derivedQty)
        : null;
    final activeProductId = product?.id ?? _initialProductId;
    final hasPlot = widget.plotId != null && widget.plotId!.trim().isNotEmpty;
    final canPickLots =
        hasPlot &&
        activeProductId != null &&
        derivedQty != null &&
        !_isPickingLots;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.92;
    final tonnesLabel = widget.basis != null
        ? formatSeedTonnesScale7(widget.basis!.tonnesScale7)
        : null;
    final showAddAnother =
        !isEdit && widget.allowAddAnother && widget.onCommitAddAnother != null;
    final dirty = _isDirty && !_allowPop;

    final String? helperText;
    if (isDoseMode && derivedQty != null && tonnesLabel != null) {
      helperText =
          'Cantidad calculada: ${formatQuantityValue(derivedQty, unit: unit)} ($tonnesLabel tn)';
    } else if (isDoseMode && widget.basis == null) {
      helperText = 'Ingresa bolsas y peso por bolsa para calcular la cantidad.';
    } else if (!isDoseMode && eqDose != null && tonnesLabel != null) {
      helperText =
          'Equivalente aprox.: ${ScaledDecimal.format(eqDose, scale: ScaledDecimal.doseScale, trimTrailingZeros: true)} ${unit ?? ''}/tn ($tonnesLabel tn)';
    } else {
      helperText = null;
    }

    return DirtyFormGuard(
      isDirty: dirty,
      isSaving: _isPickingLots,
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
                          isEdit ? 'Editar insumo' : 'Agregar insumo',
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
                          isSaving: _isPickingLots,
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
                          ApplicationErrorBanner(message: _errorMessage!),
                          const SizedBox(height: 12),
                        ],
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: _pickProduct,
                          icon: const Icon(Icons.search),
                          label: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              displayProductLabel,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        SegmentedButton<String>(
                          showSelectedIcon: false,
                          style: SegmentedButton.styleFrom(
                            minimumSize: const Size(0, 48),
                            tapTargetSize: MaterialTapTargetSize.padded,
                          ),
                          segments: const [
                            ButtonSegment<String>(
                              value: SeedTreatmentCalculationModes.dosisTnSemilla,
                              label: Text('Dosis / TN'),
                            ),
                            ButtonSegment<String>(
                              value: SeedTreatmentCalculationModes.cantidadFija,
                              label: Text('Cantidad fija'),
                            ),
                          ],
                          selected: <String>{_mode},
                          onSelectionChanged: (selection) {
                            if (selection.isEmpty) {
                              return;
                            }
                            final nextMode = selection.first;
                            if (nextMode == _mode) {
                              return;
                            }
                            setState(() {
                              _mode = nextMode;
                              _clearManualAllocations();
                              _errorMessage = null;
                            });
                          },
                        ),
                        const SizedBox(height: 12),
                        FieldDecimalInput(
                          controller: _valueController,
                          showDecimalKey: true,
                          decoration: InputDecoration(
                            labelText: isDoseMode
                                ? (unit == null
                                      ? 'Dosis por TN *'
                                      : 'Dosis ($unit/tn) *')
                                : (unit == null
                                      ? 'Cantidad fija *'
                                      : 'Cantidad ($unit) *'),
                            helperText: helperText,
                          ),
                          validator: (value) {
                            final trimmed = value?.trim() ?? '';
                            if (trimmed.isEmpty) {
                              return 'Ingresa un valor mayor a 0.';
                            }
                            final scale = isDoseMode
                                ? ScaledDecimal.doseScale
                                : ScaledDecimal.quantityScale;
                            final max = isDoseMode
                                ? ScaledDecimal.maxDoseScale6
                                : ScaledDecimal.maxQuantityScale4;
                            final parsed = ScaledDecimal.tryParseLocale(
                              trimmed,
                              scale: scale,
                              minValue: 1,
                              maxValue: max,
                            );
                            if (parsed == null) {
                              return 'Valor inválido.';
                            }
                            return null;
                          },
                        ),
                        if (activeProductId != null &&
                            _availableStockScale4 != null) ...[
                          const SizedBox(height: 8),
                          LiveStockAvailabilityBanner(
                            neededScale4: derivedQty,
                            availableScale4: _availableStockScale4!,
                            unit: unit ?? '',
                            shortagePolicy: _shortagePolicy,
                          ),
                        ],
                        const SizedBox(height: 8),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Usar prepagado común'),
                          subtitle: Text(
                            'Permite consumir saldo prepagado sin dueño asignado.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          value: _allowCommonPrepaid,
                          onChanged: (value) {
                            setState(() {
                              _allowCommonPrepaid = value;
                              if (!value) {
                                _clearManualAllocations();
                              }
                            });
                            _refreshLiveStock();
                          },
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<StockShortagePolicy>(
                          key: ValueKey<StockShortagePolicy>(_shortagePolicy),
                          initialValue: _shortagePolicy,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Si falta stock',
                          ),
                          items: const [
                            DropdownMenuItem<StockShortagePolicy>(
                              value: StockShortagePolicy.block,
                              child: Text('Bloquear si no alcanza'),
                            ),
                            DropdownMenuItem<StockShortagePolicy>(
                              value: StockShortagePolicy.pendingInvoice,
                              child: Text('Dejar pendiente de factura'),
                            ),
                          ],
                          onChanged: (value) {
                            if (value != null) {
                              setState(() => _shortagePolicy = value);
                            }
                          },
                        ),
                        const SizedBox(height: 12),
                        LotAllocationOriginSection(
                          unit: unit ?? '',
                          targetQuantityScale4: derivedQty ?? 0,
                          shortagePolicy: _shortagePolicy,
                          manualAllocations: _manualAllocations,
                          manualLotMeta: _manualLotMeta,
                          enabled: canPickLots,
                          onPickLots: _pickManualLots,
                          onResetFifo: () => setState(_clearManualAllocations),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _notesController,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText: 'Observaciones (opcional)',
                          ),
                        ),
                        if (isEdit && widget.allowRemove) ...[
                          const SizedBox(height: 12),
                          Align(
                            alignment: Alignment.centerRight,
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: colorScheme.error,
                                minimumSize: const Size(48, 48),
                              ),
                              onPressed: _remove,
                              icon: const Icon(Icons.delete_outline, size: 18),
                              label: const Text('Quitar'),
                            ),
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
                              onPressed: _submitAndAddAnother,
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
                                      isSaving: _isPickingLots,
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
                                    onPressed: _submit,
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
                                  isSaving: _isPickingLots,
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
                                onPressed: _submit,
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
