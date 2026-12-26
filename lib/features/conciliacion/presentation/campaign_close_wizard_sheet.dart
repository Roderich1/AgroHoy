import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/dirty_form_guard.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../../core/widgets/status_badge.dart';
import '../../campanas/domain/campana_models.dart';
import '../../compras/domain/purchase_draft.dart';
import '../data/campaign_close_service.dart';

part 'campaign_close_summary.dart';
part 'campaign_close_wizard_parts.dart';

final campaignCloseServiceProvider = Provider<CampaignCloseService>((ref) {
  return CampaignCloseService(ref.watch(appDatabaseProvider));
});

/// Opens the step-by-step modal wizard to close [campaignId] and carry over
/// ending balances and `CAMPANA_FUTURA` purchases to the next campaign.
Future<CampaignCloseResult?> showCampaignCloseWizard(
  BuildContext context, {
  required String campaignId,
}) {
  return showModalBottomSheet<CampaignCloseResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => CampaignCloseWizardSheet(campaignId: campaignId),
  );
}

class CampaignCloseWizardSheet extends ConsumerStatefulWidget {
  const CampaignCloseWizardSheet({super.key, required this.campaignId});

  final String campaignId;

  @override
  ConsumerState<CampaignCloseWizardSheet> createState() =>
      _CampaignCloseWizardSheetState();
}

