import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/dirty_form_guard.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../../core/widgets/field_decimal_input.dart';
import '../../../core/widgets/status_badge.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../campanas/domain/campana_models.dart';
import '../../compras/presentation/product_picker_sheet.dart';
import '../data/aplicaciones_repository.dart';
import 'application_item_editor_sheet.dart';
import 'application_providers.dart';

final _campaignActiveLotsProvider = StreamProvider.autoDispose
    .family<List<LoteStock>, String>((ref, campaignId) {
      final db = ref.watch(appDatabaseProvider);
      return (db.select(db.lotesStock)
            ..where((t) => t.campanaId.equals(campaignId))
            ..orderBy([
              (t) => OrderingTerm.asc(t.fechaIngreso),
              (t) => OrderingTerm.asc(t.id),
            ]))
          .watch()
          .map(
            (rows) => rows
                .where((lot) => lot.cantidadDisponible > 0)
                .toList(growable: false),
          );
    });

/// Opens a modal bottom sheet to clone an application's active recipe onto one
/// or more target plots within the same campaign, with optional stage change,
/// editable doses/modes, extra products, and single-target manual lot picking.
Future<List<String>?> showCloneApplicationSheet(
  BuildContext context, {
  required ApplicationDetail detail,
  Set<String>? initialTargetPlotIds,
}) async {
  return showModalBottomSheet<List<String>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => CloneApplicationSheet(
      detail: detail,
      initialTargetPlotIds: initialTargetPlotIds,
    ),
  );
}

class _CloneDraftLine {
  _CloneDraftLine({
    required this.key,
    required this.productId,
    required this.productName,
    required this.unit,
    required this.mode,
    required String initialValue,
    required this.isAdded,
  }) : valueController = TextEditingController(text: initialValue);

  final String key;
  String productId;
  String productName;
  String unit;
  String mode;
  final bool isAdded;
  bool included = true;
  bool allowCommonPrepaid = false;
  final TextEditingController valueController;
  List<ManualLotAllocation> manualAllocations = const <ManualLotAllocation>[];
  Map<String, ApplicationLotOption> manualLotMeta =
      const <String, ApplicationLotOption>{};

  void clearManualLots() {
    manualAllocations = const <ManualLotAllocation>[];
    manualLotMeta = const <String, ApplicationLotOption>{};
  }

  void dispose() {
    valueController.dispose();
  }
}

/// Modal bottom sheet configuring target stage, plots, editable recipe lines,
/// date, observations, and live stock availability previews.
class CloneApplicationSheet extends ConsumerStatefulWidget {
  const CloneApplicationSheet({
    super.key,
    required this.detail,
    this.initialTargetPlotIds,
  });

  final ApplicationDetail detail;
  final Set<String>? initialTargetPlotIds;

  @override
  ConsumerState<CloneApplicationSheet> createState() =>
      _CloneApplicationSheetState();
}

