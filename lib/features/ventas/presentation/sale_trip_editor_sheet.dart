import 'package:flutter/material.dart';

import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/collapsible_details_section.dart';
import '../../../core/widgets/dirty_form_guard.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../../core/widgets/field_decimal_input.dart';
import '../../campanas/domain/campana_models.dart';
import '../../compras/domain/purchase_draft.dart';
import '../domain/sale_audit.dart';

/// Immutable draft representing one grain delivery trip or weight adjustment
/// edited through [SaleTripEditorSheet].
class SaleTripDraftData {
  const SaleTripDraftData({
    this.isAdjustment = false,
    this.plotId,
    this.dateText = '',
    this.guideText = '',
    this.plateText = '',
    this.netKgText = '',
    this.discountKgText = '0',
    this.auditedKgText = '',
    this.priceOverrideText = '',
    this.notesText = '',
    this.ocrWarnings = const <String>[],
  });

  final bool isAdjustment;
  final String? plotId;
  final String dateText;
  final String guideText;
  final String plateText;
  final String netKgText;
  final String discountKgText;
  final String auditedKgText;
  final String priceOverrideText;
  final String notesText;
  final List<String> ocrWarnings;

  SaleTripDraftData copyWith({
    bool? isAdjustment,
    String? plotId,
    String? dateText,
    String? guideText,
    String? plateText,
    String? netKgText,
    String? discountKgText,
    String? auditedKgText,
    String? priceOverrideText,
    String? notesText,
    List<String>? ocrWarnings,
  }) {
    return SaleTripDraftData(
      isAdjustment: isAdjustment ?? this.isAdjustment,
      plotId: plotId ?? this.plotId,
      dateText: dateText ?? this.dateText,
      guideText: guideText ?? this.guideText,
      plateText: plateText ?? this.plateText,
      netKgText: netKgText ?? this.netKgText,
      discountKgText: discountKgText ?? this.discountKgText,
      auditedKgText: auditedKgText ?? this.auditedKgText,
      priceOverrideText: priceOverrideText ?? this.priceOverrideText,
      notesText: notesText ?? this.notesText,
      ocrWarnings: ocrWarnings ?? this.ocrWarnings,
    );
  }
}

enum SaleTripEditorAction { save, remove }

class SaleTripEditorResult {
  const SaleTripEditorResult({required this.action, required this.data});

  final SaleTripEditorAction action;
  final SaleTripDraftData data;
}

/// Opens a modal bottom sheet to create or edit one grain trip or adjustment.
Future<SaleTripEditorResult?> showSaleTripEditorSheet(
  BuildContext context, {
  required List<PlotWithRelations> campaignPlots,
  int? headerPricePerTonneScale4,
  SaleTripDraftData? existing,
  bool initialIsAdjustment = false,
  bool allowAddAnother = false,
  bool allowRemove = false,
  ValueChanged<SaleTripDraftData>? onCommitAddAnother,
}) {
  return showModalBottomSheet<SaleTripEditorResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => SaleTripEditorSheet(
      campaignPlots: campaignPlots,
      headerPricePerTonneScale4: headerPricePerTonneScale4,
      existing: existing,
      initialIsAdjustment: initialIsAdjustment,
      allowAddAnother: allowAddAnother,
      allowRemove: allowRemove,
      onCommitAddAnother: onCommitAddAnother,
    ),
  );
}

class SaleTripEditorSheet extends StatefulWidget {
  const SaleTripEditorSheet({
    super.key,
    required this.campaignPlots,
    this.headerPricePerTonneScale4,
    this.existing,
    this.initialIsAdjustment = false,
    this.allowAddAnother = false,
    this.allowRemove = false,
    this.onCommitAddAnother,
  });

  final List<PlotWithRelations> campaignPlots;
  final int? headerPricePerTonneScale4;
  final SaleTripDraftData? existing;
  final bool initialIsAdjustment;
  final bool allowAddAnother;
  final bool allowRemove;
  final ValueChanged<SaleTripDraftData>? onCommitAddAnother;

  @override
  State<SaleTripEditorSheet> createState() => _SaleTripEditorSheetState();
}

