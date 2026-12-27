import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/dirty_form_guard.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../../core/widgets/field_decimal_input.dart';
import '../../../core/widgets/field_feedback.dart';
import '../../../core/widgets/status_badge.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../campanas/domain/campana_models.dart';
import '../data/aplicaciones_repository.dart';
import 'application_detail_sheet.dart';
import 'application_item_editor_sheet.dart';
import 'application_providers.dart';
import 'application_ui.dart';
import 'manage_stages_sheet.dart';

part 'application_line_editor_card.dart';

/// Opens the modal bottom sheet to create a field application for [campaignId].
///
/// Returns the newly created application ID when saved, or `null` if dismissed.
Future<String?> showApplicationForm(
  BuildContext context,
  String campaignId, {
  String? initialPlotId,
  String? initialStageId,
  int? initialStageOrder,
  String? initialStageName,
  String? initialDate,
  String? initialNotes,
  Producto? initialProduct,
  String? initialQuantityText,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final rootNav =
      Navigator.maybeOf(context, rootNavigator: true) ??
      Navigator.maybeOf(context);
  final createdId = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => ApplicationFormSheet(
      campaignId: campaignId,
      initialPlotId: initialPlotId,
      initialStageId: initialStageId,
      initialStageOrder: initialStageOrder,
      initialStageName: initialStageName,
      initialDate: initialDate,
      initialNotes: initialNotes,
      initialProduct: initialProduct,
      initialQuantityText: initialQuantityText,
    ),
  );
  if (createdId != null && messenger != null && messenger.mounted) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 5),
          content: const Text('Aplicación registrada.'),
          action: SnackBarAction(
            label: 'Ver',
            onPressed: () {
              if (rootNav != null && rootNav.mounted) {
                final navCtx = rootNav.context;
                if (navCtx.mounted) {
                  showApplicationDetail(navCtx, createdId);
                }
              }
            },
          ),
        ),
      );
  }
  return createdId;
}

class ApplicationFormSheet extends ConsumerStatefulWidget {
  const ApplicationFormSheet({
    super.key,
    required this.campaignId,
    this.initialPlotId,
    this.initialStageId,
    this.initialStageOrder,
    this.initialStageName,
    this.initialDate,
    this.initialNotes,
    this.initialProduct,
    this.initialQuantityText,
  });

  final String campaignId;
  final String? initialPlotId;
  final String? initialStageId;
  final int? initialStageOrder;
  final String? initialStageName;
  final String? initialDate;
  final String? initialNotes;
  final Producto? initialProduct;
  final String? initialQuantityText;

  @override
  ConsumerState<ApplicationFormSheet> createState() =>
      _ApplicationFormSheetState();
}

class _CompactAppDraftLine {
  const _CompactAppDraftLine({
    required this.product,
    required this.draft,
    this.manualLotMeta = const <String, ApplicationLotOption>{},
  });

  final Producto product;
  final ApplicationItemDraft draft;
  final Map<String, ApplicationLotOption> manualLotMeta;

  _CompactAppDraftLine clearManualLots() {
    if (draft.manualAllocations.isEmpty && manualLotMeta.isEmpty) {
      return this;
    }
    return _CompactAppDraftLine(
      product: product,
      draft: ApplicationItemDraft(
        productId: draft.productId,
        value: draft.value,
        mode: draft.mode,
        allowCommonPrepaid: draft.allowCommonPrepaid,
        shortagePolicy: draft.shortagePolicy,
        notes: draft.notes,
      ),
    );
  }
}