class _CampaignCloseWizardSheetState
    extends ConsumerState<CampaignCloseWizardSheet> {
  int _stepIndex = 0;
  bool _isLoading = true;
  bool _isSubmitting = false;
  String? _loadError;
  String? _stepError;
  CampaignClosePreview? _preview;

  late final TextEditingController _closeDateController;
  final _nextCampaignFormKey = GlobalKey<FormState>();
  final _nextNameController = TextEditingController();
  final _nextStartDateController = TextEditingController();
  final _nextEndDateController = TextEditingController();

  bool _createNewNextCampaign = true;
  bool _carryCash = false;
  bool _carryPartners = false;
  void _setCarryCash(bool value) => setState(() => _carryCash = value);
  void _setCarryPartners(bool value) => setState(() => _carryPartners = value);
  String? _selectedNextCampaignId;

  final Map<String, Map<String, TextEditingController>> _shortageControllers =
      <String, Map<String, TextEditingController>>{};
  final Map<String, List<_SurplusRowControllers>> _surplusRows =
      <String, List<_SurplusRowControllers>>{};
  final Set<String> _confirmedProductIds = <String>{};

  bool _allowPop = false;
  bool _deviationsEdited = false;
  late String _initialCloseDate;
  String _initialNextStartDate = '';
  String? _initialSelectedNextCampaignId;

  bool get _isDirty =>
      _stepIndex > 0 ||
      _deviationsEdited ||
      _confirmedProductIds.isNotEmpty ||
      _carryCash ||
      _carryPartners ||
      _closeDateController.text != _initialCloseDate ||
      _nextNameController.text.isNotEmpty ||
      _nextEndDateController.text.isNotEmpty ||
      _nextStartDateController.text != _initialNextStartDate ||
      _selectedNextCampaignId != _initialSelectedNextCampaignId;

  @override
  void initState() {
    super.initState();
    _initialCloseDate = _formatIsoDate(DateTime.now());
    _closeDateController = TextEditingController(text: _initialCloseDate);
    _nextNameController.addListener(_onWizardFieldChanged);
    _nextStartDateController.addListener(_onWizardFieldChanged);
    _nextEndDateController.addListener(_onWizardFieldChanged);
    _loadPreview();
  }

  void _onWizardFieldChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _nextNameController.removeListener(_onWizardFieldChanged);
    _nextStartDateController.removeListener(_onWizardFieldChanged);
    _nextEndDateController.removeListener(_onWizardFieldChanged);
    _closeDateController.dispose();
    _nextNameController.dispose();
    _nextStartDateController.dispose();
    _nextEndDateController.dispose();
    for (final lotMap in _shortageControllers.values) {
      for (final controller in lotMap.values) {
        controller.dispose();
      }
    }
    for (final rows in _surplusRows.values) {
      for (final row in rows) {
        row.dispose();
      }
    }
    super.dispose();
  }

  static String _formatIsoDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Future<void> _loadPreview() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
    });
    try {
      final service = ref.read(campaignCloseServiceProvider);
      final preview = await service.loadClosePreview(widget.campaignId);
      if (!mounted) {
        return;
      }
      _initializeControllersFromPreview(preview);
      setState(() {
        _preview = preview;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isLoading = false;
        _loadError = _mapCloseError(error);
      });
    }
  }

  void _initializeControllersFromPreview(CampaignClosePreview preview) {
    final todayIso = _formatIsoDate(DateTime.now());
    final initialCloseDate =
        todayIso.compareTo(preview.campaign.fechaInicio) < 0
        ? preview.campaign.fechaInicio
        : todayIso;
    _closeDateController.text = initialCloseDate;
    _nextStartDateController.text = initialCloseDate;
    _initialCloseDate = initialCloseDate;
    _initialNextStartDate = initialCloseDate;

    if (preview.candidateNextCampaigns.isNotEmpty) {
      _selectedNextCampaignId = preview.candidateNextCampaigns.first.id;
    }
    _initialSelectedNextCampaignId = _selectedNextCampaignId;

    for (final product in preview.deviationProducts) {
      if (product.isShortage) {
        final lotControllers = <String, TextEditingController>{};
        final prefillSingleCommon = product.canPrefillSingleCommonLot;
        for (final lot in product.openLots) {
          final initialText = prefillSingleCommon
              ? ScaledDecimal.format(
                  product.absoluteDeviationQuantity,
                  scale: ScaledDecimal.quantityScale,
                  trimTrailingZeros: true,
                )
              : '';
          lotControllers[lot.lotId] = TextEditingController(text: initialText);
        }
        _shortageControllers[product.productId] = lotControllers;
      } else if (product.isSurplus) {
        final qtyText = ScaledDecimal.format(
          product.absoluteDeviationQuantity,
          scale: ScaledDecimal.quantityScale,
          trimTrailingZeros: true,
        );
        final priceText = _formatUnitPriceInput(product.referenceUnitCost ?? 0);
        _surplusRows[product.productId] = <_SurplusRowControllers>[
          _SurplusRowControllers(
            ownerProducerId: null,
            quantityText: qtyText,
            unitCostText: priceText,
          ),
        ];
      }
    }
  }

  String? _validateCloseDate(String text, CampaignClosePreview preview) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return 'Ingresa la fecha de cierre (AAAA-MM-DD).';
    }
    try {
      final normalized = normalizeCanonicalIsoDate(
        trimmed,
        fieldName: 'closeDate',
      );
      if (normalized.compareTo(preview.campaign.fechaInicio) < 0) {
        return 'La fecha de cierre no puede ser anterior al inicio '
            '(${preview.campaign.fechaInicio}).';
      }
      return null;
    } on ArgumentError {
      return 'Usa una fecha válida en formato AAAA-MM-DD.';
    }
  }

  int? _parseQty(String text) {
    return ScaledDecimal.tryParseLocale(
      text,
      scale: ScaledDecimal.quantityScale,
      minValue: 0,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
  }

  int? _parsePrice(String text) {
    return ScaledDecimal.tryParseLocale(
      text,
      scale: ScaledDecimal.priceScale,
      minValue: 0,
      maxValue: ScaledDecimal.maxPriceScale4,
    );
  }

  _ProductValidationState _validateProductDeviation(
    CloseProductSnapshot product,
  ) {
    if (product.isShortage) {
      final lotControllers =
          _shortageControllers[product.productId] ??
          const <String, TextEditingController>{};
      var sum = 0;
      var hasInvalid = false;
      final deductions = <LotShortageDeduction>[];

      for (final lot in product.openLots) {
        final rawText = lotControllers[lot.lotId]?.text.trim() ?? '';
        if (rawText.isEmpty) {
          continue;
        }
        final parsed = _parseQty(rawText);
        if (parsed == null || parsed > lot.availableQuantity) {
          hasInvalid = true;
          continue;
        }
        if (parsed > 0) {
          sum = ScaledDecimal.safeAdd(
            sum,
            parsed,
            minValue: 0,
            maxValue: ScaledDecimal.maxQuantityScale4,
          );
          deductions.add(
            LotShortageDeduction(lotId: lot.lotId, quantityScale4: parsed),
          );
        }
      }

      final required = product.absoluteDeviationQuantity;
      final isValid = !hasInvalid && deductions.isNotEmpty && sum == required;
      return _ProductValidationState(
        isValid: isValid,
        assignedQty: sum,
        requiredQty: required,
        resolution: isValid
            ? ProductDeviationResolution(
                productId: product.productId,
                shortageDeductions: deductions,
              )
            : null,
      );
    }

    final rows =
        _surplusRows[product.productId] ?? const <_SurplusRowControllers>[];
    var sum = 0;
    var hasInvalid = rows.isEmpty;
    final allocations = <SurplusLotAllocation>[];

    for (final row in rows) {
      final qty = _parseQty(row.quantityController.text);
      final price = _parsePrice(row.unitCostController.text);
      if (qty == null || qty <= 0 || price == null) {
        hasInvalid = true;
        continue;
      }
      sum = ScaledDecimal.safeAdd(
        sum,
        qty,
        minValue: 0,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
      allocations.add(
        SurplusLotAllocation(
          ownerProducerId: row.ownerProducerId,
          quantityScale4: qty,
          unitCostScale4: price,
        ),
      );
    }

    final required = product.absoluteDeviationQuantity;
    final isValid = !hasInvalid && allocations.isNotEmpty && sum == required;
    return _ProductValidationState(
      isValid: isValid,
      assignedQty: sum,
      requiredQty: required,
      resolution: isValid
          ? ProductDeviationResolution(
              productId: product.productId,
              surplusAllocations: allocations,
            )
          : null,
    );
  }

  bool _allDeviationsConfirmed(CampaignClosePreview preview) {
    for (final product in preview.deviationProducts) {
      if (!_confirmedProductIds.contains(product.productId)) {
        return false;
      }
      if (!_validateProductDeviation(product).isValid) {
        return false;
      }
    }
    return true;
  }

  List<ProductDeviationResolution> _buildResolutions(
    CampaignClosePreview preview,
  ) {
    final resolutions = <ProductDeviationResolution>[];
    for (final product in preview.deviationProducts) {
      final validation = _validateProductDeviation(product);
      if (validation.resolution != null) {
        resolutions.add(validation.resolution!);
      }
    }
    return resolutions;
  }

  NextCampaignTarget? _buildNextCampaignTarget() {
    if (_createNewNextCampaign) {
      final name = _nextNameController.text.trim();
      final start = _nextStartDateController.text.trim();
      final end = _nextEndDateController.text.trim();
      if (name.isEmpty || start.isEmpty) {
        return null;
      }
      return CreateNextCampaign(
        nombre: name,
        fechaInicio: start,
        fechaFin: end.isEmpty ? null : end,
      );
    }
    final selectedId = _selectedNextCampaignId;
    if (selectedId == null || selectedId.isEmpty) {
      return null;
    }
    return UseExistingNextCampaign(campaignId: selectedId);
  }

  void _goNext(CampaignClosePreview preview) {
    setState(() => _stepError = null);

    if (_stepIndex == 0) {
      final dateError = _validateCloseDate(_closeDateController.text, preview);
      if (dateError != null) {
        setState(() => _stepError = dateError);
        return;
      }
      if (preview.hasBlockingIssues) {
        setState(() {
          _stepError =
              'Resuelve los bloqueos de conteo/faltantes antes de continuar.';
        });
        return;
      }
      if (_nextStartDateController.text.trim().isEmpty) {
        _nextStartDateController.text = _closeDateController.text.trim();
      }
      setState(() => _stepIndex = 1);
      return;
    }

    if (_stepIndex == 1) {
      if (!_allDeviationsConfirmed(preview)) {
        setState(() {
          _stepError =
              'Asigna y confirma manualmente todos los productos con desvío.';
        });
        return;
      }
      setState(() => _stepIndex = 2);
      return;
    }

    if (_stepIndex == 2) {
      if (_createNewNextCampaign) {
        if (!(_nextCampaignFormKey.currentState?.validate() ?? false)) {
          return;
        }
        final start = _nextStartDateController.text.trim();
        final end = _nextEndDateController.text.trim();
        if (end.isNotEmpty && end.compareTo(start) < 0) {
          setState(() {
            _stepError =
                'La fecha de fin no puede ser anterior a la fecha de inicio.';
          });
          return;
        }
      } else if (_selectedNextCampaignId == null) {
        setState(() => _stepError = 'Selecciona una campaña destino.');
        return;
      }
      setState(() => _stepIndex = 3);
    }
  }

  Future<void> _submitClose(CampaignClosePreview preview) async {
    final target = _buildNextCampaignTarget();
    if (target == null) {
      setState(() => _stepError = 'Completa los datos de la campaña destino.');
      return;
    }
    setState(() {
      _isSubmitting = true;
      _stepError = null;
    });

    try {
      final service = ref.read(campaignCloseServiceProvider);
      final result = await service.closeCampaignAndCarryOver(
        CampaignCloseRequest(
          closingCampaignId: preview.campaign.id,
          closeDate: _closeDateController.text.trim(),
          nextCampaign: target,
          deviationResolutions: _buildResolutions(preview),
          carryOverCashBalance: _carryCash,
          carryOverPartnerBalances: _carryPartners,
        ),
      );
      if (mounted) {
        _allowPop = true;
        Navigator.of(context).pop(result);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _stepError = _mapCloseError(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final dirty = _isDirty && !_allowPop;

    return DirtyFormGuard(
      isDirty: dirty,
      isSaving: _isSubmitting,
      child: FractionallySizedBox(
      heightFactor: 0.94,
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomInset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Cerrar campaña y abrir siguiente',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (_preview != null)
                          Text(
                            _preview!.campaign.nombre,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Cerrar asistente',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: _isSubmitting
                        ? null
                        : () => closeFormSheet(
                            context,
                            isDirty: dirty,
                            isSaving: _isSubmitting,
                          ),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _StepIndicatorBar(currentStep: _stepIndex),
              const SizedBox(height: 12),
              if (_stepError != null) ...[
                _WizardBanner(
                  icon: Icons.error_outline,
                  message: _stepError!,
                  backgroundColor: colorScheme.errorContainer,
                  foregroundColor: colorScheme.onErrorContainer,
                ),
                const SizedBox(height: 12),
              ],
              Expanded(child: _buildBody(context)),
              const SizedBox(height: 12),
              _buildFooter(context, dirty: dirty),
            ],
          ),
        ),
      ),
    ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null || _preview == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_loadError ?? 'No se pudo cargar el resumen de cierre.'),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _loadPreview,
              child: const Text('Reintentar'),
            ),
          ],
        ),
      );
    }

    final preview = _preview!;
    switch (_stepIndex) {
      case 0:
        return _buildStepReviewCounts(context, preview);
      case 1:
        return _buildStepResolveDeviations(context, preview);
      case 2:
        return _buildStepNextCampaign(context, preview);
      default:
        return _buildStepSummary(context, preview);
    }
  }

  Widget _buildStepReviewCounts(
    BuildContext context,
    CampaignClosePreview preview,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final dateError = _validateCloseDate(_closeDateController.text, preview);

    return ListView(
      children: [
        Text(
          'Paso 1 · Revisión de conteos físicos',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 12),
        FieldDateChips(
          controller: _closeDateController,
          label: 'Fecha de cierre *',
          enabled: !_isSubmitting,
          errorText: dateError,
          onChanged: () {
            if (_nextStartDateController.text.trim().isEmpty &&
                _closeDateController.text.trim().isNotEmpty) {
              _nextStartDateController.text = _closeDateController.text.trim();
            }
            setState(() {});
          },
        ),
        const SizedBox(height: 16),
        if (preview.hasBlockingIssues) ...[
          _WizardBanner(
            icon: Icons.warning_amber_rounded,
            message: _buildBlockersMessage(preview),
            backgroundColor: colorScheme.errorContainer,
            foregroundColor: colorScheme.onErrorContainer,
          ),
          const SizedBox(height: 12),
        ] else
          _WizardBanner(
            icon: Icons.check_circle_outline,
            message: preview.products.isEmpty
                ? 'Sin productos en depósito. Puedes continuar al traspaso.'
                : 'Todos los productos tienen conteo físico validado y sin '
                      'faltantes pendientes de factura.',
            backgroundColor: colorScheme.primaryContainer,
            foregroundColor: colorScheme.onPrimaryContainer,
          ),
        const SizedBox(height: 12),
        for (final product in preview.products) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          product.productName,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _productStatusBadge(context, product),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 16,
                    runSpacing: 6,
                    children: [
                      _KeyValueChip(
                        label: 'Teórico',
                        value: _formatQty(
                          product.liveTheoreticalQuantity,
                          product.unit,
                        ),
                      ),
                      _KeyValueChip(
                        label: 'Contado',
                        value: product.isCounted
                            ? _formatQty(
                                product.physicalQuantity!,
                                product.unit,
                              )
                            : 'Sin contar',
                      ),
                      _KeyValueChip(
                        label: 'Desvío',
                        value: product.deviationQuantity != null
                            ? _formatSignedQty(
                                product.deviationQuantity!,
                                product.unit,
                              )
                            : '—',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _buildStepResolveDeviations(
    BuildContext context,
    CampaignClosePreview preview,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final deviations = preview.deviationProducts;

    if (deviations.isEmpty) {
      return ListView(
        children: [
          Text(
            'Paso 2 · Resolución de desvíos',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          _WizardBanner(
            icon: Icons.check_circle_outline,
            message:
                'No existen desvíos entre conteo físico y stock teórico. Cada '
                'lote disponible se trasladará automáticamente conservando su '
                'propietario y costo unitario.',
            backgroundColor: colorScheme.primaryContainer,
            foregroundColor: colorScheme.onPrimaryContainer,
          ),
        ],
      );
    }

    return ListView(
      children: [
        Text(
          'Paso 2 · Asignación manual de desvíos',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Asigna y confirma cada desvío por lote/propietario antes de cerrar.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        for (final product in deviations) ...[
          _buildDeviationCard(context, preview, product),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _buildDeviationCard(
    BuildContext context,
    CampaignClosePreview preview,
    CloseProductSnapshot product,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final validation = _validateProductDeviation(product);
    final isConfirmed =
        _confirmedProductIds.contains(product.productId) && validation.isValid;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product.productName,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        product.isShortage
                            ? 'Merma a descontar: ${_formatQty(product.absoluteDeviationQuantity, product.unit)}'
                            : 'Excedente a asignar: ${_formatQty(product.absoluteDeviationQuantity, product.unit)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                StatusBadge(
                  label: isConfirmed ? 'Confirmado' : 'Pendiente',
                  backgroundColor: isConfirmed
                      ? colorScheme.primaryContainer
                      : colorScheme.tertiaryContainer,
                  foregroundColor: isConfirmed
                      ? colorScheme.onPrimaryContainer
                      : colorScheme.onTertiaryContainer,
                ),
              ],
            ),
            if (product.canPrefillSingleCommonLot) ...[
              const SizedBox(height: 10),
              _WizardBanner(
                icon: Icons.auto_fix_high_outlined,
                message: 'Lote común único pre-rellenado. Revisa y confirma con un toque.',
                backgroundColor: colorScheme.secondaryContainer,
                foregroundColor: colorScheme.onSecondaryContainer,
              ),
            ],
            const SizedBox(height: 12),
            if (product.isShortage)
              ..._buildShortageLotFields(context, product)
            else
              ..._buildSurplusAllocationFields(context, preview, product),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Asignado: ${_formatQty(validation.assignedQty, product.unit)} / '
                  '${_formatQty(validation.requiredQty, product.unit)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: validation.isValid
                        ? colorScheme.primary
                        : colorScheme.error,
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: validation.isValid
                      ? () {
                          setState(() {
                            if (isConfirmed) {
                              _deviationsEdited = true;
                    _confirmedProductIds.remove(product.productId);
                            } else {
                              _confirmedProductIds.add(product.productId);
                            }
                          });
                        }
                      : null,
                  icon: Icon(
                    isConfirmed
                        ? Icons.check_circle
                        : Icons.check_circle_outline,
                    size: 18,
                  ),
                  label: Text(
                    isConfirmed ? 'Ajuste confirmado' : 'Confirmar ajuste',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildShortageLotFields(
    BuildContext context,
    CloseProductSnapshot product,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final controllers = _shortageControllers[product.productId]!;
    final widgets = <Widget>[];

    for (var i = 0; i < product.openLots.length; i++) {
      final lot = product.openLots[i];
      final controller = controllers[lot.lotId]!;
      final parsed = controller.text.trim().isEmpty
          ? 0
          : _parseQty(controller.text);
      String? errorText;
      if (parsed == null) {
        errorText = 'Cantidad inválida';
      } else if (parsed > lot.availableQuantity) {
        errorText =
            'Excede disponible (${_formatQty(lot.availableQuantity, product.unit)})';
      }

      if (i > 0) {
        widgets.add(const SizedBox(height: 10));
      }
      widgets.add(
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colorScheme.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                lot.originLabel,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    lot.ownerProducerName ?? 'Bodega común',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    lot.isPrepaid ? 'Prepagado' : 'Comprado',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    'Disp: ${_formatQty(lot.availableQuantity, product.unit)}',
                    style: theme.textTheme.bodySmall,
                  ),
                  Text(
                    'Bs ${_formatUnitPriceInput(lot.unitCostScale4)}/${product.unit}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: controller,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Descontar merma (${product.unit})',
                  hintText: '0',
                  errorText: errorText,
                ),
                onChanged: (_) {
                  setState(() {
                    _deviationsEdited = true;
                    _confirmedProductIds.remove(product.productId);
                  });
                },
              ),
            ],
          ),
        ),
      );
    }
    return widgets;
  }

  List<Widget> _buildSurplusAllocationFields(
    BuildContext context,
    CampaignClosePreview preview,
    CloseProductSnapshot product,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final rows = _surplusRows[product.productId]!;
    final widgets = <Widget>[];

    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final parsedQty = _parseQty(row.quantityController.text);
      final parsedPrice = _parsePrice(row.unitCostController.text);

      if (i > 0) {
        widgets.add(const SizedBox(height: 10));
      }
      widgets.add(
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colorScheme.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String?>(
                key: ValueKey<String>(
                  'surplus-owner-${product.productId}-$i-${row.ownerProducerId}',
                ),
                initialValue: row.ownerProducerId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Propietario destino *',
                ),
                items: <DropdownMenuItem<String?>>[
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Bodega común'),
                  ),
                  ...preview.producers.map(
                    (producer) => DropdownMenuItem<String?>(
                      value: producer.id,
                      child: Text(
                        producer.nombre,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                onChanged: (value) {
                  setState(() {
                    row.ownerProducerId = value;
                    _deviationsEdited = true;
                    _confirmedProductIds.remove(product.productId);
                  });
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: row.quantityController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Cantidad excedente (${product.unit}) *',
                  errorText: (parsedQty == null || parsedQty <= 0)
                      ? 'Cantidad > 0 requerida'
                      : null,
                ),
                onChanged: (_) {
                  setState(() {
                    _deviationsEdited = true;
                    _confirmedProductIds.remove(product.productId);
                  });
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: row.unitCostController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Valor unitario ref. (Bs) *',
                  prefixText: 'Bs ',
                  errorText: parsedPrice == null
                      ? 'Costo >= 0 requerido'
                      : null,
                ),
                onChanged: (_) {
                  setState(() {
                    _deviationsEdited = true;
                    _confirmedProductIds.remove(product.productId);
                  });
                },
              ),
              if (rows.length > 1) ...[
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () {
                      setState(() {
                        final removed = rows.removeAt(i);
                        removed.dispose();
                        _deviationsEdited = true;
                    _confirmedProductIds.remove(product.productId);
                      });
                    },
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Quitar fila'),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    widgets.add(const SizedBox(height: 8));
    widgets.add(
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: () {
            setState(() {
              rows.add(
                _SurplusRowControllers(
                  ownerProducerId: null,
                  quantityText: '',
                  unitCostText: _formatUnitPriceInput(
                    product.referenceUnitCost ?? 0,
                  ),
                ),
              );
              _confirmedProductIds.remove(product.productId);
            });
          },
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Dividir en otro propietario'),
        ),
      ),
    );
    return widgets;
  }

  Widget _buildStepNextCampaign(
    BuildContext context,
    CampaignClosePreview preview,
  ) {
    final theme = Theme.of(context);
    final hasCandidates = preview.candidateNextCampaigns.isNotEmpty;

    return Form(
      key: _nextCampaignFormKey,
      child: ListView(
        children: [
          Text(
            'Paso 3 · Campaña siguiente',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Crear nueva campaña'),
                selected: _createNewNextCampaign,
                onSelected: (_) {
                  setState(() {
                    _createNewNextCampaign = true;
                    _stepError = null;
                  });
                },
              ),
              ChoiceChip(
                label: const Text('Usar campaña existente'),
                selected: !_createNewNextCampaign,
                onSelected: hasCandidates
                    ? (_) {
                        setState(() {
                          _createNewNextCampaign = false;
                          _selectedNextCampaignId ??=
                              preview.candidateNextCampaigns.first.id;
                          _stepError = null;
                        });
                      }
                    : null,
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_createNewNextCampaign) ...[
            TextFormField(
              controller: _nextNameController,
              decoration: const InputDecoration(
                labelText: 'Nombre nueva campaña *',
                hintText: 'Ej. Verano 2026/2027',
              ),
              maxLength: 120,
              textCapitalization: TextCapitalization.words,
              validator: (value) {
                final trimmed = value?.trim() ?? '';
                if (trimmed.isEmpty) {
                  return 'Ingresa el nombre de la nueva campaña.';
                }
                if (trimmed.length > 120) {
                  return 'Máximo 120 caracteres.';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            FieldDateChips(
              controller: _nextStartDateController,
              label: 'Fecha de inicio *',
              enabled: !_isSubmitting,
              validator: (value) => _validateIsoField(value, required: true),
            ),
            const SizedBox(height: 12),
            FieldDateChips(
              controller: _nextEndDateController,
              label: 'Fecha de fin (opcional)',
              enabled: !_isSubmitting,
              required: false,
              allowClear: true,
              validator: (value) => _validateIsoField(value, required: false),
            ),
          ] else ...[
            DropdownButtonFormField<String>(
              key: ValueKey<String?>(_selectedNextCampaignId),
              initialValue: _selectedNextCampaignId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Campaña destino *'),
              items: preview.candidateNextCampaigns
                  .map(
                    (c) => DropdownMenuItem<String>(
                      value: c.id,
                      child: Text(
                        '${c.nombre} (${CampanaEstados.label(c.estado)})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(growable: false),
              onChanged: (value) =>
                  setState(() => _selectedNextCampaignId = value),
            ),
            const SizedBox(height: 12),
            Text(
              'Si la campaña destino está en estado Planificada, pasará '
              'automáticamente a Activa al confirmar el cierre.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFooter(BuildContext context, {required bool dirty}) {
    final preview = _preview;
    if (preview == null) {
      return OutlinedButton(
        onPressed: () => closeFormSheet(
          context,
          isDirty: dirty,
          isSaving: _isSubmitting,
        ),
        child: const Text('Cerrar'),
      );
    }

    final canContinueStep0 =
        !preview.hasBlockingIssues &&
        _validateCloseDate(_closeDateController.text, preview) == null;
    final canContinueStep1 = _allDeviationsConfirmed(preview);

    return Row(
      children: [
        Expanded(
          child: OutlinedButton(
            onPressed: _isSubmitting
                ? null
                : () {
                    if (_stepIndex == 0) {
                      closeFormSheet(
                        context,
                        isDirty: dirty,
                        isSaving: _isSubmitting,
                      );
                    } else {
                      setState(() {
                        _stepError = null;
                        _stepIndex--;
                      });
                    }
                  },
            child: Text(_stepIndex == 0 ? 'Cancelar' : 'Anterior'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _stepIndex < 3
              ? FilledButton(
                  onPressed:
                      (_stepIndex == 0 && !canContinueStep0) ||
                          (_stepIndex == 1 && !canContinueStep1)
                      ? null
                      : () => _goNext(preview),
                  child: const Text('Siguiente'),
                )
              : FilledButton(
                  onPressed: _isSubmitting ? null : () => _submitClose(preview),
                  child: _isSubmitting
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Confirmar cierre y traspaso'),
                ),
        ),
      ],
    );
  }

  String? _validateIsoField(String? value, {required bool required}) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return required ? 'Ingresa la fecha (AAAA-MM-DD).' : null;
    }
    try {
      normalizeCanonicalIsoDate(trimmed);
      return null;
    } on ArgumentError {
      return 'Usa el formato AAAA-MM-DD.';
    }
  }

  Widget _productStatusBadge(
    BuildContext context,
    CloseProductSnapshot product,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    if (!product.isCounted) {
      return StatusBadge(
        label: 'Sin contar',
        backgroundColor: colorScheme.errorContainer,
        foregroundColor: colorScheme.onErrorContainer,
      );
    }
    if (product.isStaleCount) {
      return StatusBadge(
        label: 'Desactualizado',
        backgroundColor: colorScheme.errorContainer,
        foregroundColor: colorScheme.onErrorContainer,
      );
    }
    if (product.isShortage) {
      return StatusBadge(
        label: 'Faltante',
        backgroundColor: colorScheme.errorContainer,
        foregroundColor: colorScheme.onErrorContainer,
      );
    }
    if (product.isSurplus) {
      return StatusBadge(
        label: 'Excedente',
        backgroundColor: colorScheme.tertiaryContainer,
        foregroundColor: colorScheme.onTertiaryContainer,
      );
    }
    return StatusBadge(
      label: 'Sin desvío',
      backgroundColor: colorScheme.primaryContainer,
      foregroundColor: colorScheme.onPrimaryContainer,
    );
  }

  String _buildBlockersMessage(CampaignClosePreview preview) {
    final lines = <String>[];
    if (preview.isNotActive) {
      lines.add(
        'La campaña está en estado ${CampanaEstados.label(preview.campaign.estado)}.',
      );
    }
    if (preview.openPendingShortages.isNotEmpty) {
      lines.add(
        '${preview.openPendingShortages.length} consumo(s) PENDIENTE_FACTURA sin liquidar.',
      );
    }
    if (preview.uncountedProducts.isNotEmpty) {
      final names = preview.uncountedProducts
          .map((p) => p.productName)
          .join(', ');
      lines.add(
        '${preview.uncountedProducts.length} producto(s) sin contar ($names). '
        'Si el depósito está vacío, registra explícitamente 0.',
      );
    }
    if (preview.staleProducts.isNotEmpty) {
      final names = preview.staleProducts.map((p) => p.productName).join(', ');
      lines.add(
        '${preview.staleProducts.length} conteo(s) desactualizados ($names).',
      );
    }
    if (preview.alreadyTransferredProducts.isNotEmpty) {
      lines.add('Existen conteos ya traspasados a otra campaña.');
    }
    return lines.join('\n');
  }

  String _mapCloseError(Object error) {
    if (error is CampaignCloseValidationException) {
      return error.message;
    }
    return mapDatabaseErrorMessage(error);
  }
}
