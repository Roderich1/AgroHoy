import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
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
import '../domain/cash_ledger.dart';
import 'cash_ledger_providers.dart';

/// Opens the modal bottom sheet to record a common cash movement.
Future<bool?> showCashMovementFormSheet(
  BuildContext context, {
  required String campaignId,
  QueuedScanReview? scanReview,
  FieldNotePrefill? fieldNotePrefill,
  CashCategory? initialCategory,
  String? initialPartnerId,
  int? initialWithheldCents,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => CashMovementFormSheet(
      campaignId: campaignId,
      scanReview: scanReview,
      fieldNotePrefill: fieldNotePrefill,
      initialCategory: initialCategory,
      initialPartnerId: initialPartnerId,
      initialWithheldCents: initialWithheldCents,
    ),
  );
}

/// Opens the modal bottom sheet to record an observed balance verification.
Future<bool?> showCashVerificationSheet(
  BuildContext context, {
  required String campaignId,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _CashVerificationSheet(campaignId: campaignId),
  );
}

/// Opens the modal bottom sheet to record a bilateral partner compensation.
Future<bool?> showPartnerCompensationSheet(
  BuildContext context, {
  required String campaignId,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _PartnerCompensationSheet(campaignId: campaignId),
  );
}

/// Form sheet for recording an actual movement in the common cash ledger.
class CashMovementFormSheet extends ConsumerStatefulWidget {
  const CashMovementFormSheet({
    super.key,
    required this.campaignId,
    this.scanReview,
    this.fieldNotePrefill,
    this.initialCategory,
    this.initialPartnerId,
    this.initialWithheldCents,
  });

  final String campaignId;
  final QueuedScanReview? scanReview;
  final FieldNotePrefill? fieldNotePrefill;
  final CashCategory? initialCategory;
  final String? initialPartnerId;
  final int? initialWithheldCents;

  @override
  ConsumerState<CashMovementFormSheet> createState() =>
      _CashMovementFormSheetState();
}