class _SaleTripEditorSheetState extends State<SaleTripEditorSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _guideController;
  late final TextEditingController _dateController;
  late final TextEditingController _plateController;
  late final TextEditingController _netKgController;
  late final TextEditingController _discountKgController;
  late final TextEditingController _auditedKgController;
  late final TextEditingController _priceOverrideController;
  late final TextEditingController _notesController;

  late bool _isAdjustment;
  String? _plotId;
  String? _errorMessage;
  String? _infoMessage;
  bool _allowPop = false;

  late bool _initialAdjustment;
  String? _initialPlotId;
  late String _initialDateText;
  late String _initialGuideText;
  late String _initialPlateText;
  late String _initialNetKgText;
  late String _initialDiscountKgText;
  late String _initialAuditedKgText;
  late String _initialPriceOverrideText;
  late String _initialNotesText;

  void _captureInitialSnapshot() {
    _initialAdjustment = _isAdjustment;
    _initialPlotId = _plotId;
    _initialDateText = _dateController.text;
    _initialGuideText = _guideController.text;
    _initialPlateText = _plateController.text;
    _initialNetKgText = _netKgController.text;
    _initialDiscountKgText = _discountKgController.text;
    _initialAuditedKgText = _auditedKgController.text;
    _initialPriceOverrideText = _priceOverrideController.text;
    _initialNotesText = _notesController.text;
  }

  bool get _isDirty =>
      _isAdjustment != _initialAdjustment ||
      _plotId != _initialPlotId ||
      _dateController.text != _initialDateText ||
      _guideController.text != _initialGuideText ||
      _plateController.text != _initialPlateText ||
      _netKgController.text != _initialNetKgText ||
      _discountKgController.text != _initialDiscountKgText ||
      _auditedKgController.text != _initialAuditedKgText ||
      _priceOverrideController.text != _initialPriceOverrideText ||
      _notesController.text != _initialNotesText;

  bool get _isEditMode => widget.existing != null;

  static String _todayIso() {
    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '${now.year}-$m-$d';
  }

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _isAdjustment = existing?.isAdjustment ?? widget.initialIsAdjustment;
    _plotId =
        existing?.plotId ??
        (widget.campaignPlots.isNotEmpty
            ? widget.campaignPlots.first.lote.id
            : null);
    _guideController = TextEditingController(text: existing?.guideText ?? '');
    final rawDate = existing?.dateText.trim() ?? '';
    _dateController = TextEditingController(
      text: rawDate.isNotEmpty ? rawDate : _todayIso(),
    );
    _plateController = TextEditingController(text: existing?.plateText ?? '');
    _netKgController = TextEditingController(text: existing?.netKgText ?? '');
    _discountKgController = TextEditingController(
      text: existing?.discountKgText ?? '0',
    );
    _auditedKgController = TextEditingController(
      text: existing?.auditedKgText ?? '',
    );
    _priceOverrideController = TextEditingController(
      text: existing?.priceOverrideText ?? '',
    );
    _notesController = TextEditingController(text: existing?.notesText ?? '');
    _captureInitialSnapshot();

    for (final c in [
      _guideController,
      _dateController,
      _plateController,
      _netKgController,
      _discountKgController,
      _auditedKgController,
      _priceOverrideController,
      _notesController,
    ]) {
      c.addListener(_onChanged);
    }
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    for (final c in [
      _guideController,
      _dateController,
      _plateController,
      _netKgController,
      _discountKgController,
      _auditedKgController,
      _priceOverrideController,
      _notesController,
    ]) {
      c.removeListener(_onChanged);
    }
    _guideController.dispose();
    _dateController.dispose();
    _plateController.dispose();
    _netKgController.dispose();
    _discountKgController.dispose();
    _auditedKgController.dispose();
    _priceOverrideController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  int? _parseSignedKgScale4(String text) {
    return ScaledDecimal.tryParseLocale(
      text,
      scale: ScaledDecimal.quantityScale,
      minValue: -ScaledDecimal.maxQuantityScale4,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
  }

  int? _parseNonNegativeKgScale4(String text) {
    return ScaledDecimal.tryParseLocale(
      text,
      scale: ScaledDecimal.quantityScale,
      minValue: 0,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
  }

  int? _parsePriceScale4(String text) {
    return ScaledDecimal.tryParseLocale(
      text,
      scale: ScaledDecimal.priceScale,
      minValue: 0,
      maxValue: ScaledDecimal.maxPriceScale4,
    );
  }

  GrainDeliveryAudit? _buildTripAudit() {
    if (_isAdjustment) return null;
    final netKg = _parseSignedKgScale4(_netKgController.text);
    final auditedRaw = _auditedKgController.text.trim();
    if (netKg == null || netKg == 0 || auditedRaw.isEmpty) {
      return null;
    }
    final auditedKg = _parseSignedKgScale4(auditedRaw);
    if (auditedKg == null) return null;
    final discountKg = _discountKgController.text.trim().isEmpty
        ? 0
        : _parseNonNegativeKgScale4(_discountKgController.text);
    if (discountKg == null) return null;
    final liquidKg = netKg - discountKg;
    final unitPrice = _priceOverrideController.text.trim().isNotEmpty
        ? (_parsePriceScale4(_priceOverrideController.text) ?? 0)
        : (widget.headerPricePerTonneScale4 ?? 0);
    final totalCents = computeGrainTotalCents(
      liquidKgScale4: liquidKg,
      pricePerTonneScale4: unitPrice,
    );
    return GrainDeliveryAudit.fromValues(
      guideNumber: _guideController.text.trim().isEmpty
          ? 'S/N'
          : _guideController.text.trim(),
      netWeightKgScale4: netKg,
      discountKgScale4: discountKg,
      liquidWeightKgScale4: liquidKg,
      unitPricePerTonneScale4: unitPrice,
      storedTotalCents: totalCents,
      auditedLiquidWeightKgScale4: auditedKg,
    );
  }

  SaleTripDraftData? _validateAndBuild() {
    setState(() => _infoMessage = null);
    if (!(_formKey.currentState?.validate() ?? false)) {
      return null;
    }
    if (_plotId == null || _plotId!.trim().isEmpty) {
      setState(() => _errorMessage = 'Selecciona un productor / lote.');
      return null;
    }
    final netKg = _parseSignedKgScale4(_netKgController.text);
    if (netKg == null || netKg == 0) {
      setState(
        () => _errorMessage = 'Ingresa un peso neto distinto de cero.',
      );
      return null;
    }
    if (!_isAdjustment && netKg < 0) {
      setState(
        () => _errorMessage = 'Activa "Ajuste / descuento de peso" para valores negativos.',
      );
      return null;
    }
    setState(() => _errorMessage = null);
    return SaleTripDraftData(
      isAdjustment: _isAdjustment,
      plotId: _plotId,
      dateText: _dateController.text.trim(),
      guideText: _guideController.text.trim(),
      plateText: _isAdjustment ? '' : _plateController.text.trim(),
      netKgText: _netKgController.text.trim(),
      discountKgText: _isAdjustment
          ? '0'
          : (_discountKgController.text.trim().isEmpty
                ? '0'
                : _discountKgController.text.trim()),
      auditedKgText: _isAdjustment ? '' : _auditedKgController.text.trim(),
      priceOverrideText: _priceOverrideController.text.trim(),
      notesText: _notesController.text.trim(),
      ocrWarnings: const <String>[],
    );
  }

  void _saveAndClose() {
    final built = _validateAndBuild();
    if (built == null) return;
    _allowPop = true;
    Navigator.of(context).pop(
      SaleTripEditorResult(action: SaleTripEditorAction.save, data: built),
    );
  }

  void _saveAndAddAnother() {
    final callback = widget.onCommitAddAnother;
    if (callback == null) return;
    final built = _validateAndBuild();
    if (built == null) return;
    callback(built);
    setState(() {
      _guideController.clear();
      _plateController.clear();
      _netKgController.clear();
      _discountKgController.text = '0';
      _auditedKgController.clear();
      _priceOverrideController.clear();
      _notesController.clear();
      _errorMessage = null;
      _infoMessage = 'Viaje agregado. Carga el siguiente.';
      _captureInitialSnapshot();
    });
  }

  void _removeAndClose() {
    _allowPop = true;
    Navigator.of(context).pop(
      SaleTripEditorResult(
        action: SaleTripEditorAction.remove,
        data: widget.existing ?? const SaleTripDraftData(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.92;
    final tripAudit = _buildTripAudit();
    final hasTripAlert =
        tripAudit != null &&
        (tripAudit.hasDigitTransposition || tripAudit.hasWeightDiscrepancy);
    final showAddAnother =
        !_isEditMode &&
        widget.allowAddAnother &&
        widget.onCommitAddAnother != null;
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
                          _isEditMode
                              ? (_isAdjustment
                                    ? 'Editar ajuste'
                                    : 'Editar viaje')
                              : (_isAdjustment
                                    ? 'Agregar ajuste'
                                    : 'Agregar viaje'),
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
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                        DropdownButtonFormField<String>(
                          key: ValueKey<String?>('trip-editor-plot-$_plotId'),
                          initialValue: _plotId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Productor / Lote *',
                          ),
                          items: widget.campaignPlots
                              .map(
                                (entry) => DropdownMenuItem<String>(
                                  value: entry.lote.id,
                                  child: Text(
                                    '${entry.productor.nombre} · ${entry.lote.nombreLote} '
                                    '(${ScaledDecimal.formatHectares(entry.lote.hectareas)} ha)',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(growable: false),
                          onChanged: (value) => setState(() => _plotId = value),
                          validator: (value) =>
                              value == null ? 'Selecciona un lote.' : null,
                        ),
                        const SizedBox(height: 6),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Ajuste / descuento de peso'),
                          value: _isAdjustment,
                          onChanged: (value) {
                            setState(() {
                              _isAdjustment = value;
                              if (value) {
                                _plateController.clear();
                                _discountKgController.text = '0';
                                _auditedKgController.clear();
                              }
                            });
                          },
                        ),
                        const SizedBox(height: 8),
                        TextFormField(
                          controller: _guideController,
                          decoration: InputDecoration(
                            labelText: _isAdjustment
                                ? 'Referencia de ajuste *'
                                : 'Nro. guía *',
                          ),
                          maxLength: 60,
                          validator: (value) => (value?.trim() ?? '').isEmpty
                              ? 'Ingresa el número de guía.'
                              : null,
                        ),
                        const SizedBox(height: 8),
                        FieldDateChips(
                          controller: _dateController,
                          label: 'Fecha ingreso *',
                          validator: (value) {
                            final trimmed = value?.trim() ?? '';
                            try {
                              normalizeCanonicalIsoDate(trimmed);
                              return null;
                            } on ArgumentError {
                              return 'Fecha inválida (AAAA-MM-DD).';
                            }
                          },
                        ),
                        const SizedBox(height: 12),
                        FieldDecimalInput(
                          controller: _netKgController,
                          showDecimalKey: true,
                          decoration: InputDecoration(
                            labelText: _isAdjustment
                                ? 'Ajuste peso neto (kg, ej. -450) *'
                                : 'Peso neto (kg) *',
                            suffixText: 'kg',
                          ),
                          validator: (value) {
                            final parsed = _parseSignedKgScale4(value ?? '');
                            if (parsed == null || parsed == 0) {
                              return 'Peso neto distinto de 0 requerido.';
                            }
                            if (!_isAdjustment && parsed < 0) {
                              return 'Activa ajuste para pesos negativos.';
                            }
                            return null;
                          },
                        ),
                        if (!_isAdjustment) ...[
                          const SizedBox(height: 12),
                          FieldDecimalInput(
                            controller: _discountKgController,
                            showDecimalKey: true,
                            decoration: const InputDecoration(
                              labelText: 'Descuento humedad/impureza (kg)',
                              suffixText: 'kg',
                            ),
                            validator: (value) {
                              final trimmed = value?.trim() ?? '';
                              if (trimmed.isEmpty) return null;
                              if (_parseNonNegativeKgScale4(trimmed) == null) {
                                return 'Descuento >= 0 inválido.';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 12),
                          FieldDecimalInput(
                            controller: _auditedKgController,
                            showDecimalKey: true,
                            decoration: const InputDecoration(
                              labelText:
                                  'Peso líquido ticket balanza (kg, opcional)',
                              hintText: 'Para detectar inversión de dígitos',
                              suffixText: 'kg',
                            ),
                            validator: (value) {
                              final trimmed = value?.trim() ?? '';
                              if (trimmed.isEmpty) return null;
                              if (_parseSignedKgScale4(trimmed) == null) {
                                return 'Peso auditado inválido.';
                              }
                              return null;
                            },
                          ),
                        ],
                        if (hasTripAlert && tripAudit.alerts.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: tripAudit.hasDigitTransposition
                                  ? semantic.dangerBg
                                  : semantic.warningBg,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final alert in tripAudit.alerts)
                                  Text(
                                    '• $alert',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: tripAudit.hasDigitTransposition
                                          ? semantic.dangerFg
                                          : semantic.warningFg,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        CollapsibleDetailsSection(
                          initiallyExpanded:
                              _plateController.text.trim().isNotEmpty ||
                              _priceOverrideController.text.trim().isNotEmpty ||
                              _notesController.text.trim().isNotEmpty,
                          children: [
                            if (!_isAdjustment) ...[
                              TextFormField(
                                controller: _plateController,
                                decoration: const InputDecoration(
                                  labelText: 'Placa camión (opcional)',
                                ),
                                maxLength: 30,
                              ),
                              const SizedBox(height: 10),
                            ],
                            FieldDecimalInput(
                              controller: _priceOverrideController,
                              showDecimalKey: true,
                              decoration: const InputDecoration(
                                labelText: 'Precio unit. distinto (Bs/TN, opc.)',
                                prefixText: 'Bs ',
                              ),
                              validator: (value) {
                                final trimmed = value?.trim() ?? '';
                                if (trimmed.isEmpty) return null;
                                if (_parsePriceScale4(trimmed) == null) {
                                  return 'Precio inválido (>= 0).';
                                }
                                return null;
                              },
                            ),
                            const SizedBox(height: 10),
                            TextFormField(
                              controller: _notesController,
                              decoration: const InputDecoration(
                                labelText: 'Observaciones (opcional)',
                              ),
                              maxLines: 2,
                            ),
                          ],
                        ),
                        if (_isEditMode && widget.allowRemove) ...[
                          const SizedBox(height: 12),
                          Align(
                            alignment: Alignment.centerRight,
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: colorScheme.error,
                                minimumSize: const Size(48, 48),
                              ),
                              onPressed: _removeAndClose,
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
