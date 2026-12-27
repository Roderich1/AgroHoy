import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/collapsible_details_section.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/dirty_form_guard.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../../core/widgets/field_decimal_input.dart';
import '../../../core/widgets/field_feedback.dart';
import '../../../core/widgets/form_sheet_scaffold.dart';
import '../../../core/widgets/photo_viewer_dialog.dart';
import '../../apuntes/domain/field_note_models.dart';
import '../../ocr/presentation/scan_queue_sheet.dart';
import '../../ocr/presentation/scan_review_evidence.dart';
import '../domain/operating_cost_allocation.dart';
import '../domain/operating_cost_models.dart';
import 'operating_costs_providers.dart';

/// Opens the modal bottom sheet to record a new non-agrochemical operating cost
/// or third-party seed sale with exact live proration preview.
Future<bool?> showOperatingCostFormSheet(
  BuildContext context, {
  required String campaignId,
  QueuedScanReview? scanReview,
  FieldNotePrefill? fieldNotePrefill,
  OperatingCostKind? initialKind,
  int? initialDieselDeductionCents,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => OperatingCostFormSheet(
      campaignId: campaignId,
      scanReview: scanReview,
      fieldNotePrefill: fieldNotePrefill,
      initialKind: initialKind,
      initialDieselDeductionCents: initialDieselDeductionCents,
    ),
  );
}

/// Modal form for creating an operating cost accrual and its producer split.
class OperatingCostFormSheet extends ConsumerStatefulWidget {
  const OperatingCostFormSheet({
    super.key,
    required this.campaignId,
    this.scanReview,
    this.fieldNotePrefill,
    this.initialKind,
    this.initialDieselDeductionCents,
  });

  final String campaignId;
  final QueuedScanReview? scanReview;
  final FieldNotePrefill? fieldNotePrefill;
  final OperatingCostKind? initialKind;
  final int? initialDieselDeductionCents;

  @override
  ConsumerState<OperatingCostFormSheet> createState() =>
      _OperatingCostFormSheetState();
}