class _CashMovementFormSheetState extends ConsumerState<CashMovementFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _dateController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _grossController;
  late final TextEditingController _withheldController;

  CashCategory _category = CashCategory.industryPayment;
  String? _partnerId;
  String? _originCampaignId;
  bool _isSaving = false;
  bool _allowPop = false;
  String? _errorMessage;

  late final String _initialDate;
  late final String _initialDescription;
  late final String _initialGross;
  late final String _initialWithheld;
  late final CashCategory _initialCategory;
  bool _lastKnownDirty = false;

  bool get _isDirty =>
      _dateController.text != _initialDate ||
      _descriptionController.text != _initialDescription ||
      _grossController.text != _initialGross ||
      _withheldController.text != _initialWithheld ||
      _category != _initialCategory ||
      _partnerId != _initialPartnerId;

  String? _initialPartnerId;

  void _syncDirtyState() {
    final current = _isDirty;
    if (current != _lastKnownDirty) {
      _lastKnownDirty = current;
    }
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void initState() {
    super.initState();
    _dateController = TextEditingController(text: _todayIso());
    _descriptionController = TextEditingController();
    _grossController = TextEditingController();
    _withheldController = TextEditingController();

    if (widget.initialCategory != null) {
      // Legacy `ANTICIPO_SOCIO` is excluded from dropdown items; map it to
      // the active partner withdrawal/advance category so selection is valid.
      _category = widget.initialCategory == CashCategory.partnerAdvance
          ? CashCategory.partnerWithdrawalAdvance
          : widget.initialCategory!;
    }
    final requestedPartnerId = widget.initialPartnerId?.trim();
    if (requestedPartnerId != null && requestedPartnerId.isNotEmpty) {
      _partnerId = requestedPartnerId;
    }
    final initialWithheld = widget.initialWithheldCents;
    if (initialWithheld != null && initialWithheld > 0) {
      _withheldController.text = ScaledDecimal.format(
        initialWithheld,
        scale: ScaledDecimal.centsScale,
      );
    }
    final extraction = widget.scanReview?.extraction;
    if (extraction != null) {
      _prefillFromScan(extraction.header, extraction.lines);
    }
    final notePrefill = widget.fieldNotePrefill;
    if (notePrefill != null) {
      if (widget.initialCategory == null) {
        _category = _inferCategoryForNotePrefill(
          notePrefill.note,
          hasPartner: _partnerId != null,
        );
      }
      _dateController.text = notePrefill.date;
      _descriptionController.text = notePrefill.note.length > 240
          ? notePrefill.note.substring(0, 240)
          : notePrefill.note;
      final amount = notePrefill.estimatedAmountCents;
      if (amount != null) {
        _grossController.text = ScaledDecimal.format(
          amount,
          scale: ScaledDecimal.centsScale,
        );
      }
    }
    _initialDate = _dateController.text;
    _initialDescription = _descriptionController.text;
    _initialGross = _grossController.text;
    _initialWithheld = _withheldController.text;
    _initialCategory = _category;
    _initialPartnerId = _partnerId;
    for (final c in [
      _dateController,
      _descriptionController,
      _grossController,
      _withheldController,
    ]) {
      c.addListener(_syncDirtyState);
    }
  }

  CashCategory _inferCategoryForNotePrefill(
    String note, {
    required bool hasPartner,
  }) {
    final normalized = note.toLowerCase();
    if (hasPartner) {
      if (normalized.contains('aporte') ||
          normalized.contains('deposito') ||
          normalized.contains('depósito')) {
        return CashCategory.partnerContribution;
      }
      if (normalized.contains('liquidacion') ||
          normalized.contains('liquidación') ||
          normalized.contains('pago final')) {
        return CashCategory.partnerRepayment;
      }
      if (normalized.contains('anticipo') ||
          normalized.contains('adelanto') ||
          normalized.contains('retiro')) {
        return CashCategory.partnerWithdrawalAdvance;
      }
      return CashCategory.partnerWithdrawalAdvance;
    }
    if (normalized.contains('prestamo') || normalized.contains('préstamo')) {
      return CashCategory.thirdPartyLoan;
    }
    if (normalized.contains('industria') || normalized.contains('venta')) {
      return CashCategory.industryPayment;
    }
    return CashCategory.agriculturalExpense;
  }

  void _prefillFromScan(
    Map<String, String?> header,
    List<Map<String, String?>> lines,
  ) {
    _category = CashCategory.agriculturalExpense;
    final date = header['date']?.trim() ?? '';
    if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date)) {
      final parsed = DateTime.tryParse(date);
      if (parsed != null && parsed.toIso8601String().split('T').first == date) {
        _dateController.text = date;
      }
    }
    final descriptionParts = <String>[
      for (final part in [
        header['supplier'],
        if (lines.isNotEmpty) lines.first['label'],
        header['notes'],
      ])
        if (part != null && part.trim().isNotEmpty) part.trim(),
    ];
    if (descriptionParts.isNotEmpty) {
      final joined = descriptionParts.join(' · ');
      _descriptionController.text = joined.length > 240
          ? joined.substring(0, 240)
          : joined;
    }

    final totalCents = ScaledDecimal.tryParse(
      header['total'] ?? '',
      scale: ScaledDecimal.centsScale,
      minValue: 1,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    if (totalCents == null) return;
    final currency = header['currency'];
    if (currency == null || currency == 'BOB') {
      _grossController.text = ScaledDecimal.format(
        totalCents,
        scale: ScaledDecimal.centsScale,
      );
    } else if (currency == 'USD') {
      final rate = ScaledDecimal.tryParse(
        header['exchangeRate'] ?? '',
        scale: ScaledDecimal.priceScale,
        minValue: 1,
        maxValue: ScaledDecimal.maxPriceScale4,
      );
      if (rate != null) {
        try {
          final bobCents = ScaledDecimal.rescaleBigInt(
            BigInt.from(totalCents) * BigInt.from(rate),
            fromScale: ScaledDecimal.centsScale + ScaledDecimal.priceScale,
            toScale: ScaledDecimal.centsScale,
            maxValue: ScaledDecimal.maxCentsScale2,
          );
          _grossController.text = ScaledDecimal.format(
            bobCents,
            scale: ScaledDecimal.centsScale,
          );
        } on ArgumentError {
          // Leave blank for manual entry if outside range.
        }
      }
    }
  }

  @override
  void dispose() {
    _dateController.dispose();
    _descriptionController.dispose();
    _grossController.dispose();
    _withheldController.dispose();
    super.dispose();
  }

  void _estimateRcIva() {
    final gross = ScaledDecimal.tryParseLocale(
      _grossController.text,
      scale: ScaledDecimal.centsScale,
      minValue: 1,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    if (gross == null) {
      setState(
        () => _errorMessage = 'Ingresa primero el monto bruto del interés para estimar el 13% RC-IVA.',
      );
      return;
    }
    final estimated = estimateInterestWithholdingCents(gross);
    setState(() {
      _errorMessage = null;
      _withheldController.text = ScaledDecimal.format(estimated, scale: 2);
    });
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final grossCents = ScaledDecimal.tryParseLocale(
      _grossController.text,
      scale: ScaledDecimal.centsScale,
      minValue: 1,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    if (grossCents == null) {
      setState(() => _errorMessage = 'Ingresa un monto bruto válido.');
      return;
    }

    var withheldCents = 0;
    if (_category == CashCategory.bankInterest &&
        _withheldController.text.trim().isNotEmpty) {
      final parsed = ScaledDecimal.tryParseLocale(
        _withheldController.text,
        scale: ScaledDecimal.centsScale,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      if (parsed == null) {
        setState(() => _errorMessage = 'Retención inválida.');
        return;
      }
      withheldCents = parsed;
    }

    if (_category.requiresPartner && _partnerId == null) {
      setState(() => _errorMessage = 'Selecciona un socio.');
      return;
    }
    if (_category == CashCategory.carryForward && _originCampaignId == null) {
      setState(
        () => _errorMessage = 'Selecciona la campaña cerrada de origen.',
      );
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });
    try {
      final repo = ref.read(cashLedgerRepositoryProvider);
      Future<String> persist() => repo.recordMovement(
        campaignId: widget.campaignId,
        category: _category,
        date: _dateController.text.trim(),
        description: _descriptionController.text.trim(),
        grossCents: grossCents,
        withheldCents: withheldCents,
        partnerId: _category.requiresPartner ? _partnerId : null,
        originCampaignId: _category == CashCategory.carryForward
            ? _originCampaignId
            : null,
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
    final partnersAsync = _category.requiresPartner
        ? ref.watch(cashPartnersProvider(widget.campaignId))
        : null;
    final originsAsync = _category == CashCategory.carryForward
        ? ref.watch(cashCarryOriginsProvider(widget.campaignId))
        : null;

    final partners = partnersAsync?.value ?? const <Productor>[];
    final origins = originsAsync?.value ?? const <Campana>[];

    if (_category.requiresPartner &&
        partners.isNotEmpty &&
        (_partnerId == null || !partners.any((p) => p.id == _partnerId))) {
      _partnerId = partners.first.id;
    }
    if (_category == CashCategory.carryForward &&
        _originCampaignId == null &&
        origins.isNotEmpty) {
      _originCampaignId = origins.first.id;
    }

    final dirty = _isDirty && !_allowPop;
    return DirtyFormGuard(
      isDirty: dirty,
      isSaving: _isSaving,
      child: FormSheetScaffold(
      title: 'Nuevo movimiento de caja',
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
      saveLabel: 'Guardar movimiento',
      isSaving: _isSaving,
      errorMessage: _errorMessage,
      onSave: _save,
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
        DropdownButtonFormField<CashCategory>(
          initialValue: _category,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Categoría'),
          items: CashCategory.values
              .where((category) => !category.isLegacy)
              .map(
                (category) => DropdownMenuItem<CashCategory>(
                  value: category,
                  child: Text(
                    category.isOpening
                        ? '${category.label} (apertura)'
                        : '${category.label}${category.isOutflow ? ' (egreso)' : ' (ingreso)'}',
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
                      _category = value;
                      if (!value.requiresPartner) _partnerId = null;
                      if (value != CashCategory.carryForward) {
                        _originCampaignId = null;
                      }
                      if (value != CashCategory.bankInterest) {
                        _withheldController.clear();
                      }
                    });
                  }
                },
        ),
        if (_category == CashCategory.openingBalance) ...[
          const SizedBox(height: 8),
          const Text(
            'Registra el dinero que ya existe en caja o cuenta, una vez por campaña. '
            'No requiere una campaña anterior.',
          ),
        ],
        if (_category == CashCategory.partnerContribution) ...[
          const SizedBox(height: 8),
          const Text(
            'El dinero entra a caja y aumenta el saldo a favor del socio.',
          ),
        ],
        if (_category == CashCategory.partnerWithdrawalAdvance ||
            _category == CashCategory.partnerRepayment) ...[
          const SizedBox(height: 8),
          const Text(
            'El dinero sale de caja y reduce el saldo a favor del socio.',
          ),
        ],
        const SizedBox(height: 12),
        FieldDateChips(
          controller: _dateController,
          label: 'Fecha (AAAA-MM-DD)',
          enabled: !_isSaving,
          validator: _validateIsoDate,
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _descriptionController,
          enabled: !_isSaving,
          maxLength: 240,
          decoration: const InputDecoration(
            labelText: 'Concepto / descripción',
            hintText: 'Ej. Transferencia industria, interés cuenta...',
          ),
          validator: (value) => value == null || value.trim().isEmpty
              ? 'Ingresa una descripción.'
              : null,
        ),
        const SizedBox(height: 12),
        FieldDecimalInput(
          controller: _grossController,
          enabled: !_isSaving,
          showDecimalKey: true,
          decoration: const InputDecoration(labelText: 'Monto bruto (Bs)'),
          validator: (value) {
            final parsed = ScaledDecimal.tryParseLocale(
              value ?? '',
              scale: ScaledDecimal.centsScale,
              minValue: 1,
              maxValue: ScaledDecimal.maxCentsScale2,
            );
            return parsed == null ? 'Ingresa un monto mayor que 0.' : null;
          },
        ),
        if (_category == CashCategory.bankInterest) ...[
          const SizedBox(height: 12),
          CollapsibleDetailsSection(
            key: ValueKey<String>(
              'cash-details-${_initialWithheld.trim().isNotEmpty}',
            ),
            initiallyExpanded: _initialWithheld.trim().isNotEmpty,
            children: [
              FieldDecimalInput(
                controller: _withheldController,
                enabled: !_isSaving,
                showDecimalKey: true,
                decoration: const InputDecoration(
                  labelText: 'Retención RC-IVA (Bs, opcional)',
                ),
                validator: (value) {
                  final text = value?.trim() ?? '';
                  if (text.isEmpty) return null;
                  final parsed = ScaledDecimal.tryParseLocale(
                    text,
                    scale: ScaledDecimal.centsScale,
                    minValue: 0,
                    maxValue: ScaledDecimal.maxCentsScale2,
                  );
                  return parsed == null ? 'Retención inválida.' : null;
                },
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: _isSaving ? null : _estimateRcIva,
                  icon: const Icon(Icons.percent, size: 18),
                  label: const Text('Estimar 13% RC-IVA'),
                ),
              ),
            ],
          ),
        ],
        if (_category.requiresPartner) ...[
          const SizedBox(height: 12),
          if (partnersAsync!.isLoading && partners.isEmpty)
            const LinearProgressIndicator()
          else if (partners.isEmpty)
            const Text('No hay socios con lotes en esta campaña.')
          else
            DropdownButtonFormField<String>(
              key: ValueKey<String?>('cash-partner-$_partnerId'),
              initialValue: _partnerId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Socio'),
              items: partners
                  .map(
                    (p) => DropdownMenuItem<String>(
                      value: p.id,
                      child: Text(p.nombre, overflow: TextOverflow.ellipsis),
                    ),
                  )
                  .toList(growable: false),
              onChanged: _isSaving
                  ? null
                  : (value) => setState(() => _partnerId = value),
            ),
        ],
        if (_category == CashCategory.carryForward) ...[
          const SizedBox(height: 12),
          if (originsAsync!.isLoading && origins.isEmpty)
            const LinearProgressIndicator()
          else if (origins.isEmpty)
            const Text(
              'No hay campañas cerradas anteriores disponibles para arrastre.',
            )
          else
            DropdownButtonFormField<String>(
              key: ValueKey<String?>('cash-origin-$_originCampaignId'),
              initialValue: _originCampaignId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Campaña cerrada de origen',
              ),
              items: origins
                  .map(
                    (c) => DropdownMenuItem<String>(
                      value: c.id,
                      child: Text(c.nombre, overflow: TextOverflow.ellipsis),
                    ),
                  )
                  .toList(growable: false),
              onChanged: _isSaving
                  ? null
                  : (value) => setState(() => _originCampaignId = value),
            ),
        ],
        if (_category == CashCategory.bankInterest) ...[
          Builder(
            builder: (context) {
              final grossCents = ScaledDecimal.tryParseLocale(
                _grossController.text,
                scale: ScaledDecimal.centsScale,
                minValue: 1,
                maxValue: ScaledDecimal.maxCentsScale2,
              );
              final withheldCents =
                  _withheldController.text.trim().isEmpty
                  ? 0
                  : ScaledDecimal.tryParseLocale(
                      _withheldController.text,
                      scale: ScaledDecimal.centsScale,
                      minValue: 0,
                      maxValue: ScaledDecimal.maxCentsScale2,
                    );
              if (grossCents == null ||
                  withheldCents == null ||
                  withheldCents <= 0 ||
                  withheldCents >= grossCents) {
                return const SizedBox.shrink();
              }
              final netCents = ScaledDecimal.safeSubtract(
                grossCents,
                withheldCents,
              );
              final theme = Theme.of(context);
              final colorScheme = theme.colorScheme;
              return Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'Bruto: Bs ${ScaledDecimal.format(grossCents, scale: 2)} · '
                    'Retención: -Bs ${ScaledDecimal.format(withheldCents, scale: 2)} · '
                    'Neto caja: Bs ${ScaledDecimal.format(netCents, scale: 2)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ],
      ),
    );
  }
}

class _CashVerificationSheet extends ConsumerStatefulWidget {
  const _CashVerificationSheet({required this.campaignId});

  final String campaignId;

  @override
  ConsumerState<_CashVerificationSheet> createState() =>
      _CashVerificationSheetState();
}

class _CashVerificationSheetState
    extends ConsumerState<_CashVerificationSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _dateController;
  late final TextEditingController _observedController;
  late final TextEditingController _referenceController;
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _dateController = TextEditingController(text: _todayIso());
    _observedController = TextEditingController();
    _referenceController = TextEditingController();
  }

  @override
  void dispose() {
    _dateController.dispose();
    _observedController.dispose();
    _referenceController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final observedCents = ScaledDecimal.tryParseLocale(
      _observedController.text,
      scale: ScaledDecimal.centsScale,
      minValue: -ScaledDecimal.maxCentsScale2,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    if (observedCents == null) {
      setState(() => _errorMessage = 'Ingresa un saldo observado válido.');
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });
    try {
      await ref
          .read(cashLedgerRepositoryProvider)
          .recordVerification(
            campaignId: widget.campaignId,
            date: _dateController.text.trim(),
            observedCents: observedCents,
            reference: _referenceController.text.trim(),
          );
      if (mounted) {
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
    return FormSheetScaffold(
      title: 'Verificar saldo real',
      formKey: _formKey,
      saveLabel: 'Registrar verificación',
      isSaving: _isSaving,
      errorMessage: _errorMessage,
      onSave: _save,
      children: [
        TextFormField(
          controller: _dateController,
          enabled: !_isSaving,
          decoration: const InputDecoration(
            labelText: 'Fecha de corte (AAAA-MM-DD)',
          ),
          validator: _validateIsoDate,
        ),
        const SizedBox(height: 12),
        FieldDecimalInput(
          controller: _observedController,
          enabled: !_isSaving,
          showDecimalKey: true,
          decoration: const InputDecoration(
            labelText: 'Saldo real observado (Bs)',
          ),
          validator: (value) {
            final parsed = ScaledDecimal.tryParseLocale(
              value ?? '',
              scale: ScaledDecimal.centsScale,
              minValue: -ScaledDecimal.maxCentsScale2,
              maxValue: ScaledDecimal.maxCentsScale2,
            );
            return parsed == null ? 'Monto inválido.' : null;
          },
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _referenceController,
          enabled: !_isSaving,
          maxLength: 240,
          decoration: const InputDecoration(
            labelText: 'Referencia / extracto',
            hintText: 'Ej. Extracto BNB junio / arqueo físico',
          ),
          validator: (value) => value == null || value.trim().isEmpty
              ? 'Indica una referencia.'
              : null,
        ),
      ],
    );
  }
}

class _PartnerCompensationSheet extends ConsumerStatefulWidget {
  const _PartnerCompensationSheet({required this.campaignId});

  final String campaignId;

  @override
  ConsumerState<_PartnerCompensationSheet> createState() =>
      _PartnerCompensationSheetState();
}

class _PartnerCompensationSheetState
    extends ConsumerState<_PartnerCompensationSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _dateController;
  late final TextEditingController _amountController;
  late final TextEditingController _descriptionController;
  String? _fromProducerId;
  String? _toProducerId;
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _dateController = TextEditingController(text: _todayIso());
    _amountController = TextEditingController();
    _descriptionController = TextEditingController();
  }

  @override
  void dispose() {
    _dateController.dispose();
    _amountController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_fromProducerId == null || _toProducerId == null) {
      setState(() => _errorMessage = 'Selecciona ambos socios.');
      return;
    }
    if (_fromProducerId == _toProducerId) {
      setState(() => _errorMessage = 'Selecciona dos socios distintos.');
      return;
    }
    final amountCents = ScaledDecimal.tryParseLocale(
      _amountController.text,
      scale: ScaledDecimal.centsScale,
      minValue: 1,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    if (amountCents == null) {
      setState(() => _errorMessage = 'Ingresa un monto válido.');
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });
    try {
      await ref
          .read(cashLedgerRepositoryProvider)
          .recordCompensation(
            campaignId: widget.campaignId,
            date: _dateController.text.trim(),
            fromProducerId: _fromProducerId!,
            toProducerId: _toProducerId!,
            amountCents: amountCents,
            description: _descriptionController.text.trim(),
          );
      if (mounted) {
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
    final partnersAsync = ref.watch(cashPartnersProvider(widget.campaignId));
    final partners = partnersAsync.value ?? const <Productor>[];
    if (_fromProducerId == null && partners.isNotEmpty) {
      _fromProducerId = partners.first.id;
    }
    if (_toProducerId == null && partners.length > 1) {
      _toProducerId = partners[1].id;
    }

    return FormSheetScaffold(
      title: 'Compensar entre socios',
      formKey: _formKey,
      saveLabel: 'Registrar compensación',
      isSaving: _isSaving,
      errorMessage: _errorMessage,
      onSave: _save,
      children: [
        TextFormField(
          controller: _dateController,
          enabled: !_isSaving,
          decoration: const InputDecoration(labelText: 'Fecha (AAAA-MM-DD)'),
          validator: _validateIsoDate,
        ),
        const SizedBox(height: 12),
        if (partners.length < 2)
          const Text(
            'Se necesitan al menos dos socios con lotes en la campaña.',
          )
        else ...[
          DropdownButtonFormField<String>(
            key: ValueKey<String?>('comp-from-$_fromProducerId'),
            initialValue: _fromProducerId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Socio que cede'),
            items: partners
                .map(
                  (p) => DropdownMenuItem<String>(
                    value: p.id,
                    child: Text(p.nombre, overflow: TextOverflow.ellipsis),
                  ),
                )
                .toList(growable: false),
            onChanged: _isSaving
                ? null
                : (value) => setState(() => _fromProducerId = value),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: ValueKey<String?>('comp-to-$_toProducerId'),
            initialValue: _toProducerId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Socio que recibe'),
            items: partners
                .map(
                  (p) => DropdownMenuItem<String>(
                    value: p.id,
                    child: Text(p.nombre, overflow: TextOverflow.ellipsis),
                  ),
                )
                .toList(growable: false),
            onChanged: _isSaving
                ? null
                : (value) => setState(() => _toProducerId = value),
          ),
        ],
        const SizedBox(height: 12),
        FieldDecimalInput(
          controller: _amountController,
          enabled: !_isSaving,
          showDecimalKey: true,
          decoration: const InputDecoration(
            labelText: 'Monto a compensar (Bs)',
          ),
          validator: (value) {
            final parsed = ScaledDecimal.tryParseLocale(
              value ?? '',
              scale: ScaledDecimal.centsScale,
              minValue: 1,
              maxValue: ScaledDecimal.maxCentsScale2,
            );
            return parsed == null ? 'Ingresa un monto mayor que 0.' : null;
          },
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _descriptionController,
          enabled: !_isSaving,
          maxLength: 240,
          decoration: const InputDecoration(
            labelText: 'Concepto',
            hintText: 'Ej. Ajuste de saldos entre socios',
          ),
          validator: (value) => value == null || value.trim().isEmpty
              ? 'Indica el concepto.'
              : null,
        ),
      ],
    );
  }
}

String? _validateIsoDate(String? value) {
  final text = value?.trim() ?? '';
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)) {
    return 'Usa el formato AAAA-MM-DD.';
  }
  final parsed = DateTime.tryParse(text);
  if (parsed == null || parsed.toIso8601String().split('T').first != text) {
    return 'Ingresa una fecha válida.';
  }
  return null;
}

String _todayIso() {
  final now = DateTime.now();
  final month = now.month.toString().padLeft(2, '0');
  final day = now.day.toString().padLeft(2, '0');
  return '${now.year}-$month-$day';
}