class _ApplicationFormSheetState extends ConsumerState<ApplicationFormSheet> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _areaController = TextEditingController();
  late final TextEditingController _dateController;
  final TextEditingController _notesController = TextEditingController();

  final List<_CompactAppDraftLine> _lines = <_CompactAppDraftLine>[];

  String? _selectedPlotId;
  String? _selectedStageId;
  bool _didEnsureStages = false;
  bool _isSaving = false;
  bool _allowPop = false;
  String? _errorMessage;

  late final String _initialDate;
  late final String _initialNotes;
  late final String? _initialPlotId;
  late final String? _initialStageId;
  late final String _initialLinesSignature;
  bool _lastKnownDirty = false;

  String _computeLinesSignature() => _lines
      .map(
        (l) =>
            '${l.product.id}:${l.draft.mode}:${l.draft.value}:${l.draft.notes ?? ''}',
      )
      .join('|');

  bool get _isDirty =>
      _selectedPlotId != _initialPlotId ||
      _selectedStageId != _initialStageId ||
      _areaController.text.isNotEmpty ||
      _dateController.text != _initialDate ||
      _notesController.text != _initialNotes ||
      _computeLinesSignature() != _initialLinesSignature;

  void _syncDirtyState() {
    final current = _isDirty;
    if (current != _lastKnownDirty && mounted) {
      setState(() => _lastKnownDirty = current);
    }
  }

  int _previewRequestId = 0;
  bool _isPreviewLoading = false;
  List<ApplicationItemPreview>? _previews;
  List<Producto> _previewProducts = const <Producto>[];
  int? _previewAreaScale2;
  String? _previewError;

  @override
  void initState() {
    super.initState();
    final trimmedDate = widget.initialDate?.trim();
    _dateController = TextEditingController(
      text: (trimmedDate != null && trimmedDate.isNotEmpty)
          ? trimmedDate
          : todayApplicationIsoDate(),
    );
    final trimmedNotes = widget.initialNotes?.trim() ?? '';
    if (trimmedNotes.isNotEmpty) {
      _notesController.text = trimmedNotes;
    }
    if (widget.initialPlotId != null) {
      _selectedPlotId = widget.initialPlotId;
    }
    if (widget.initialStageId != null) {
      _selectedStageId = widget.initialStageId;
    }
    final initialProduct = widget.initialProduct;
    if (initialProduct != null) {
      final parsedQuantity = ScaledDecimal.tryParseLocale(
        widget.initialQuantityText ?? '',
        scale: ScaledDecimal.quantityScale,
        minValue: 1,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
      _lines.add(
        _CompactAppDraftLine(
          product: initialProduct,
          draft: ApplicationItemDraft(
            productId: initialProduct.id,
            value: parsedQuantity ?? 10000,
            mode: ApplicationCalculationModes.cantidadFija,
            notes: parsedQuantity == null ? 'Revisar cantidad' : null,
          ),
        ),
      );
    }
    _initialDate = _dateController.text;
    _initialNotes = _notesController.text;
    _initialPlotId = _selectedPlotId;
    _initialStageId = _selectedStageId;
    _initialLinesSignature = _computeLinesSignature();
    _notesController.addListener(_syncDirtyState);
    _areaController.addListener(_onPreviewRelevantInputChanged);
    _dateController.addListener(_onPreviewRelevantInputChanged);
  }

  @override
  void dispose() {
    _notesController.removeListener(_syncDirtyState);
    _areaController.removeListener(_onPreviewRelevantInputChanged);
    _dateController.removeListener(_onPreviewRelevantInputChanged);
    _areaController.dispose();
    _dateController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _ensureStagesIfNeeded(List<CampanaEtapa> stages) async {
    if (_didEnsureStages || stages.isNotEmpty) {
      return;
    }
    _didEnsureStages = true;
    try {
      await ref
          .read(campanaEtapasRepositoryProvider)
          .ensureDefaultStages(widget.campaignId);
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
    if (widget.initialStageId != null) {
      for (final s in foliarStages) {
        if (s.id == widget.initialStageId) return s;
      }
    }
    final initialName = widget.initialStageName?.trim().toLowerCase();
    if (initialName != null && initialName.isNotEmpty) {
      for (final s in foliarStages) {
        if (s.nombre.trim().toLowerCase() == initialName) return s;
      }
    }
    if (widget.initialStageOrder != null) {
      for (final s in foliarStages) {
        if (s.orden == widget.initialStageOrder) return s;
      }
    }
    return foliarStages.first;
  }

  void _onPreviewRelevantInputChanged() {
    if (!mounted) {
      return;
    }
    setState(() {});
    _refreshPreview();
  }

  int? _parseAreaScale2() {
    return ScaledDecimal.tryParseLocale(
      _areaController.text,
      scale: ScaledDecimal.areaScale,
      minValue: 1,
      maxValue: ScaledDecimal.maxAreaScale2,
    );
  }

  Future<void> _openAddItemSheet() async {
    if (_isSaving) {
      return;
    }
    final result = await showApplicationItemEditorWithMeta(
      context,
      campaignId: widget.campaignId,
      plotId: _selectedPlotId,
      areaScale2: _parseAreaScale2(),
      allowAddAnother: true,
      onCommitAddAnother: (draft, product, lotMeta) {
        if (!mounted) return;
        setState(() {
          _lines.add(
            _CompactAppDraftLine(
              product: product,
              draft: draft,
              manualLotMeta: lotMeta,
            ),
          );
          _errorMessage = null;
        });
        _refreshPreview();
      },
    );
    if (!mounted || result == null || result.removed) {
      return;
    }
    final draft = result.draft;
    final product = result.product;
    if (draft == null || product == null) {
      return;
    }
    setState(() {
      _lines.add(
        _CompactAppDraftLine(
          product: product,
          draft: draft,
          manualLotMeta: result.lotMeta,
        ),
      );
      _errorMessage = null;
    });
    _refreshPreview();
  }

  Future<void> _editLineAt(int index) async {
    if (_isSaving || index < 0 || index >= _lines.length) {
      return;
    }
    final current = _lines[index];
    final result = await showApplicationItemEditorWithMeta(
      context,
      campaignId: widget.campaignId,
      plotId: _selectedPlotId,
      areaScale2: _parseAreaScale2(),
      initialDraft: current.draft,
      initialProduct: current.product,
      initialManualLotMeta: current.manualLotMeta,
      allowRemove: true,
    );
    if (!mounted || result == null) {
      return;
    }
    if (result.removed) {
      _removeLine(index);
      return;
    }
    final draft = result.draft;
    final product = result.product ?? current.product;
    if (draft == null) {
      return;
    }
    setState(() {
      _lines[index] = _CompactAppDraftLine(
        product: product,
        draft: draft,
        manualLotMeta: result.lotMeta,
      );
      _errorMessage = null;
    });
    _refreshPreview();
  }

  void _removeLine(int index) {
    if (index < 0 || index >= _lines.length) {
      return;
    }
    setState(() {
      _lines.removeAt(index);
      _errorMessage = null;
    });
    _refreshPreview();
  }

  void _onPlotChanged(String? plotId, List<PlotWithRelations> campaignPlots) {
    PlotWithRelations? selected;
    if (plotId != null) {
      for (final entry in campaignPlots) {
        if (entry.lote.id == plotId) {
          selected = entry;
          break;
        }
      }
    }
    final changedPlot = selected?.lote.id != _selectedPlotId;
    var clearedManual = false;
    setState(() {
      _selectedPlotId = selected?.lote.id;
      if (selected != null) {
        _areaController.text = formatHectaresValue(selected.lote.hectareas);
      }
      if (changedPlot) {
        for (var i = 0; i < _lines.length; i++) {
          if (_lines[i].draft.manualAllocations.isNotEmpty) {
            clearedManual = true;
            _lines[i] = _lines[i].clearManualLots();
          }
        }
      }
      _errorMessage = null;
    });
    if (clearedManual && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Se restableció a FIFO al cambiar la parcela.'),
          ),
        );
    }
    _refreshPreview();
  }

  ({ApplicationDraft draft, List<Producto> products, int areaScale2})?
  _buildPreviewPayload() {
    final plotId = _selectedPlotId;
    final areaScale2 = _parseAreaScale2();
    if (plotId == null ||
        plotId.isEmpty ||
        areaScale2 == null ||
        _lines.isEmpty) {
      return null;
    }

    final itemDrafts = <ApplicationItemDraft>[];
    final products = <Producto>[];

    for (final line in _lines) {
      try {
        final resolved = line.draft.resolveQuantity(areaScale2: areaScale2);
        if (resolved.quantityScale4 <= 0) {
          return null;
        }
      } catch (_) {
        return null;
      }
      products.add(line.product);
      itemDrafts.add(line.draft);
    }

    String previewDate;
    try {
      previewDate = normalizeCanonicalApplicationIsoDate(
        _dateController.text,
        fieldName: 'date',
      );
    } on StockAllocationValidationException {
      previewDate = todayApplicationIsoDate();
    }

    final allStages =
        ref.read(campanaEtapasStreamProvider(widget.campaignId)).value ??
        const <CampanaEtapa>[];
    final foliarStages = allStages
        .where((s) => s.esSiembra == 0)
        .toList(growable: false);
    final selectedStage = _resolveSelectedStage(foliarStages);

    return (
      draft: ApplicationDraft(
        campaignId: widget.campaignId,
        plotId: plotId,
        stageOrder: selectedStage?.orden ?? 1,
        stageName: selectedStage?.nombre ?? 'Vista previa',
        area: areaScale2,
        date: previewDate,
        items: itemDrafts,
      ),
      products: products,
      areaScale2: areaScale2,
    );
  }

  Future<void> _refreshPreview() async {
    final requestId = ++_previewRequestId;
    final payload = _buildPreviewPayload();
    if (payload == null) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isPreviewLoading = false;
        _previews = null;
        _previewProducts = const <Producto>[];
        _previewAreaScale2 = null;
        _previewError = null;
      });
      return;
    }

    setState(() {
      _isPreviewLoading = true;
      _previewError = null;
    });

    try {
      final result = await ref
          .read(appRepositoryProvider)
          .preview(payload.draft);
      if (!mounted || requestId != _previewRequestId) {
        return;
      }
      setState(() {
        _isPreviewLoading = false;
        _previews = result;
        _previewProducts = payload.products;
        _previewAreaScale2 = payload.areaScale2;
        _previewError = null;
      });
    } catch (error) {
      if (!mounted || requestId != _previewRequestId) {
        return;
      }
      final productsById = <String, Producto>{
        for (final product in payload.products) product.id: product,
      };
      setState(() {
        _isPreviewLoading = false;
        _previews = null;
        _previewProducts = const <Producto>[];
        _previewAreaScale2 = null;
        _previewError = mapApplicationErrorMessage(
          error,
          productsById: productsById,
        );
      });
    }
  }

  Future<void> _showPreviewModal() {
    return showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _FifoPreviewCard(
                isLoading: _isPreviewLoading,
                errorMessage: _previewError,
                previews: _previews,
                previewProducts: _previewProducts,
                areaScale2: _previewAreaScale2,
                lines: _lines,
              ),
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

  Future<void> _save(
    List<PlotWithRelations> campaignPlots,
    List<CampanaEtapa> foliarStages,
  ) async {
    if (_isSaving) {
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final plotExists = campaignPlots.any((p) => p.lote.id == _selectedPlotId);
    if (_selectedPlotId == null || !plotExists) {
      setState(() {
        _errorMessage = 'Selecciona un lote de la campaña activa.';
      });
      return;
    }

    final selectedStage = _resolveSelectedStage(foliarStages);
    if (selectedStage == null) {
      setState(() {
        _errorMessage =
            'Configura al menos una etapa foliar en "Gestionar etapas".';
      });
      return;
    }

    final areaScale2 = _parseAreaScale2();
    if (areaScale2 == null) {
      setState(() {
        _errorMessage = 'Ingresa una superficie válida mayor a 0.';
      });
      return;
    }

    late final String canonicalDate;
    try {
      canonicalDate = normalizeCanonicalApplicationIsoDate(
        _dateController.text,
        fieldName: 'date',
      );
    } on StockAllocationValidationException {
      setState(() {
        _errorMessage = 'Ingresa una fecha válida (AAAA-MM-DD).';
      });
      return;
    }

    if (_lines.isEmpty) {
      setState(() {
        _errorMessage = 'Agrega al menos un insumo a la aplicación.';
      });
      return;
    }

    final itemDrafts = <ApplicationItemDraft>[];
    final productsById = <String, Producto>{};
    for (final line in _lines) {
      productsById[line.product.id] = line.product;
      itemDrafts.add(line.draft);
    }

    final notesTrimmed = _notesController.text.trim();
    final draft = ApplicationDraft(
      campaignId: widget.campaignId,
      plotId: _selectedPlotId!,
      stageOrder: selectedStage.orden,
      stageName: selectedStage.nombre,
      area: areaScale2,
      date: canonicalDate,
      notes: notesTrimmed.isEmpty ? null : notesTrimmed,
      items: itemDrafts,
    );

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final createdId = await ref
          .read(appRepositoryProvider)
          .createApplication(draft);
      if (!mounted) {
        return;
      }
      triggerSuccessHaptic();
      _allowPop = true;
      Navigator.of(context).pop(createdId);
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isSaving = false;
        _errorMessage = mapApplicationErrorMessage(
          error,
          productsById: productsById,
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final lotesAsync = ref.watch(lotesStreamProvider(''));
    final campaignPlots =
        (lotesAsync.value ?? const <PlotWithRelations>[])
            .where((entry) => entry.lote.campanaId == widget.campaignId)
            .toList(growable: false)
          ..sort((a, b) {
            final prodCmp = a.productor.nombre.toLowerCase().compareTo(
              b.productor.nombre.toLowerCase(),
            );
            if (prodCmp != 0) {
              return prodCmp;
            }
            return a.lote.nombreLote.toLowerCase().compareTo(
              b.lote.nombreLote.toLowerCase(),
            );
          });

    final effectivePlotId =
        campaignPlots.any((p) => p.lote.id == _selectedPlotId)
        ? _selectedPlotId
        : null;

    final stagesAsync = ref.watch(
      campanaEtapasStreamProvider(widget.campaignId),
    );
    final allStages = stagesAsync.value ?? const <CampanaEtapa>[];
    if (stagesAsync.hasValue && allStages.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _ensureStagesIfNeeded(allStages);
        }
      });
    }
    final foliarStages = allStages
        .where((s) => s.esSiembra == 0)
        .toList(growable: false);
    final effectiveStage = _resolveSelectedStage(foliarStages);

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.94;
    final areaScale2 = _parseAreaScale2();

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
                      child: Text(
                        'Nueva aplicación',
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
                        if (_errorMessage != null) ...[
                          ApplicationErrorBanner(message: _errorMessage!),
                          const SizedBox(height: 12),
                        ],
                        if (lotesAsync.isLoading && !lotesAsync.hasValue)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 8),
                            child: LinearProgressIndicator(),
                          )
                        else if (campaignPlots.isEmpty) ...[
                          const ApplicationErrorBanner(
                            message:
                                'No hay lotes registrados en esta campaña. Crea un lote en Productores antes de registrar aplicaciones.',
                          ),
                          const SizedBox(height: 12),
                        ],
                        DropdownButtonFormField<String>(
                          key: ValueKey<String?>('plot_$effectivePlotId'),
                          initialValue: effectivePlotId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Productor / Lote *',
                          ),
                          hint: const Text('Selecciona un lote'),
                          items: campaignPlots
                              .map(
                                (entry) => DropdownMenuItem<String>(
                                  value: entry.lote.id,
                                  child: Text(
                                    '${entry.productor.nombre} — ${entry.lote.nombreLote} '
                                    '(${formatHectaresValue(entry.lote.hectareas)} ha)',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(growable: false),
                          onChanged: _isSaving || campaignPlots.isEmpty
                              ? null
                              : (value) => _onPlotChanged(value, campaignPlots),
                          validator: (value) {
                            if (value == null || value.isEmpty) {
                              return 'Selecciona un lote.';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),
                        FieldDecimalInput(
                          controller: _areaController,
                          enabled: !_isSaving,
                          showDecimalKey: true,
                          decoration: const InputDecoration(
                            labelText: 'Superficie (ha) *',
                            hintText: 'Ej. 44.00',
                          ),
                          validator: (value) {
                            final parsed = ScaledDecimal.tryParseLocale(
                              value ?? '',
                              scale: ScaledDecimal.areaScale,
                              minValue: 1,
                              maxValue: ScaledDecimal.maxAreaScale2,
                            );
                            if (parsed == null) {
                              return 'Ingresa ha > 0';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),
                        if (foliarStages.isEmpty && stagesAsync.hasValue) ...[
                          const ApplicationErrorBanner(
                            message:
                                'No hay etapas foliares configuradas para esta campaña.',
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                            ),
                            onPressed: _isSaving
                                ? null
                                : () => showManageStagesSheet(
                                    context,
                                    widget.campaignId,
                                  ),
                            icon: const Icon(Icons.tune),
                            label: const Text('Gestionar etapas'),
                          ),
                        ] else
                          DropdownButtonFormField<String>(
                            key: ValueKey<String?>(
                              'stage_${effectiveStage?.id}',
                            ),
                            initialValue: effectiveStage?.id,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Etapa *',
                            ),
                            hint: const Text('Selecciona una etapa'),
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
                            onChanged: _isSaving || foliarStages.isEmpty
                                ? null
                                : (value) {
                                    setState(() {
                                      _selectedStageId = value;
                                      _errorMessage = null;
                                    });
                                    _refreshPreview();
                                  },
                            validator: (value) {
                              if (value == null || value.isEmpty) {
                                return 'Selecciona una etapa.';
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
                              normalizeCanonicalApplicationIsoDate(trimmed);
                              return null;
                            } on StockAllocationValidationException {
                              return 'Formato AAAA-MM-DD.';
                            }
                          },
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _notesController,
                          enabled: !_isSaving,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText: 'Observaciones',
                            hintText: 'Opcional',
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Insumos aplicados (${_lines.length})',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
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
                              'Sin insumos todavía. Toca "Agregar insumo" para armar la mezcla.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          )
                        else
                          for (var i = 0; i < _lines.length; i++) ...[
                            _CompactApplicationLineCard(
                              line: _lines[i],
                              areaScale2: areaScale2,
                              preview:
                                  _previews != null && i < _previews!.length
                                  ? _previews![i]
                                  : null,
                              isSaving: _isSaving,
                              onTap: () => _editLineAt(i),
                              onRemove: () => _removeLine(i),
                            ),
                            const SizedBox(height: 8),
                          ],
                        const SizedBox(height: 4),
                        FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: _isSaving ? null : _openAddItemSheet,
                          icon: const Icon(Icons.add),
                          label: const Text('Agregar insumo'),
                        ),
                        if (_previews != null || _previewError != null) ...[
                          const SizedBox(height: 14),
                          _FifoPreviewCard(
                            isLoading: _isPreviewLoading,
                            errorMessage: _previewError,
                            previews: _previews,
                            previewProducts: _previewProducts,
                            areaScale2: _previewAreaScale2,
                            lines: _lines,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              _ApplicationStickySummaryBar(
                itemCount: _lines.length,
                isLoading: _isPreviewLoading,
                errorMessage: _previewError,
                previews: _previews,
                onTap: (_previews != null || _previewError != null)
                    ? _showPreviewModal
                    : null,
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
                        onPressed:
                            _isSaving ||
                                campaignPlots.isEmpty ||
                                foliarStages.isEmpty
                            ? null
                            : () => _save(campaignPlots, foliarStages),
                        child: _isSaving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('Guardar'),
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

class _FifoPreviewCard extends StatelessWidget {
  const _FifoPreviewCard({
    required this.isLoading,
    required this.errorMessage,
    required this.previews,
    required this.previewProducts,
    required this.areaScale2,
    required this.lines,
  });

  final bool isLoading;
  final String? errorMessage;
  final List<ApplicationItemPreview>? previews;
  final List<Producto> previewProducts;
  final int? areaScale2;
  final List<_CompactAppDraftLine> lines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (errorMessage != null) {
      return ApplicationErrorBanner(message: errorMessage!);
    }

    final currentPreviews = previews;
    if (currentPreviews == null) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: colorScheme.outlineVariant),
        ),
        child: Row(
          children: [
            if (isLoading)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(
                Icons.layers_outlined,
                size: 20,
                color: colorScheme.onSurfaceVariant,
              ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                isLoading
                    ? 'Calculando capas FIFO...'
                    : 'Completa lote, superficie y al menos un insumo para ver la previsualización FIFO en vivo.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      );
    }

    var totalGrossCents = 0;
    var totalNetCents = 0;
    var hasShortage = false;

    for (final item in currentPreviews) {
      totalGrossCents = ScaledDecimal.safeAdd(
        totalGrossCents,
        item.grossCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      totalNetCents = ScaledDecimal.safeAdd(
        totalNetCents,
        item.netCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      if (item.pendingQuantity > 0) {
        hasShortage = true;
      }
    }

    final totalPrepaidCents = ScaledDecimal.safeSubtract(
      totalGrossCents,
      totalNetCents,
      minValue: 0,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    final perHaCents = areaScale2 != null && areaScale2! > 0
        ? netCostPerHaCents(netCents: totalNetCents, areaScale2: areaScale2!)
        : 0;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: hasShortage
            ? colorScheme.errorContainer
            : colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Previsualización FIFO',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: hasShortage
                        ? colorScheme.onErrorContainer
                        : colorScheme.onSecondaryContainer,
                  ),
                ),
              ),
              if (isLoading)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                ApplicationStatusBadge(
                  label: hasShortage ? 'Con faltante' : 'Stock cubierto',
                  icon: hasShortage
                      ? Icons.warning_amber_rounded
                      : Icons.check_circle_outline,
                  backgroundColor: hasShortage
                      ? colorScheme.error
                      : colorScheme.primary,
                  foregroundColor: hasShortage
                      ? colorScheme.onError
                      : colorScheme.onPrimary,
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              ApplicationMetricItem(
                label: 'Bruto',
                value: formatBs(totalGrossCents),
              ),
              ApplicationMetricItem(
                label: 'Prepagado',
                value: formatBs(totalPrepaidCents),
              ),
              ApplicationMetricItem(
                label: 'Neto',
                value: formatBs(totalNetCents),
                highlight: !hasShortage,
              ),
              ApplicationMetricItem(
                label: 'Por ha',
                value: '${formatBs(perHaCents)}/ha',
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < currentPreviews.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _PreviewItemBreakdown(
              preview: currentPreviews[i],
              product: i < previewProducts.length ? previewProducts[i] : null,
              policy: i < lines.length
                  ? lines[i].draft.shortagePolicy
                  : StockShortagePolicy.block,
            ),
          ],
        ],
      ),
    );
  }
}

class _PreviewItemBreakdown extends StatelessWidget {
  const _PreviewItemBreakdown({
    required this.preview,
    required this.product,
    required this.policy,
  });

  final ApplicationItemPreview preview;
  final Producto? product;
  final StockShortagePolicy policy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final unit = product?.unidad;
    final name = product?.nombreCanonico ?? preview.productId;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$name • ${formatQuantityValue(preview.quantity, unit: unit)}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                formatBs(preview.netCents),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colorScheme.primary,
                ),
              ),
            ],
          ),
          if (preview.consumptions.isNotEmpty) ...[
            const SizedBox(height: 6),
            for (final consumption in preview.consumptions)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '${consumption.originLabel}: '
                  '${formatQuantityValue(consumption.quantity, unit: unit)} × '
                  'Bs ${formatUnitCostBs(consumption.unitCost)} = '
                  '${formatBs(consumption.grossCents)}'
                  '${consumption.isPrepaid ? ' (Prepagado: Bs 0.00)' : ''}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
          if (preview.pendingQuantity > 0) ...[
            const SizedBox(height: 6),
            Text(
              policy == StockShortagePolicy.block
                  ? 'Faltante: ${formatQuantityValue(preview.pendingQuantity, unit: unit)} — se bloqueará al guardar salvo que elijas "Registrar pendiente de factura".'
                  : 'Faltante: ${formatQuantityValue(preview.pendingQuantity, unit: unit)} — se registrará como pendiente de factura.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