class _OperatingCostFormSheetState
    extends ConsumerState<OperatingCostFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _dateController;
  late final TextEditingController _detailController;
  late final TextEditingController _qtyController;
  late final TextEditingController _unitPriceController;
  late final TextEditingController _amountController;
  late final TextEditingController _exchangeRateController;
  late final TextEditingController _thirdPartyController;
  late final TextEditingController _dieselController;
  late final TextEditingController _referenceController;
  final Map<String, TextEditingController> _weightControllers =
      <String, TextEditingController>{};

  OperatingCostKind _kind = OperatingCostKind.grainFreight;
  OperatingCostRecordingMode _recordingMode =
      OperatingCostRecordingMode.quantityPrice;
  OperatingCostCurrency _currency = OperatingCostCurrency.bob;
  OperatingCostUnit _unit = OperatingCostUnit.tonnes;
  OperatingCostCollectionStatus? _collectionStatus;
  OperatingAllocationBasis _basis = OperatingAllocationBasis.hectares;
  final Set<String> _selectedProducerIds = <String>{};
  bool _initializedSelection = false;
  bool _isSaving = false;
  bool _allowPop = false;
  bool _registerInCashLedger = false;
  String? _errorMessage;

  late final String _initialDate;
  late final String _initialDetail;
  late final String _initialQty;
  late final String _initialUnitPrice;
  late final String _initialAmount;
  late final String _initialExchangeRate;
  late final String _initialThirdParty;
  late final String _initialDiesel;
  late final String _initialReference;
  late final OperatingCostKind _initialKind;
  late final OperatingCostRecordingMode _initialMode;
  late final OperatingCostCurrency _initialCurrency;
  late final OperatingCostUnit _initialUnit;
  late final OperatingCostCollectionStatus? _initialCollectionStatus;
  late final OperatingAllocationBasis _initialBasis;
  bool _lastKnownDirty = false;

  bool get _isDirty =>
      _dateController.text != _initialDate ||
      _detailController.text != _initialDetail ||
      _qtyController.text != _initialQty ||
      _unitPriceController.text != _initialUnitPrice ||
      _amountController.text != _initialAmount ||
      _exchangeRateController.text != _initialExchangeRate ||
      _thirdPartyController.text != _initialThirdParty ||
      _dieselController.text != _initialDiesel ||
      _referenceController.text != _initialReference ||
      _kind != _initialKind ||
      _recordingMode != _initialMode ||
      _currency != _initialCurrency ||
      _unit != _initialUnit ||
      _collectionStatus != _initialCollectionStatus ||
      _basis != _initialBasis ||
      _registerInCashLedger ||
      _weightControllers.values.any((c) => c.text.trim().isNotEmpty);

  void _syncDirtyState() {
    final current = _isDirty;
    if (current != _lastKnownDirty && mounted) {
      setState(() => _lastKnownDirty = current);
    }
  }

  @override
  void initState() {
    super.initState();
    _dateController = TextEditingController(text: _todayIso());
    _detailController = TextEditingController();
    _qtyController = TextEditingController();
    _unitPriceController = TextEditingController();
    _amountController = TextEditingController();
    _exchangeRateController = TextEditingController();
    _thirdPartyController = TextEditingController();
    _dieselController = TextEditingController();
    _referenceController = TextEditingController();

    for (final c in [
      _qtyController,
      _unitPriceController,
      _amountController,
      _exchangeRateController,
      _dieselController,
      _referenceController,
    ]) {
      c.addListener(_onPreviewInputChanged);
    }

    if (widget.initialKind != null) {
      _kind = widget.initialKind!;
      _unit = OperatingCostUnit.fromCode(_kind.unit);
    }
    final initialDiesel = widget.initialDieselDeductionCents;
    if (initialDiesel != null && initialDiesel > 0) {
      _dieselController.text = ScaledDecimal.format(
        initialDiesel,
        scale: ScaledDecimal.centsScale,
      );
    }
    final extraction = widget.scanReview?.extraction;
    if (extraction != null) {
      _prefillFromScan(extraction.header, extraction.lines);
    }
    final notePrefill = widget.fieldNotePrefill;
    if (notePrefill != null) {
      _dateController.text = notePrefill.date;
      _detailController.text = notePrefill.note.length > 200
          ? notePrefill.note.substring(0, 200)
          : notePrefill.note;
      final amount = notePrefill.estimatedAmountCents;
      if (amount != null) {
        _recordingMode = OperatingCostRecordingMode.directAmount;
        _unit = OperatingCostUnit.global;
        _amountController.text = ScaledDecimal.format(
          amount,
          scale: ScaledDecimal.centsScale,
        );
      }
    }
    _initialDate = _dateController.text;
    _initialDetail = _detailController.text;
    _initialQty = _qtyController.text;
    _initialUnitPrice = _unitPriceController.text;
    _initialAmount = _amountController.text;
    _initialExchangeRate = _exchangeRateController.text;
    _initialThirdParty = _thirdPartyController.text;
    _initialDiesel = _dieselController.text;
    _initialReference = _referenceController.text;
    _initialKind = _kind;
    _initialMode = _recordingMode;
    _initialCurrency = _currency;
    _initialUnit = _unit;
    _initialCollectionStatus = _collectionStatus;
    _initialBasis = _basis;
    for (final c in [
      _dateController,
      _detailController,
      _thirdPartyController,
    ]) {
      c.addListener(_syncDirtyState);
    }
  }

  void _prefillFromScan(
    Map<String, String?> header,
    List<Map<String, String?>> lines,
  ) {
    final date = header['date']?.trim() ?? '';
    if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date)) {
      final parsed = DateTime.tryParse(date);
      if (parsed != null && parsed.toIso8601String().split('T').first == date) {
        _dateController.text = date;
      }
    }
    if (header['currency'] == 'USD') {
      _currency = OperatingCostCurrency.usd;
    } else if (header['currency'] == 'BOB') {
      _currency = OperatingCostCurrency.bob;
    }
    final rate = header['exchangeRate']?.trim() ?? '';
    if (ScaledDecimal.tryParse(
          rate,
          scale: ScaledDecimal.priceScale,
          minValue: 1,
          maxValue: ScaledDecimal.maxPriceScale4,
        ) !=
        null) {
      _exchangeRateController.text = rate;
    }

    final firstLine = lines.isNotEmpty ? lines.first : null;
    final detail = [
      firstLine?['label'],
      header['supplier'],
      header['notes'],
    ].map((s) => s?.trim() ?? '').firstWhere((s) => s.isNotEmpty, orElse: () => '');
    if (detail.isNotEmpty) {
      _detailController.text = detail.length > 200
          ? detail.substring(0, 200)
          : detail;
    }
    final reference = [
      header['number'],
      header['supplier'],
    ].map((s) => s?.trim() ?? '').firstWhere((s) => s.isNotEmpty, orElse: () => '');
    if (reference.isNotEmpty) {
      _referenceController.text = reference.length > 120
          ? reference.substring(0, 120)
          : reference;
    }

    final singleQty = lines.length == 1
        ? ScaledDecimal.tryParse(
            firstLine?['quantity'] ?? '',
            scale: ScaledDecimal.quantityScale,
            minValue: 1,
            maxValue: ScaledDecimal.maxQuantityScale4,
          )
        : null;
    final singlePrice = lines.length == 1
        ? ScaledDecimal.tryParse(
            firstLine?['unitPrice'] ?? '',
            scale: ScaledDecimal.priceScale,
            minValue: 1,
            maxValue: ScaledDecimal.maxPriceScale4,
          )
        : null;
    if (singleQty != null && singlePrice != null) {
      _recordingMode = OperatingCostRecordingMode.quantityPrice;
      _qtyController.text = ScaledDecimal.format(
        singleQty,
        scale: ScaledDecimal.quantityScale,
        trimTrailingZeros: true,
      );
      _unitPriceController.text = ScaledDecimal.format(
        singlePrice,
        scale: ScaledDecimal.priceScale,
        trimTrailingZeros: true,
      );
      return;
    }

    final totalCents = ScaledDecimal.tryParse(
      header['total'] ?? '',
      scale: ScaledDecimal.centsScale,
      minValue: 1,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    if (totalCents != null) {
      _recordingMode = OperatingCostRecordingMode.directAmount;
      _unit = OperatingCostUnit.global;
      _amountController.text = ScaledDecimal.format(
        totalCents,
        scale: ScaledDecimal.centsScale,
      );
    }
  }

  void _onPreviewInputChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    for (final c in [
      _dateController,
      _detailController,
      _qtyController,
      _unitPriceController,
      _amountController,
      _exchangeRateController,
      _thirdPartyController,
      _dieselController,
      _referenceController,
      ..._weightControllers.values,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _weightControllerFor(String producerId) {
    return _weightControllers.putIfAbsent(producerId, () {
      final controller = TextEditingController();
      controller.addListener(_onPreviewInputChanged);
      return controller;
    });
  }

  void _syncInitialSelection(List<OperatingParticipant> participants) {
    if (_initializedSelection || participants.isEmpty) {
      return;
    }
    _initializedSelection = true;
    if (_basis == OperatingAllocationBasis.direct) {
      _selectedProducerIds
        ..clear()
        ..add(participants.first.id);
    } else {
      _selectedProducerIds
        ..clear()
        ..addAll(participants.map((p) => p.id));
    }
  }

  bool get _isDirect =>
      _recordingMode == OperatingCostRecordingMode.directAmount;
  bool get _isUsd => _currency == OperatingCostCurrency.usd;
  bool get _canRegisterInCashLedger =>
      !_kind.isRevenue ||
      _collectionStatus == OperatingCostCollectionStatus.paid;

  int? get _quantity => _isDirect
      ? operatingCostUnitScale4
      : ScaledDecimal.tryParseLocale(
          _qtyController.text,
          scale: ScaledDecimal.quantityScale,
          minValue: 1,
          maxValue: ScaledDecimal.maxQuantityScale4,
        );

  TextEditingController get _originalPriceController =>
      _isDirect ? _amountController : _unitPriceController;

  int? get _originalPrice => ScaledDecimal.tryParseLocale(
    _originalPriceController.text,
    scale: ScaledDecimal.priceScale,
    minValue: 1,
    maxValue: ScaledDecimal.maxPriceScale4,
  );

  int? get _exchangeRate => _isUsd
      ? ScaledDecimal.tryParseLocale(
          _exchangeRateController.text,
          scale: ScaledDecimal.priceScale,
          minValue: 1,
          maxValue: operatingCostMaxExchangeRateScale4,
        )
      : operatingCostUnitScale4;

  int? get _dieselDiscount =>
      _kind != OperatingCostKind.harvest ||
          _dieselController.text.trim().isEmpty
      ? 0
      : ScaledDecimal.tryParseLocale(
          _dieselController.text,
          scale: ScaledDecimal.centsScale,
          minValue: 0,
          maxValue: ScaledDecimal.maxCentsScale2,
        );

  _PreviewResult _buildPreview(List<OperatingParticipant> participants) {
    final qty = _quantity;
    final unitPrice = _originalPrice;
    final exchangeRate = _exchangeRate;
    if (qty == null || unitPrice == null || exchangeRate == null) {
      return const _PreviewResult.empty();
    }
    final dieselCents = _dieselDiscount;
    if (dieselCents == null) {
      return const _PreviewResult.error('Revisa el descuento de diésel.');
    }

    final OperatingCostPricing amounts;
    try {
      amounts = priceOperatingCost(
        kind: _kind,
        recordingMode: _recordingMode,
        currency: _currency,
        exchangeRateScale4: exchangeRate,
        quantityScale4: qty,
        originalUnitPriceScale4: unitPrice,
        dieselDeductionCents: dieselCents,
        unit: _unit,
      );
    } catch (error) {
      return _PreviewResult.error(mapDatabaseErrorMessage(error));
    }

    if (_selectedProducerIds.isEmpty) {
      return _PreviewResult.amountsOnly(
        grossCents: amounts.grossCents,
        amountCents: amounts.amountCents,
        hint: 'Selecciona al menos un productor para ver el prorrateo.',
      );
    }

    final participantById = <String, OperatingParticipant>{
      for (final p in participants) p.id: p,
    };
    final weights = <String, int>{};
    for (final id in _selectedProducerIds) {
      final p = participantById[id];
      if (p == null) {
        continue;
      }
      switch (_basis) {
        case OperatingAllocationBasis.direct:
        case OperatingAllocationBasis.equal:
          weights[id] = 1;
        case OperatingAllocationBasis.hectares:
          if (p.hectaresScale2 <= 0) {
            return _PreviewResult.error(
              '${p.name} no tiene hectáreas positivas para prorratear.',
            );
          }
          weights[id] = p.hectaresScale2;
        case OperatingAllocationBasis.weighted:
          final raw = ScaledDecimal.tryParseLocale(
            _weightControllerFor(id).text,
            scale: ScaledDecimal.quantityScale,
            minValue: 1,
            maxValue: ScaledDecimal.maxQuantityScale4,
          );
          if (raw == null) {
            return _PreviewResult.amountsOnly(
              grossCents: amounts.grossCents,
              amountCents: amounts.amountCents,
              hint: 'Completa pesos positivos para todos los productores.',
            );
          }
          weights[id] = raw;
      }
    }

    if (_basis == OperatingAllocationBasis.direct && weights.length != 1) {
      return _PreviewResult.error(
        'El reparto directo requiere un solo productor.',
      );
    }

    try {
      final shares = allocateOperatingCostCents(
        totalCents: amounts.amountCents,
        weightByProducerId: weights,
      );
      return _PreviewResult.ok(
        grossCents: amounts.grossCents,
        amountCents: amounts.amountCents,
        shares: [
          for (final entry in shares.entries)
            (name: participantById[entry.key]!.name, amountCents: entry.value),
        ],
      );
    } catch (error) {
      return _PreviewResult.error(mapDatabaseErrorMessage(error));
    }
  }

  Future<void> _save(List<OperatingParticipant> participants) async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final qty = _quantity;
    final unitPrice = _originalPrice;
    final exchangeRate = _exchangeRate;
    final dieselCents = _dieselDiscount;
    if (qty == null ||
        unitPrice == null ||
        exchangeRate == null ||
        dieselCents == null) {
      setState(
        () => _errorMessage =
            'Revisa la cantidad, el importe y el tipo de cambio.',
      );
      return;
    }

    if (_selectedProducerIds.isEmpty) {
      setState(() => _errorMessage = 'Selecciona al menos un productor.');
      return;
    }
    if (_basis == OperatingAllocationBasis.direct &&
        _selectedProducerIds.length != 1) {
      setState(
        () => _errorMessage =
            'Para reparto directo debes seleccionar exactamente un productor.',
      );
      return;
    }

    final customWeights = <String, int>{};
    if (_basis == OperatingAllocationBasis.weighted) {
      for (final id in _selectedProducerIds) {
        final w = ScaledDecimal.tryParseLocale(
          _weightControllerFor(id).text,
          scale: ScaledDecimal.quantityScale,
          minValue: 1,
          maxValue: ScaledDecimal.maxQuantityScale4,
        );
        if (w == null) {
          setState(
            () => _errorMessage = 'Ingresa un peso válido (> 0) para cada productor seleccionado.',
          );
          return;
        }
        customWeights[id] = w;
      }
    }

    final refText = _referenceController.text.trim();
    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final repo = ref.read(operatingCostsRepositoryProvider);
      final draft = OperatingCostDraft(
        campaignId: widget.campaignId,
        date: _dateController.text.trim(),
        kind: _kind,
        detail: _detailController.text.trim(),
        quantityScale4: qty,
        originalUnitPriceScale4: unitPrice,
        recordingMode: _recordingMode,
        unit: _unit,
        currency: _currency,
        exchangeRateScale4: exchangeRate,
        collectionStatus: _kind.isRevenue ? _collectionStatus : null,
        thirdPartyName: _kind.isRevenue ? _thirdPartyController.text : null,
        dieselDeductionCents: dieselCents,
        reference: refText.isEmpty ? null : refText,
        allocationBasis: _basis,
        producerIds: Set<String>.of(_selectedProducerIds),
        customWeights: customWeights,
      );
      Future<String> persist() => repo.save(
        draft,
        registerInCashLedger: _registerInCashLedger,
      );
      final scanReview = widget.scanReview;
      final notePrefill = widget.fieldNotePrefill;
      if (scanReview != null) {
        await scanReview.confirm(persist);
      } else if (notePrefill != null) {
        await notePrefill.confirm(persist);
      } else {
        await persist();
      }
      if (mounted) {
        triggerSuccessHaptic();
        _allowPop = true;
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMessage = mapDatabaseErrorMessage(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final participantsAsync = ref.watch(
      operatingParticipantsProvider(widget.campaignId),
    );
    final participants =
        participantsAsync.value ?? const <OperatingParticipant>[];
    _syncInitialSelection(participants);
    final preview = _buildPreview(participants);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final dirty = _isDirty && !_allowPop;
    return DirtyFormGuard(
      isDirty: dirty,
      isSaving: _isSaving,
      child: FormSheetScaffold(
      title: 'Nuevo costo operativo',
      headerAction:
          widget.scanReview != null && widget.scanReview!.pages.isNotEmpty
          ? TextButton.icon(
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () => showMemoryPhotoViewerDialog(
                context,
                pages: widget.scanReview!.pages,
                title: 'Comprobante escaneado',
              ),
              icon: const Icon(Icons.photo_library_outlined, size: 18),
              label: const Text('Ver foto'),
            )
          : null,
      formKey: _formKey,
      saveLabel: 'Guardar costo',
      isSaving: _isSaving,
      errorMessage: _errorMessage,
      onSave: () => _save(participants),
      onCancel: () => closeFormSheet(
        context,
        isDirty: dirty,
        isSaving: _isSaving,
      ),
      children: [
        if (widget.scanReview != null) ...[
          ScanReviewEvidence(review: widget.scanReview!),
          const SizedBox(height: 12),
        ],
        DropdownButtonFormField<OperatingCostKind>(
          initialValue: _kind,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Categoría'),
          items: OperatingCostKind.values
              .map(
                (kind) => DropdownMenuItem<OperatingCostKind>(
                  value: kind,
                  child: Text(
                    '${kind.label} (${kind.unit})',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(growable: false),
          onChanged: _isSaving
              ? null
              : (value) {
                  if (value != null) {
                    setState(() {
                      _kind = value;
                      _unit = OperatingCostUnit.fromCode(value.unit);
                      _registerInCashLedger = false;
                      if (!value.isRevenue) _collectionStatus = null;
                    });
                  }
                },
        ),
        const SizedBox(height: 12),
        FieldDateChips(
          controller: _dateController,
          label: 'Fecha (AAAA-MM-DD)',
          enabled: !_isSaving,
          validator: (value) {
            final text = value?.trim() ?? '';
            if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)) {
              return 'Usa el formato AAAA-MM-DD.';
            }
            final parsed = DateTime.tryParse(text);
            if (parsed == null ||
                parsed.toIso8601String().split('T').first != text) {
              return 'Ingresa una fecha válida.';
            }
            return null;
          },
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _detailController,
          enabled: !_isSaving,
          maxLength: 200,
          decoration: const InputDecoration(
            labelText: 'Detalle',
            hintText: 'Ej. Flete a silo, trilla lote norte...',
          ),
          validator: (value) {
            if (value == null || value.trim().isEmpty) {
              return 'Ingresa un detalle.';
            }
            return null;
          },
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: DropdownButtonFormField<OperatingCostRecordingMode>(
                initialValue: _recordingMode,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Forma de registro',
                ),
                items: [
                  for (final mode in OperatingCostRecordingMode.values)
                    DropdownMenuItem(
                      value: mode,
                      child: Text(mode.label, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: _isSaving
                    ? null
                    : (mode) {
                        if (mode != null) setState(() => _recordingMode = mode);
                      },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DropdownButtonFormField<OperatingCostCurrency>(
                initialValue: _currency,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Moneda'),
                items: [
                  for (final currency in OperatingCostCurrency.values)
                    DropdownMenuItem(
                      value: currency,
                      child: Text(currency.code),
                    ),
                ],
                onChanged: _isSaving
                    ? null
                    : (currency) {
                        if (currency != null) {
                          setState(() => _currency = currency);
                        }
                      },
              ),
            ),
          ],
        ),
        if (_isUsd) ...[
          const SizedBox(height: 12),
          FieldDecimalInput(
            controller: _exchangeRateController,
            enabled: !_isSaving,
            showDecimalKey: true,
            decoration: const InputDecoration(
              labelText: 'Tipo de cambio (Bs por USD)',
              hintText: '6,96',
            ),
            validator: (_) =>
                _exchangeRate == null ? 'Tipo de cambio inválido.' : null,
          ),
        ],
        const SizedBox(height: 12),
        if (!_isDirect) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: DropdownButtonFormField<OperatingCostUnit>(
                  key: ValueKey(_kind),
                  initialValue: _unit,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Unidad'),
                  items: [
                    for (final unit in OperatingCostUnit.values)
                      DropdownMenuItem(value: unit, child: Text(unit.code)),
                  ],
                  onChanged: _isSaving
                      ? null
                      : (unit) {
                          if (unit != null) setState(() => _unit = unit);
                        },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FieldDecimalInput(
                  controller: _qtyController,
                  enabled: !_isSaving,
                  showDecimalKey: true,
                  decoration: InputDecoration(
                    labelText: 'Cantidad (${_unit.code})',
                  ),
                  validator: (_) =>
                      _quantity == null ? 'Cantidad inválida.' : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        FieldDecimalInput(
          key: ValueKey(_recordingMode),
          controller: _originalPriceController,
          enabled: !_isSaving,
          showDecimalKey: true,
          decoration: InputDecoration(
            labelText:
                '${_isDirect ? 'Monto total' : 'Precio unit.'} (${_isUsd ? 'USD' : 'Bs'})',
            helperText: _isDirect ? 'Ej. 103745 o 103.745,00' : null,
          ),
          validator: (_) => _originalPrice == null ? 'Importe inválido.' : null,
        ),
        if (_kind.isRevenue) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<OperatingCostCollectionStatus>(
            initialValue: _collectionStatus,
            decoration: const InputDecoration(labelText: 'Estado de cobro'),
            items: [
              for (final status in OperatingCostCollectionStatus.values)
                DropdownMenuItem(value: status, child: Text(status.label)),
            ],
            onChanged: _isSaving
                ? null
                : (status) => setState(() {
                    _collectionStatus = status;
                    if (!_canRegisterInCashLedger) {
                      _registerInCashLedger = false;
                    }
                  }),
            validator: (value) =>
                value == null ? 'Indica si se cobró o quedó fiado.' : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _thirdPartyController,
            enabled: !_isSaving,
            maxLength: 120,
            decoration: InputDecoration(
              labelText:
                  _collectionStatus == OperatingCostCollectionStatus.onCredit
                  ? 'Nombre del tercero'
                  : 'Nombre del tercero (opcional)',
            ),
            validator: (value) =>
                _collectionStatus == OperatingCostCollectionStatus.onCredit &&
                    (value == null || value.trim().isEmpty)
                ? 'Ingresa el nombre del tercero.'
                : null,
          ),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Registrar también en Caja Común'),
          subtitle: Text(
            !_canRegisterInCashLedger
                ? 'Solo disponible para ventas cobradas.'
                : _kind.isRevenue
                ? 'Activa solo si el dinero ingresó a caja.'
                : 'Activa solo si el gasto ya se pagó desde caja.',
          ),
          value: _registerInCashLedger,
          onChanged: _isSaving || !_canRegisterInCashLedger
              ? null
              : (value) => setState(() => _registerInCashLedger = value),
        ),
        const SizedBox(height: 12),
        CollapsibleDetailsSection(
          initiallyExpanded:
              widget.scanReview != null ||
              _dieselController.text.trim().isNotEmpty ||
              _referenceController.text.trim().isNotEmpty ||
              _basis != OperatingAllocationBasis.hectares,
          children: [
            if (_kind == OperatingCostKind.harvest) ...[
              FieldDecimalInput(
                controller: _dieselController,
                enabled: !_isSaving,
                showDecimalKey: true,
                decoration: const InputDecoration(
                  labelText: 'Descuento de diésel (Bs, opcional)',
                ),
                validator: (value) {
                  final text = value?.trim() ?? '';
                  if (text.isEmpty) {
                    return null;
                  }
                  final parsed = ScaledDecimal.tryParseLocale(
                    text,
                    scale: ScaledDecimal.centsScale,
                    minValue: 0,
                    maxValue: ScaledDecimal.maxCentsScale2,
                  );
                  return parsed == null ? 'Monto inválido.' : null;
                },
              ),
              const SizedBox(height: 12),
            ],
            TextFormField(
              controller: _referenceController,
              enabled: !_isSaving,
              maxLength: 120,
              decoration: const InputDecoration(
                labelText: 'Comprobante / Referencia (opcional)',
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<OperatingAllocationBasis>(
              initialValue: _basis,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Base de reparto'),
              items: OperatingAllocationBasis.values
                  .map(
                    (basis) => DropdownMenuItem<OperatingAllocationBasis>(
                      value: basis,
                      child: Text(basis.label, overflow: TextOverflow.ellipsis),
                    ),
                  )
                  .toList(growable: false),
              onChanged: _isSaving
                  ? null
                  : (value) {
                      if (value == null) {
                        return;
                      }
                      setState(() {
                        _basis = value;
                        if (value == OperatingAllocationBasis.direct &&
                            _selectedProducerIds.length > 1) {
                          final first = _selectedProducerIds.first;
                          _selectedProducerIds
                            ..clear()
                            ..add(first);
                        } else if (value != OperatingAllocationBasis.direct &&
                            _selectedProducerIds.isEmpty) {
                          _selectedProducerIds.addAll(
                            participants.map((p) => p.id),
                          );
                        }
                      });
                    },
            ),
            const SizedBox(height: 12),
            Text(
              'Productores incluidos',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            if (participantsAsync.isLoading && participants.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(),
              )
            else if (participants.isEmpty)
              Text(
                'No hay productores con lotes en esta campaña.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.error,
                ),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final p in participants)
                    FilterChip(
                      label: Text(
                        '${p.name} (${ScaledDecimal.formatHectares(p.hectaresScale2)} ha)',
                        overflow: TextOverflow.ellipsis,
                      ),
                      selected: _selectedProducerIds.contains(p.id),
                      onSelected: _isSaving
                          ? null
                          : (selected) {
                              setState(() {
                                if (_basis == OperatingAllocationBasis.direct) {
                                  _selectedProducerIds
                                    ..clear()
                                    ..add(p.id);
                                } else if (selected) {
                                  _selectedProducerIds.add(p.id);
                                } else {
                                  _selectedProducerIds.remove(p.id);
                                }
                              });
                            },
                    ),
                ],
              ),
            if (_basis == OperatingAllocationBasis.weighted &&
                _selectedProducerIds.isNotEmpty) ...[
              const SizedBox(height: 12),
              for (final p in participants)
                if (_selectedProducerIds.contains(p.id))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: FieldDecimalInput(
                      controller: _weightControllerFor(p.id),
                      enabled: !_isSaving,
                      showDecimalKey: true,
                      decoration: InputDecoration(
                        labelText: 'Peso manual · ${p.name}',
                      ),
                    ),
                  ),
            ],
          ],
        ),
        if (preview.hasContent) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: preview.error != null
                  ? colorScheme.errorContainer
                  : colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Vista previa del prorrateo',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: preview.error != null
                        ? colorScheme.onErrorContainer
                        : colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 6),
                if (preview.error != null)
                  Text(
                    preview.error!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onErrorContainer,
                    ),
                  )
                else ...[
                  Text(
                    'Bruto: Bs ${ScaledDecimal.format(preview.grossCents!, scale: 2)} · '
                    'Total ${_kind.isRevenue ? 'ingreso' : 'costo'}: Bs ${ScaledDecimal.format(preview.amountCents!, scale: 2)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (preview.hint != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      preview.hint!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  for (final share in preview.shares)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              share.name,
                              style: theme.textTheme.bodySmall,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            'Bs ${ScaledDecimal.format(share.amountCents, scale: 2)}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
        if (preview.amountCents != null && preview.amountCents! > 0) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              'Total neto: Bs ${ScaledDecimal.format(preview.amountCents!, scale: 2)}'
              '${(_dieselDiscount ?? 0) > 0 ? ' (diésel: -Bs ${ScaledDecimal.format(_dieselDiscount!, scale: 2)})' : ''}',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: colorScheme.onPrimaryContainer,
              ),
            ),
          ),
        ],
      ],
      ),
    );
  }

  static String _todayIso() {
    final now = DateTime.now();
    final month = now.month.toString().padLeft(2, '0');
    final day = now.day.toString().padLeft(2, '0');
    return '${now.year}-$month-$day';
  }
}

class _PreviewResult {
  const _PreviewResult.empty()
    : grossCents = null,
      amountCents = null,
      shares = const [],
      hint = null,
      error = null;

  const _PreviewResult.error(String message)
    : grossCents = null,
      amountCents = null,
      shares = const [],
      hint = null,
      error = message;

  const _PreviewResult.amountsOnly({
    required this.grossCents,
    required this.amountCents,
    required this.hint,
  }) : shares = const [],
       error = null;

  const _PreviewResult.ok({
    required this.grossCents,
    required this.amountCents,
    required this.shares,
  }) : hint = null,
       error = null;

  final int? grossCents;
  final int? amountCents;
  final List<({String name, int amountCents})> shares;
  final String? hint;
  final String? error;

  bool get hasContent =>
      error != null || grossCents != null || shares.isNotEmpty;
}