class _CloneApplicationSheetState extends ConsumerState<CloneApplicationSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _dateController;
  final TextEditingController _notesController = TextEditingController();
  final Map<String, TextEditingController> _areaControllers =
      <String, TextEditingController>{};
  late final List<_CloneDraftLine> _lines;
  final Set<String> _selectedPlotIds = <String>{};

  String? _selectedStageId;
  bool _didEnsureStages = false;
  int _nextAddedLineId = 1;
  bool _allowCommonPrepaid = false;
  bool _allowPendingShortage = false;
  bool _isSaving = false;
  bool _allowPop = false;
  String? _errorMessage;

  late final String _initialDate;
  late final Set<String> _initialPlotIds;
  late final String _initialLinesSignature;

  String _linesSignature() => _lines
      .map(
        (l) =>
            '${l.key}:${l.productId}:${l.mode}:${l.included}:${l.allowCommonPrepaid}:${l.valueController.text}:${l.manualAllocations.length}',
      )
      .join('|');

  bool get _isDirty =>
      _selectedStageId != null ||
      _dateController.text != _initialDate ||
      _notesController.text.isNotEmpty ||
      _allowCommonPrepaid ||
      _allowPendingShortage ||
      _selectedPlotIds.length != _initialPlotIds.length ||
      !_selectedPlotIds.containsAll(_initialPlotIds) ||
      _areaControllers.values.any((c) => c.text.trim().isNotEmpty) ||
      _linesSignature() != _initialLinesSignature;

  List<ApplicationItemDetail> get _activeItems => widget.detail.items
      .where((item) => item.state == 'ACTIVO')
      .toList(growable: false);

  int get _annulledItemCount =>
      widget.detail.items.length - _activeItems.length;

  @override
  void initState() {
    super.initState();
    _dateController = TextEditingController(text: widget.detail.summary.date);
    _lines = _activeItems.map((item) {
      final isDose =
          item.mode == ApplicationCalculationModes.dosisHa && item.dose != null;
      final initialText = isDose
          ? _formatDose(item.dose!)
          : _formatQty(item.quantity);
      final line = _CloneDraftLine(
        key: item.id,
        productId: item.productId,
        productName: item.productName,
        unit: item.unit,
        mode: isDose
            ? ApplicationCalculationModes.dosisHa
            : ApplicationCalculationModes.cantidadFija,
        initialValue: initialText,
        isAdded: false,
      );
      line.valueController.addListener(_onInputChanged);
      return line;
    }).toList(growable: true);

    final initialTargets = widget.initialTargetPlotIds;
    if (initialTargets != null) {
      _selectedPlotIds.addAll(
        initialTargets.where((id) => id != widget.detail.summary.plotId),
      );
    }
    _initialDate = _dateController.text;
    _initialPlotIds = Set<String>.of(_selectedPlotIds);
    _initialLinesSignature = _linesSignature();
    _dateController.addListener(_onInputChanged);
    _notesController.addListener(_onInputChanged);
  }

  @override
  void dispose() {
    _dateController.removeListener(_onInputChanged);
    _notesController.removeListener(_onInputChanged);
    _dateController.dispose();
    _notesController.dispose();
    for (final line in _lines) {
      line.valueController.removeListener(_onInputChanged);
      line.dispose();
    }
    for (final controller in _areaControllers.values) {
      controller.removeListener(_onInputChanged);
      controller.dispose();
    }
    super.dispose();
  }

  void _onInputChanged() {
    if (mounted) {
      setState(() {
        _errorMessage = null;
      });
    }
  }

  Future<void> _ensureStagesIfNeeded(
    String campaignId,
    List<CampanaEtapa> stages,
  ) async {
    if (_didEnsureStages || stages.isNotEmpty) {
      return;
    }
    _didEnsureStages = true;
    try {
      await ref
          .read(campanaEtapasRepositoryProvider)
          .ensureDefaultStages(campaignId);
    } catch (_) {
      // Surfacing happens via stream/UI state.
    }
  }

  CampanaEtapa? _resolveSelectedStage(List<CampanaEtapa> foliarStages) {
    if (foliarStages.isEmpty) {
      return null;
    }
    if (_selectedStageId != null) {
      for (final s in foliarStages) {
        if (s.id == _selectedStageId) return s;
      }
    }
    final sourceNorm = widget.detail.summary.stageName.trim().toLowerCase();
    for (final s in foliarStages) {
      if (s.nombre.trim().toLowerCase() == sourceNorm) return s;
    }
    return foliarStages.first;
  }

  bool _isDifferentStage(CampanaEtapa? stage) {
    if (stage == null) {
      return false;
    }
    final sourceNorm = widget.detail.summary.stageName.trim().toLowerCase();
    return stage.nombre.trim().toLowerCase() != sourceNorm;
  }

  TextEditingController _controllerForPlot(String plotId) {
    return _areaControllers.putIfAbsent(plotId, () {
      final controller = TextEditingController();
      controller.addListener(_onInputChanged);
      return controller;
    });
  }

  int _effectiveAreaForPlot(PlotWithRelations entry) {
    final controller = _areaControllers[entry.lote.id];
    if (controller == null) {
      return entry.lote.hectareas;
    }
    final raw = controller.text.trim();
    if (raw.isEmpty) {
      return entry.lote.hectareas;
    }
    final parsed = ScaledDecimal.tryParseHectares(raw);
    if (parsed == null || parsed <= 0) {
      return entry.lote.hectareas;
    }
    return parsed;
  }

  bool _hasValidAreaOverride(PlotWithRelations entry) {
    final raw = _areaControllers[entry.lote.id]?.text.trim() ?? '';
    if (raw.isEmpty) {
      return false;
    }
    final parsed = ScaledDecimal.tryParseHectares(raw);
    return parsed != null && parsed > 0 && parsed != entry.lote.hectareas;
  }

  int? _parseLineValue(_CloneDraftLine line) {
    if (line.mode == ApplicationCalculationModes.dosisHa) {
      return ScaledDecimal.tryParseLocale(
        line.valueController.text,
        scale: ScaledDecimal.doseScale,
        minValue: 1,
        maxValue: ScaledDecimal.maxDoseScale6,
      );
    }
    return ScaledDecimal.tryParseLocale(
      line.valueController.text,
      scale: ScaledDecimal.quantityScale,
      minValue: 1,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
  }

  int _previewQuantityForLine(
    _CloneDraftLine line, {
    required int targetAreaScale2,
  }) {
    final value = _parseLineValue(line);
    if (value == null || value <= 0) {
      return 0;
    }
    if (line.mode == ApplicationCalculationModes.dosisHa) {
      return ScaledDecimal.quantityFromDoseAndArea(
        doseScale6: value,
        areaScale2: targetAreaScale2,
      );
    }
    return value;
  }

  void _syncManualLotGuard() {
    if (_selectedPlotIds.length != 1) {
      for (final line in _lines) {
        line.clearManualLots();
      }
    }
  }

  Future<void> _addProductLine(
    String? campaignId,
    PlotWithRelations? singleSelectedPlot,
  ) async {
    if (campaignId == null) {
      final picked = await showProductPickerSheet(
        context,
        campaignId: campaignId,
      );
      if (picked == null || !mounted) {
        return;
      }
      final line = _CloneDraftLine(
        key: 'added_${_nextAddedLineId++}',
        productId: picked.id,
        productName: picked.nombreCanonico,
        unit: picked.unidad,
        mode: ApplicationCalculationModes.dosisHa,
        initialValue: '',
        isAdded: true,
      );
      line.valueController.addListener(_onInputChanged);
      setState(() {
        _lines.add(line);
        _errorMessage = null;
      });
      return;
    }

    final singleArea = singleSelectedPlot != null
        ? _effectiveAreaForPlot(singleSelectedPlot)
        : widget.detail.summary.area;
    void appendFromEditor(
      ApplicationItemDraft draft,
      Producto product,
      Map<String, ApplicationLotOption> lotMeta,
    ) {
      if (!mounted) return;
      final isDose = draft.mode == ApplicationCalculationModes.dosisHa;
      final scale = isDose
          ? ScaledDecimal.doseScale
          : ScaledDecimal.quantityScale;
      final line = _CloneDraftLine(
        key: 'added_${_nextAddedLineId++}',
        productId: product.id,
        productName: product.nombreCanonico,
        unit: product.unidad,
        mode: draft.mode,
        initialValue: ScaledDecimal.format(
          draft.value,
          scale: scale,
          trimTrailingZeros: true,
        ),
        isAdded: true,
      )
        ..allowCommonPrepaid = draft.allowCommonPrepaid
        ..manualAllocations = singleSelectedPlot != null
            ? draft.manualAllocations
            : const <ManualLotAllocation>[]
        ..manualLotMeta = singleSelectedPlot != null
            ? lotMeta
            : const <String, ApplicationLotOption>{};
      line.valueController.addListener(_onInputChanged);
      setState(() {
        if (draft.allowCommonPrepaid) {
          _allowCommonPrepaid = true;
        }
        _lines.add(line);
        _errorMessage = null;
      });
    }

    final result = await showApplicationItemEditorWithMeta(
      context,
      campaignId: campaignId,
      plotId: singleSelectedPlot?.lote.id,
      areaScale2: singleArea,
      initialAllowCommonPrepaid: _allowCommonPrepaid,
      initialShortagePolicy: _allowPendingShortage
          ? StockShortagePolicy.pendingInvoice
          : StockShortagePolicy.block,
      allowAddAnother: true,
      allowManualLotPicking: singleSelectedPlot != null,
      onCommitAddAnother: appendFromEditor,
    );
    if (!mounted || result == null || result.removed) {
      return;
    }
    if (result.draft != null && result.product != null) {
      appendFromEditor(result.draft!, result.product!, result.lotMeta);
    }
  }

  Future<void> _editCloneLine(
    _CloneDraftLine line,
    String? campaignId,
    PlotWithRelations? singleSelectedPlot,
  ) async {
    if (campaignId == null) {
      return;
    }
    final parsed = _parseLineValue(line);
    final singleArea = singleSelectedPlot != null
        ? _effectiveAreaForPlot(singleSelectedPlot)
        : widget.detail.summary.area;
    final currentDraft = parsed != null && parsed > 0
        ? ApplicationItemDraft(
            productId: line.productId,
            value: parsed,
            mode: line.mode,
            allowCommonPrepaid: line.allowCommonPrepaid || _allowCommonPrepaid,
            shortagePolicy: _allowPendingShortage
                ? StockShortagePolicy.pendingInvoice
                : StockShortagePolicy.block,
            manualAllocations: singleSelectedPlot != null
                ? line.manualAllocations
                : const <ManualLotAllocation>[],
          )
        : null;
    final result = await showApplicationItemEditorWithMeta(
      context,
      campaignId: campaignId,
      plotId: singleSelectedPlot?.lote.id,
      areaScale2: singleArea,
      initialDraft: currentDraft,
      initialManualLotMeta: singleSelectedPlot != null
          ? line.manualLotMeta
          : const <String, ApplicationLotOption>{},
      initialAllowCommonPrepaid: line.allowCommonPrepaid || _allowCommonPrepaid,
      initialShortagePolicy: _allowPendingShortage
          ? StockShortagePolicy.pendingInvoice
          : StockShortagePolicy.block,
      allowRemove: line.isAdded,
      allowManualLotPicking: singleSelectedPlot != null,
    );
    if (!mounted || result == null) {
      return;
    }
    if (result.removed) {
      _removeAddedLine(line);
      return;
    }
    final draft = result.draft;
    if (draft == null) {
      return;
    }
    final isDose = draft.mode == ApplicationCalculationModes.dosisHa;
    final scale = isDose
        ? ScaledDecimal.doseScale
        : ScaledDecimal.quantityScale;
    setState(() {
      if (result.product != null) {
        if (line.productId != result.product!.id) {
          line.clearManualLots();
        }
        line.productId = result.product!.id;
        line.productName = result.product!.nombreCanonico;
        line.unit = result.product!.unidad;
      }
      line.mode = draft.mode;
      line.valueController.text = ScaledDecimal.format(
        draft.value,
        scale: scale,
        trimTrailingZeros: true,
      );
      line.allowCommonPrepaid = draft.allowCommonPrepaid;
      if (singleSelectedPlot != null) {
        line.manualAllocations = draft.manualAllocations;
        line.manualLotMeta = result.lotMeta;
      } else {
        line.clearManualLots();
      }
      if (draft.allowCommonPrepaid) {
        _allowCommonPrepaid = true;
      }
      if (draft.shortagePolicy == StockShortagePolicy.pendingInvoice) {
        _allowPendingShortage = true;
      }
      _errorMessage = null;
    });
  }

  void _removeAddedLine(_CloneDraftLine line) {
    final index = _lines.indexOf(line);
    if (index < 0) {
      return;
    }
    final removed = _lines.removeAt(index);
    removed.valueController.removeListener(_onInputChanged);
    removed.dispose();
    setState(() {
      _errorMessage = null;
    });
  }

  Future<void> _submit(
    List<PlotWithRelations> targetPlots,
    CampanaEtapa? selectedStage,
    bool isDifferentStage,
  ) async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final includedLines = _lines
        .where((line) => line.included)
        .toList(growable: false);
    if (includedLines.isEmpty) {
      setState(() {
        _errorMessage = 'Selecciona al menos un producto para clonar.';
      });
      return;
    }
    if (_selectedPlotIds.isEmpty) {
      setState(() {
        _errorMessage = 'Selecciona al menos un lote destino para clonar.';
      });
      return;
    }

    final String normalizedDate;
    try {
      normalizedDate = normalizeCanonicalApplicationIsoDate(
        _dateController.text,
        fieldName: 'fecha',
      );
    } on StockAllocationValidationException {
      setState(() {
        _errorMessage = 'Fecha inválida. Usa el formato AAAA-MM-DD.';
      });
      return;
    }

    final orderedTargetIds = <String>[];
    final targetAreaOverrides = <String, int>{};

    for (final entry in targetPlots) {
      final plotId = entry.lote.id;
      if (!_selectedPlotIds.contains(plotId)) {
        continue;
      }
      orderedTargetIds.add(plotId);

      final rawArea = _areaControllers[plotId]?.text.trim() ?? '';
      if (rawArea.isNotEmpty) {
        final parsed = ScaledDecimal.tryParseHectares(rawArea);
        if (parsed == null || parsed <= 0) {
          setState(() {
            _errorMessage =
                'Área inválida para ${entry.lote.nombreLote}. Ingresa un valor mayor a 0.';
          });
          return;
        }
        targetAreaOverrides[plotId] = parsed;
      }
    }

    if (orderedTargetIds.isEmpty) {
      setState(() {
        _errorMessage = 'Selecciona al menos un lote destino válido.';
      });
      return;
    }

    final customItems = <ApplicationItemDraft>[];
    final useSinglePlotManual = orderedTargetIds.length == 1;
    final globalPolicy = _allowPendingShortage
        ? StockShortagePolicy.pendingInvoice
        : StockShortagePolicy.block;
    for (final line in includedLines) {
      final value = _parseLineValue(line);
      if (value == null || value <= 0) {
        setState(() {
          _errorMessage =
              'Ingresa un valor válido mayor a 0 para ${line.productName}.';
        });
        return;
      }
      customItems.add(
        ApplicationItemDraft(
          productId: line.productId,
          value: value,
          mode: line.mode,
          allowCommonPrepaid: line.allowCommonPrepaid || _allowCommonPrepaid,
          shortagePolicy: globalPolicy,
          manualAllocations: useSinglePlotManual
              ? line.manualAllocations
              : const <ManualLotAllocation>[],
        ),
      );
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final clonedIds = await ref
          .read(appRepositoryProvider)
          .clone(
            sourceApplicationId: widget.detail.summary.id,
            targetPlotIds: orderedTargetIds,
            customItems: customItems,
            fechaAplicacion: normalizedDate,
            targetAreaOverrides: targetAreaOverrides.isEmpty
                ? null
                : targetAreaOverrides,
            targetStageOrder: isDifferentStage ? selectedStage?.orden : null,
            targetStageName: isDifferentStage ? selectedStage?.nombre : null,
            notes: _notesController.text,
            overrideNotes: true,
            allowCommonPrepaid: _allowCommonPrepaid,
            shortagePolicy: globalPolicy,
          );
      if (mounted) {
        _allowPop = true;
        Navigator.of(context).pop(clonedIds);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMessage = _mapCloneError(error);
        });
      }
    }
  }

  String _mapCloneError(Object error) {
    if (error is InsufficientStockException) {
      final productName = _productNameById(error.productId);
      final unit = _productUnitById(error.productId);
      final unitSuffix = unit == null || unit.isEmpty ? '' : ' $unit';
      return 'Stock insuficiente${productName != null ? ' de $productName' : ''}: '
          'se requieren ${_formatQty(error.requestedQuantity)}$unitSuffix, '
          'disponibles ${_formatQty(error.availableQuantity)}$unitSuffix '
          '(faltan ${_formatQty(error.missingQuantity)}$unitSuffix).';
    }
    if (error is ApplicationCloneValidationException) {
      final msg = error.message;
      if (msg.contains('Target plot IDs cannot be empty')) {
        return 'Selecciona al menos un lote destino.';
      }
      if (msg.contains('cannot include source plot')) {
        return 'No puedes clonar sobre el mismo lote de origen en la misma etapa.';
      }
      if (msg.contains('Manual lot allocations are only supported')) {
        return 'La selección manual de lotes aplica únicamente al clonar sobre 1 lote.';
      }
      if (msg.contains('Invalid ISO application date') ||
          msg.contains('Invalid calendar date')) {
        return 'Fecha inválida. Usa el formato AAAA-MM-DD.';
      }
      if (msg.contains('Invalid target area override')) {
        return 'El área ingresada para uno de los lotes destino no es válida.';
      }
      return 'No se pudo clonar la aplicación: $msg';
    }
    if (error is StockAllocationValidationException) {
      return 'Validación de inventario: ${error.message}';
    }
    return mapDatabaseErrorMessage(error);
  }

  String? _productNameById(String productId) {
    for (final line in _lines) {
      if (line.productId == productId) {
        return line.productName;
      }
    }
    for (final item in widget.detail.items) {
      if (item.productId == productId) {
        return item.productName;
      }
    }
    return null;
  }

  String? _productUnitById(String productId) {
    for (final line in _lines) {
      if (line.productId == productId) {
        return line.unit;
      }
    }
    for (final item in widget.detail.items) {
      if (item.productId == productId) {
        return item.unit;
      }
    }
    return null;
  }

  int _computeAvailableStock({
    required String productId,
    required List<LoteStock> activeLots,
    required List<PlotWithRelations> selectedTargetPlots,
    required List<_CloneDraftLine> includedLines,
    required bool allowCommonPrepaid,
  }) {
    var sharedAvailable = 0;
    final ownByProducer = <String, int>{};

    for (final lot in activeLots) {
      if (lot.productoId != productId || lot.cantidadDisponible <= 0) {
        continue;
      }
      if (lot.esPrepagado == 0) {
        sharedAvailable = ScaledDecimal.safeAdd(
          sharedAvailable,
          lot.cantidadDisponible,
          minValue: 0,
          maxValue: ScaledDecimal.maxQuantityScale4,
        );
      } else if (lot.propietarioProductorId == null) {
        if (allowCommonPrepaid) {
          sharedAvailable = ScaledDecimal.safeAdd(
            sharedAvailable,
            lot.cantidadDisponible,
            minValue: 0,
            maxValue: ScaledDecimal.maxQuantityScale4,
          );
        }
      } else {
        final ownerId = lot.propietarioProductorId!;
        ownByProducer[ownerId] = ScaledDecimal.safeAdd(
          ownByProducer[ownerId] ?? 0,
          lot.cantidadDisponible,
          minValue: 0,
          maxValue: ScaledDecimal.maxQuantityScale4,
        );
      }
    }

    final demandByProducer = <String, int>{};
    for (final plot in selectedTargetPlots) {
      final area = _effectiveAreaForPlot(plot);
      for (final line in includedLines) {
        if (line.productId != productId) {
          continue;
        }
        final qty = _previewQuantityForLine(line, targetAreaScale2: area);
        demandByProducer[plot.productor.id] = ScaledDecimal.safeAdd(
          demandByProducer[plot.productor.id] ?? 0,
          qty,
          minValue: 0,
          maxValue: ScaledDecimal.maxQuantityScale4,
        );
      }
    }

    var ownUsable = 0;
    for (final entry in demandByProducer.entries) {
      final own = ownByProducer[entry.key] ?? 0;
      ownUsable = ScaledDecimal.safeAdd(
        ownUsable,
        own < entry.value ? own : entry.value,
        minValue: 0,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
    }

    return ScaledDecimal.safeAdd(
      sharedAvailable,
      ownUsable,
      minValue: 0,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
  }

  @override
  Widget build(BuildContext context) {
    final lotesAsync = ref.watch(lotesStreamProvider(''));
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.94;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final summary = widget.detail.summary;

    final allPlots = lotesAsync.value ?? const <PlotWithRelations>[];
    String? sourceCampaignId;
    for (final entry in allPlots) {
      if (entry.lote.id == summary.plotId) {
        sourceCampaignId = entry.campana.id;
        break;
      }
    }

    final allStages = sourceCampaignId == null
        ? const <CampanaEtapa>[]
        : (ref.watch(campanaEtapasStreamProvider(sourceCampaignId)).value ??
              const <CampanaEtapa>[]);
    if (sourceCampaignId != null && allStages.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _ensureStagesIfNeeded(sourceCampaignId!, allStages);
        }
      });
    }
    final foliarStages = allStages
        .where((s) => s.esSiembra == 0)
        .toList(growable: false);
    final selectedStage = _resolveSelectedStage(foliarStages);
    final isDifferentStage = _isDifferentStage(selectedStage);

    final targetPlots = sourceCampaignId == null
        ? const <PlotWithRelations>[]
        : allPlots
              .where(
                (entry) =>
                    entry.campana.id == sourceCampaignId &&
                    (isDifferentStage || entry.lote.id != summary.plotId),
              )
              .toList(growable: false);

    final targetPlotIdsSet = {for (final p in targetPlots) p.lote.id};
    final selectedTargetPlots = targetPlots
        .where((entry) => _selectedPlotIds.contains(entry.lote.id))
        .toList(growable: false);
    final includedLines = _lines
        .where((line) => line.included)
        .toList(growable: false);

    final campaignApps = sourceCampaignId == null
        ? const <ApplicationSummary>[]
        : (ref
                  .watch(
                    applicationsStreamProvider((
                      campaignId: sourceCampaignId,
                      producerId: null,
                      plotId: null,
                      stageOrder: null,
                      stageName: null,
                    )),
                  )
                  .value ??
              const <ApplicationSummary>[]);
    final stageNorm =
        (selectedStage?.nombre ?? summary.stageName).trim().toLowerCase();
    final alreadyAppliedPlotIds = <String>{
      for (final app in campaignApps)
        if (app.stageName.trim().toLowerCase() == stageNorm) app.plotId,
    };
    final pendingPlotIds = <String>[
      for (final entry in targetPlots)
        if (!alreadyAppliedPlotIds.contains(entry.lote.id)) entry.lote.id,
    ];
    final allPendingSelected =
        pendingPlotIds.isNotEmpty &&
        pendingPlotIds.every(_selectedPlotIds.contains);

    final activeLots = sourceCampaignId == null
        ? const <LoteStock>[]
        : (ref.watch(_campaignActiveLotsProvider(sourceCampaignId)).value ??
              const <LoteStock>[]);

    final singleSelectedPlot = selectedTargetPlots.length == 1
        ? selectedTargetPlots.first
        : null;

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
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Clonar receta',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${summary.stageOrder}. ${summary.stageName} • '
                            'Origen: ${summary.producerName} (${summary.plotName})',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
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
                child: lotesAsync.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (error, _) => Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      mapDatabaseErrorMessage(error),
                      style: TextStyle(color: colorScheme.error),
                    ),
                  ),
                  data: (_) => SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_errorMessage != null) ...[
                            _ErrorBanner(message: _errorMessage!),
                            const SizedBox(height: 12),
                          ],
                          if (foliarStages.isNotEmpty) ...[
                            DropdownButtonFormField<String>(
                              key: ValueKey<String?>(
                                'clone_stage_${selectedStage?.id}',
                              ),
                              initialValue: selectedStage?.id,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Etapa destino *',
                              ),
                              items: foliarStages
                                  .map(
                                    (stage) => DropdownMenuItem<String>(
                                      value: stage.id,
                                      child: Text(
                                        '${stage.orden}. ${stage.nombre}',
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  )
                                  .toList(growable: false),
                              onChanged: _isSaving
                                  ? null
                                  : (value) {
                                      setState(() {
                                        _selectedStageId = value;
                                        final nextStage =
                                            _resolveSelectedStage(foliarStages);
                                        if (!_isDifferentStage(nextStage)) {
                                          _selectedPlotIds.remove(
                                            summary.plotId,
                                          );
                                        }
                                        _syncManualLotGuard();
                                        _errorMessage = null;
                                      });
                                    },
                            ),
                            const SizedBox(height: 12),
                          ],
                          FieldDateChips(
                            controller: _dateController,
                            label: 'Fecha de aplicación *',
                            enabled: !_isSaving,
                            onChanged: _onInputChanged,
                            validator: (value) {
                              final raw = value?.trim() ?? '';
                              if (raw.isEmpty) {
                                return 'Ingresa la fecha de aplicación.';
                              }
                              try {
                                normalizeCanonicalApplicationIsoDate(raw);
                                return null;
                              } on StockAllocationValidationException {
                                return 'Usa formato válido AAAA-MM-DD.';
                              }
                            },
                          ),
                          const SizedBox(height: 12),
                          ValueListenableBuilder<TextEditingValue>(
                            valueListenable: _notesController,
                            builder: (context, value, _) => TextFormField(
                              controller: _notesController,
                              enabled: !_isSaving,
                              maxLines: 2,
                              decoration: InputDecoration(
                                labelText: 'Observaciones (opcional)',
                                hintText: 'Ej. Segunda pasada en borde',
                                suffixIcon: value.text.isEmpty
                                    ? null
                                    : IconButton(
                                        tooltip: 'Limpiar observaciones',
                                        onPressed: _isSaving
                                            ? null
                                            : () => _notesController.clear(),
                                        icon: const Icon(Icons.clear, size: 18),
                                      ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'Productos de la receta (${includedLines.length}/${_lines.length})',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (_annulledItemCount > 0) ...[
                            const SizedBox(height: 2),
                            Text(
                              '$_annulledItemCount ítem(s) anulado(s) quedan excluidos automáticamente.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                          if (selectedTargetPlots.length > 1) ...[
                            const SizedBox(height: 4),
                            Text(
                              'El reparto manual de notas/lotes aplica al clonar a 1 lote individual; en varios lotes se usa FIFO.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          for (final line in _lines) ...[
                            Builder(
                              builder: (context) {
                                final isDose =
                                    line.mode ==
                                    ApplicationCalculationModes.dosisHa;
                                final parsedVal = _parseLineValue(line);
                                final modeSummary = parsedVal == null
                                    ? (isDose ? 'Dosis / ha' : 'Cantidad fija')
                                    : (isDose
                                          ? '${_formatDose(parsedVal)} ${line.unit}/ha · escala'
                                          : '${_formatQty(parsedVal)} ${line.unit} · fijo');
                                final isManual =
                                    singleSelectedPlot != null &&
                                    line.manualAllocations.isNotEmpty;
                                final originText = isManual
                                    ? 'Manual (${line.manualAllocations.length} ${line.manualAllocations.length == 1 ? 'lote' : 'lotes'})'
                                    : 'FIFO';
                                return Card(
                                  key: ValueKey<String>(
                                    'clone_line_${line.key}',
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  margin: const EdgeInsets.only(bottom: 8),
                                  child: Row(
                                    children: [
                                      Checkbox(
                                        value: line.included,
                                        materialTapTargetSize:
                                            MaterialTapTargetSize.padded,
                                        onChanged: _isSaving
                                            ? null
                                            : (checked) {
                                                setState(() {
                                                  line.included =
                                                      checked == true;
                                                  _errorMessage = null;
                                                });
                                              },
                                      ),
                                      Expanded(
                                        child: InkWell(
                                          onTap: _isSaving
                                              ? null
                                              : () => _editCloneLine(
                                                  line,
                                                  sourceCampaignId,
                                                  singleSelectedPlot,
                                                ),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 10,
                                              horizontal: 4,
                                            ),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  '${line.productName} (${line.unit})',
                                                  maxLines: 2,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: theme
                                                      .textTheme
                                                      .bodyMedium
                                                      ?.copyWith(
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: line.included
                                                            ? null
                                                            : colorScheme
                                                                  .onSurfaceVariant,
                                                      ),
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  '$modeSummary · $originText',
                                                  style: theme
                                                      .textTheme
                                                      .bodySmall
                                                      ?.copyWith(
                                                        color: colorScheme
                                                            .onSurfaceVariant,
                                                      ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (line.isAdded)
                                        IconButton(
                                          tooltip: 'Quitar ${line.productName}',
                                          constraints: const BoxConstraints(
                                            minWidth: 48,
                                            minHeight: 48,
                                          ),
                                          onPressed: _isSaving
                                              ? null
                                              : () => _removeAddedLine(line),
                                          icon: Icon(
                                            Icons.delete_outline,
                                            size: 18,
                                            color: colorScheme.error,
                                          ),
                                        ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ],
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                            ),
                            onPressed: _isSaving
                                ? null
                                : () => _addProductLine(
                                    sourceCampaignId,
                                    singleSelectedPlot,
                                  ),
                            icon: const Icon(Icons.add),
                            label: const Text('Agregar producto'),
                          ),
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Lotes destino (${selectedTargetPlots.length})',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (pendingPlotIds.isNotEmpty)
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(48, 48),
                                  ),
                                  onPressed: _isSaving
                                      ? null
                                      : () {
                                          setState(() {
                                            if (allPendingSelected) {
                                              _selectedPlotIds.removeAll(
                                                pendingPlotIds,
                                              );
                                            } else {
                                              _selectedPlotIds.addAll(
                                                pendingPlotIds,
                                              );
                                            }
                                            _selectedPlotIds.retainWhere(
                                              targetPlotIdsSet.contains,
                                            );
                                            _syncManualLotGuard();
                                            _errorMessage = null;
                                          });
                                        },
                                  icon: Icon(
                                    allPendingSelected
                                        ? Icons.deselect
                                        : Icons.done_all,
                                    size: 18,
                                  ),
                                  label: Text(
                                    allPendingSelected
                                        ? 'Desmarcar pendientes'
                                        : 'Seleccionar pendientes',
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          if (targetPlots.isEmpty)
                            Card(
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Text(
                                  'No hay otros lotes registrados en esta campaña para clonar en la misma etapa.',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            )
                          else
                            for (final entry in targetPlots) ...[
                              _TargetPlotCard(
                                entry: entry,
                                isSelected: _selectedPlotIds.contains(
                                  entry.lote.id,
                                ),
                                alreadyApplied: alreadyAppliedPlotIds.contains(
                                  entry.lote.id,
                                ),
                                isSourcePlot: entry.lote.id == summary.plotId,
                                isSaving: _isSaving,
                                areaController: _controllerForPlot(
                                  entry.lote.id,
                                ),
                                onToggle: (checked) {
                                  setState(() {
                                    if (checked == true) {
                                      _selectedPlotIds.add(entry.lote.id);
                                    } else {
                                      _selectedPlotIds.remove(entry.lote.id);
                                    }
                                    _syncManualLotGuard();
                                    _errorMessage = null;
                                  });
                                },
                              ),
                            ],
                          const SizedBox(height: 8),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Incluir prepagado común'),
                            subtitle: const Text(
                              'Usa lotes prepagados sin propietario antes del stock pagado',
                            ),
                            value: _allowCommonPrepaid,
                            onChanged: _isSaving
                                ? null
                                : (value) {
                                    setState(() => _allowCommonPrepaid = value);
                                  },
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                              'Permitir faltante pendiente de factura',
                            ),
                            subtitle: const Text(
                              'Si falta inventario, registra el saldo faltante para liquidación posterior',
                            ),
                            value: _allowPendingShortage,
                            onChanged: _isSaving
                                ? null
                                : (value) {
                                    setState(
                                      () => _allowPendingShortage = value,
                                    );
                                  },
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Vista previa por lote',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (selectedTargetPlots.isEmpty ||
                              includedLines.isEmpty)
                            Card(
                              color: colorScheme.surfaceContainerLow,
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Text(
                                  selectedTargetPlots.isEmpty
                                      ? 'Selecciona al menos un lote destino para previsualizar cantidades.'
                                      : 'Selecciona al menos un producto para previsualizar cantidades.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            )
                          else ...[
                            for (final entry in selectedTargetPlots) ...[
                              _PlotPreviewCard(
                                entry: entry,
                                effectiveAreaScale2: _effectiveAreaForPlot(
                                  entry,
                                ),
                                hasCustomArea: _hasValidAreaOverride(entry),
                                includedLines: includedLines,
                                previewQuantityResolver:
                                    _previewQuantityForLine,
                                doseParser: _parseLineValue,
                              ),
                              const SizedBox(height: 8),
                            ],
                            _TotalsPreviewCard(
                              selectedTargetPlots: selectedTargetPlots,
                              includedLines: includedLines,
                              effectiveAreaResolver: _effectiveAreaForPlot,
                              previewQuantityResolver: _previewQuantityForLine,
                              availableStockResolver: (productId) =>
                                  _computeAvailableStock(
                                    productId: productId,
                                    activeLots: activeLots,
                                    selectedTargetPlots: selectedTargetPlots,
                                    includedLines: includedLines,
                                    allowCommonPrepaid: _allowCommonPrepaid,
                                  ),
                              allowPendingShortage: _allowPendingShortage,
                              semantic: semantic,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              Builder(
                builder: (context) {
                  var anyShortage = false;
                  final totals = <String, int>{};
                  for (final line in includedLines) {
                    for (final plot in selectedTargetPlots) {
                      final qty = _previewQuantityForLine(
                        line,
                        targetAreaScale2: _effectiveAreaForPlot(plot),
                      );
                      totals[line.productId] = ScaledDecimal.safeAdd(
                        totals[line.productId] ?? 0,
                        qty,
                        minValue: 0,
                        maxValue: ScaledDecimal.maxQuantityScale4,
                      );
                    }
                  }
                  for (final entry in totals.entries) {
                    final avail = _computeAvailableStock(
                      productId: entry.key,
                      activeLots: activeLots,
                      selectedTargetPlots: selectedTargetPlots,
                      includedLines: includedLines,
                      allowCommonPrepaid: _allowCommonPrepaid,
                    );
                    if (entry.value > avail) {
                      anyShortage = true;
                      break;
                    }
                  }
                  final ready =
                      selectedTargetPlots.isNotEmpty &&
                      includedLines.isNotEmpty;
                  final bgColor = !ready
                      ? colorScheme.surfaceContainerHigh
                      : (anyShortage
                            ? colorScheme.errorContainer
                            : semantic.successBg);
                  final fgColor = !ready
                      ? colorScheme.onSurfaceVariant
                      : (anyShortage
                            ? colorScheme.onErrorContainer
                            : semantic.successFg);
                  final prodLabel = includedLines.length == 1
                      ? '1 producto'
                      : '${includedLines.length} productos';
                  final plotLabel = selectedTargetPlots.length == 1
                      ? '1 lote'
                      : '${selectedTargetPlots.length} lotes';
                  return Material(
                    color: bgColor,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '$prodLabel · $plotLabel',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: fgColor,
                              ),
                            ),
                          ),
                          if (ready) ...[
                            const SizedBox(width: 8),
                            StatusBadge(
                              label: anyShortage ? 'Revisar stock' : 'Stock OK',
                              backgroundColor: anyShortage
                                  ? colorScheme.error
                                  : colorScheme.primary,
                              foregroundColor: anyShortage
                                  ? colorScheme.onError
                                  : colorScheme.onPrimary,
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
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
                        onPressed: (_isSaving || targetPlots.isEmpty)
                            ? null
                            : () => _submit(
                                targetPlots,
                                selectedStage,
                                isDifferentStage,
                              ),
                        child: _isSaving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text('Clonar (${selectedTargetPlots.length})'),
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

class _TargetPlotCard extends StatelessWidget {
  const _TargetPlotCard({
    required this.entry,
    required this.isSelected,
    required this.alreadyApplied,
    required this.isSourcePlot,
    required this.isSaving,
    required this.areaController,
    required this.onToggle,
  });

  final PlotWithRelations entry;
  final bool isSelected;
  final bool alreadyApplied;
  final bool isSourcePlot;
  final bool isSaving;
  final TextEditingController areaController;
  final ValueChanged<bool?> onToggle;

  @override
  Widget build(BuildContext context) {
    final defaultHa = ScaledDecimal.formatHectares(entry.lote.hectareas);
    final semantic = context.semanticColors;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CheckboxListTile(
            value: isSelected,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              '${entry.productor.nombre} • ${entry.lote.nombreLote}',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Área registrada: $defaultHa ha'),
                if (alreadyApplied || isSourcePlot) ...[
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (alreadyApplied)
                        StatusBadge(
                          label: 'Ya aplicado',
                          backgroundColor: semantic.warningBg,
                          foregroundColor: semantic.warningFg,
                        ),
                      if (isSourcePlot)
                        StatusBadge(
                          label: 'Lote origen',
                          backgroundColor: semantic.neutralBg,
                          foregroundColor: semantic.neutralFg,
                        ),
                    ],
                  ),
                ],
              ],
            ),
            onChanged: isSaving ? null : onToggle,
          ),
          if (isSelected)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: FieldDecimalInput(
                controller: areaController,
                enabled: !isSaving,
                showDecimalKey: true,
                decoration: InputDecoration(
                  labelText:
                      'Área a aplicar en ${entry.lote.nombreLote} (ha, opcional)',
                  hintText: '$defaultHa (por defecto)',
                  suffixText: 'ha',
                ),
                validator: (value) {
                  final raw = value?.trim() ?? '';
                  if (raw.isEmpty) {
                    return null;
                  }
                  final parsed = ScaledDecimal.tryParseHectares(raw);
                  if (parsed == null || parsed <= 0) {
                    return 'Área inválida (> 0, máx. 2 decimales).';
                  }
                  return null;
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _PlotPreviewCard extends StatelessWidget {
  const _PlotPreviewCard({
    required this.entry,
    required this.effectiveAreaScale2,
    required this.hasCustomArea,
    required this.includedLines,
    required this.previewQuantityResolver,
    required this.doseParser,
  });

  final PlotWithRelations entry;
  final int effectiveAreaScale2;
  final bool hasCustomArea;
  final List<_CloneDraftLine> includedLines;
  final int Function(
    _CloneDraftLine line, {
    required int targetAreaScale2,
  })
  previewQuantityResolver;
  final int? Function(_CloneDraftLine line) doseParser;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final effectiveHa = ScaledDecimal.formatHectares(effectiveAreaScale2);
    final registeredHa = ScaledDecimal.formatHectares(entry.lote.hectareas);

    return Card(
      color: colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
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
                  '${entry.productor.nombre} • ${entry.lote.nombreLote}',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                StatusBadge(
                  label: '$effectiveHa ha',
                  backgroundColor: colorScheme.tertiaryContainer,
                  foregroundColor: colorScheme.onTertiaryContainer,
                ),
              ],
            ),
            if (hasCustomArea) ...[
              const SizedBox(height: 2),
              Text(
                'Área ajustada (registrada: $registeredHa ha)',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 8),
            for (final line in includedLines) ...[
              Builder(
                builder: (_) {
                  final qty = previewQuantityResolver(
                    line,
                    targetAreaScale2: effectiveAreaScale2,
                  );
                  final isScaled =
                      line.mode == ApplicationCalculationModes.dosisHa;
                  final parsedDose = isScaled ? doseParser(line) : null;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 2,
                      children: [
                        Text(
                          '${line.productName}: ${_formatQty(qty)} ${line.unit}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          isScaled && parsedDose != null
                              ? 'Escalado (${_formatDose(parsedDose)} ${line.unit}/ha)'
                              : 'Fijo (intacto)',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TotalsPreviewCard extends StatelessWidget {
  const _TotalsPreviewCard({
    required this.selectedTargetPlots,
    required this.includedLines,
    required this.effectiveAreaResolver,
    required this.previewQuantityResolver,
    required this.availableStockResolver,
    required this.allowPendingShortage,
    required this.semantic,
  });

  final List<PlotWithRelations> selectedTargetPlots;
  final List<_CloneDraftLine> includedLines;
  final int Function(PlotWithRelations entry) effectiveAreaResolver;
  final int Function(
    _CloneDraftLine line, {
    required int targetAreaScale2,
  })
  previewQuantityResolver;
  final int Function(String productId) availableStockResolver;
  final bool allowPendingShortage;
  final AppSemanticColors semantic;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final totalsByProductKey = <String, int>{};
    final labelByProductKey = <String, ({String name, String unit})>{};

    for (final line in includedLines) {
      labelByProductKey[line.productId] = (
        name: line.productName,
        unit: line.unit,
      );
      for (final plot in selectedTargetPlots) {
        final qty = previewQuantityResolver(
          line,
          targetAreaScale2: effectiveAreaResolver(plot),
        );
        totalsByProductKey[line.productId] = ScaledDecimal.safeAdd(
          totalsByProductKey[line.productId] ?? 0,
          qty,
          minValue: 0,
          maxValue: ScaledDecimal.maxQuantityScale4,
        );
      }
    }

    return Card(
      color: colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Total estimado a consumir (${selectedTargetPlots.length} '
              '${selectedTargetPlots.length == 1 ? 'lote' : 'lotes'})',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: colorScheme.onSecondaryContainer,
              ),
            ),
            const SizedBox(height: 6),
            for (final entry in totalsByProductKey.entries) ...[
              Builder(
                builder: (_) {
                  final meta = labelByProductKey[entry.key]!;
                  final needed = entry.value;
                  final avail = availableStockResolver(entry.key);
                  final missing = needed - avail;
                  final covered = missing <= 0;
                  final color = covered
                      ? semantic.successFg
                      : (allowPendingShortage
                            ? semantic.warningFg
                            : semantic.dangerFg);
                  final availLabel = covered
                      ? 'Disp: ${_formatQty(avail)} ${meta.unit}'
                      : 'Disp: ${_formatQty(avail)} ${meta.unit} (faltan ${_formatQty(missing)} ${meta.unit})';
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${meta.name}: ${_formatQty(needed)} ${meta.unit}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onSecondaryContainer,
                          ),
                        ),
                        Text(
                          availLabel,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: color,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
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
              message,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: colorScheme.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }
}

String _formatQty(int quantityScale4) {
  return ScaledDecimal.format(
    quantityScale4,
    scale: ScaledDecimal.quantityScale,
    trimTrailingZeros: true,
  );
}

String _formatDose(int doseScale6) {
  return ScaledDecimal.format(
    doseScale6,
    scale: ScaledDecimal.doseScale,
    trimTrailingZeros: true,
  );
}
