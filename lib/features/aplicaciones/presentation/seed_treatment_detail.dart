part of 'seed_treatments_sheet.dart';

class _SeedTreatmentDetailSheet extends ConsumerStatefulWidget {
  const _SeedTreatmentDetailSheet({required this.treatmentId});

  final String treatmentId;

  @override
  ConsumerState<_SeedTreatmentDetailSheet> createState() =>
      _SeedTreatmentDetailSheetState();
}

class _SeedTreatmentDetailSheetState
    extends ConsumerState<_SeedTreatmentDetailSheet> {
  bool _isBusy = false;
  String? _actionError;

  Future<void> _editHeader(SeedTreatmentDetail detail) async {
    if (_isBusy) {
      return;
    }
    final hasActiveDoseItems = detail.items.any(
      (item) =>
          item.state == 'ACTIVO' &&
          item.mode == SeedTreatmentCalculationModes.dosisTnSemilla &&
          item.dosePerTonneScale6 != null,
    );
    final updated = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _EditSeedTreatmentHeaderSheet(
        summary: detail.summary,
        hasActiveDoseItems: hasActiveDoseItems,
      ),
    );
    if (!mounted || updated != true) {
      return;
    }
    setState(() => _actionError = null);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Cabecera actualizada correctamente.')),
      );
  }

  Future<void> _addItem(SeedTreatmentDetail detail, String campaignId) async {
    if (_isBusy) {
      return;
    }
    final basis = SeedTreatmentBasis(
      bagCount: detail.summary.bagCount,
      bagWeightKg: detail.summary.bagWeightKg,
    );
    final draft = await showSeedTreatmentItemEditorSheet(
      context,
      campaignId: campaignId,
      plotId: detail.summary.plotId,
      basis: basis,
    );
    if (!mounted || draft == null) {
      return;
    }
    setState(() {
      _isBusy = true;
      _actionError = null;
    });
    try {
      await ref
          .read(seedTreatmentRepositoryProvider)
          .addItem(detail.summary.id, draft);
      if (!mounted) {
        return;
      }
      setState(() => _isBusy = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Insumo agregado correctamente.')),
        );
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _actionError = mapSeedTreatmentErrorMessage(error);
      });
    }
  }

  Future<void> _editItem(
    SeedTreatmentDetail detail,
    String campaignId,
    SeedTreatmentItemDetail item,
  ) async {
    if (_isBusy) {
      return;
    }
    final basis = SeedTreatmentBasis(
      bagCount: detail.summary.bagCount,
      bagWeightKg: detail.summary.bagWeightKg,
    );
    final draft = await showSeedTreatmentItemEditorSheet(
      context,
      campaignId: campaignId,
      plotId: detail.summary.plotId,
      basis: basis,
      existingItem: item,
      initialAllowCommonPrepaid: item.consumptions.any((c) => c.isPrepaid),
    );
    if (!mounted || draft == null) {
      return;
    }
    setState(() {
      _isBusy = true;
      _actionError = null;
    });
    try {
      await ref
          .read(seedTreatmentRepositoryProvider)
          .replaceItem(item.applicationItemId, draft);
      if (!mounted) {
        return;
      }
      setState(() => _isBusy = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Insumo actualizado correctamente.')),
        );
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _actionError = mapSeedTreatmentErrorMessage(error);
      });
    }
  }

  Future<void> _voidTreatment(SeedTreatmentDetail detail) async {
    if (_isBusy) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colorScheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: const Text('Anular tratamiento completo'),
          content: Text(
            '¿Seguro que deseas anular el tratamiento de semilla de '
            '"${detail.summary.producerName} • ${detail.summary.plotName}"?\n\n'
            'Se devolverá el stock de todos los insumos activos a sus lotes '
            'en bodega y el lote volverá a figurar como pendiente.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colorScheme.error,
                foregroundColor: colorScheme.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Anular tratamiento'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() {
      _isBusy = true;
      _actionError = null;
    });
    try {
      await ref
          .read(seedTreatmentRepositoryProvider)
          .voidTreatment(detail.summary.id);
      triggerWarningHaptic();
      if (!mounted) {
        return;
      }
      setState(() => _isBusy = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Tratamiento anulado. Stock devuelto a bodega.'),
          ),
        );
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _actionError = mapSeedTreatmentErrorMessage(error);
      });
    }
  }

  Future<void> _reverseItem(SeedTreatmentItemDetail item) async {
    if (_isBusy) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colorScheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: const Text('Confirmar anulación'),
          content: Text(
            '¿Seguro que deseas anular "${item.productName}" '
            '(${formatQuantityValue(item.quantityScale4, unit: item.unit)})?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colorScheme.error,
                foregroundColor: colorScheme.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Anular ítem'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) {
      return;
    }

    setState(() {
      _isBusy = true;
      _actionError = null;
    });
    try {
      await ref
          .read(seedTreatmentRepositoryProvider)
          .reverseItem(item.applicationItemId);
      if (!mounted) {
        return;
      }
      setState(() => _isBusy = false);
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _actionError = mapSeedTreatmentErrorMessage(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final detailAsync = ref.watch(
      seedTreatmentDetailProvider(widget.treatmentId),
    );
    final meta = ref
        .watch(_seedTreatmentMetaProvider(widget.treatmentId))
        .asData
        ?.value;
    final canMutate = meta?.isOpen == true;
    final campaignId = meta?.campaignId;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.92;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: detailAsync.when(
          loading: () => const SizedBox(
            height: 220,
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (error, _) => Padding(
            padding: const EdgeInsets.all(20),
            child: EmptyStateView(
              icon: Icons.error_outline,
              title: 'Error al cargar tratamiento',
              message: mapSeedTreatmentErrorMessage(error),
            ),
          ),
          data: (detail) {
            if (detail == null) {
              return const Padding(
                padding: EdgeInsets.all(20),
                child: EmptyStateView(
                  icon: Icons.grass_outlined,
                  title: 'Tratamiento no encontrado',
                  message:
                      'El registro ya no está disponible en la base local.',
                ),
              );
            }

            final summary = detail.summary;
            final activeItems = detail.items
                .where((item) => item.state == 'ACTIVO')
                .toList(growable: false);
            final annulledItems = detail.items
                .where((item) => item.state != 'ACTIVO')
                .toList(growable: false);
            final hasActiveItems = activeItems.isNotEmpty;

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 12, 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${summary.producerName} • ${summary.plotName}',
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${summary.date} • ${summary.bagCount} bolsas × '
                              '${formatQuantityValue(summary.bagWeightKg, unit: 'kg')} = '
                              '${formatSeedTonnesScale7(summary.tonnesScale7)} tn',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (canMutate)
                        IconButton(
                          tooltip: 'Editar cabecera',
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          onPressed: _isBusy ? null : () => _editHeader(detail),
                          icon: const Icon(Icons.edit_outlined),
                        ),
                      IconButton(
                        tooltip: 'Cerrar',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: _isBusy
                            ? null
                            : () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: colorScheme.outlineVariant),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                      if (_actionError != null) ...[
                        ApplicationErrorBanner(message: _actionError!),
                        const SizedBox(height: 12),
                      ],
                      Card(
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: (canMutate && !_isBusy)
                              ? () => _editHeader(detail)
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    ApplicationStatusBadge(
                                      label:
                                          '${formatSeedTonnesScale7(summary.tonnesScale7)} tn',
                                      backgroundColor:
                                          colorScheme.tertiaryContainer,
                                      foregroundColor:
                                          colorScheme.onTertiaryContainer,
                                    ),
                                    ApplicationStatusBadge(
                                      label:
                                          '${summary.activeItemCount} ${summary.activeItemCount == 1 ? 'insumo activo' : 'insumos activos'}',
                                      backgroundColor:
                                          colorScheme.secondaryContainer,
                                      foregroundColor:
                                          colorScheme.onSecondaryContainer,
                                    ),
                                    if (!hasActiveItems)
                                      ApplicationStatusBadge(
                                        icon: Icons.cancel_outlined,
                                        label: 'Anulado',
                                        backgroundColor:
                                            colorScheme.errorContainer,
                                        foregroundColor:
                                            colorScheme.onErrorContainer,
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 16,
                                  runSpacing: 6,
                                  children: [
                                    ApplicationMetricItem(
                                      label: 'Bruto',
                                      value: formatBs(summary.grossCents),
                                    ),
                                    if (summary.prepaidDiscountCents > 0)
                                      ApplicationMetricItem(
                                        label: 'Prepagado',
                                        value: formatBs(
                                          summary.prepaidDiscountCents,
                                        ),
                                      ),
                                    ApplicationMetricItem(
                                      label: 'Neto',
                                      value: formatBs(summary.netCents),
                                      highlight: true,
                                    ),
                                  ],
                                ),
                                if (summary.notes != null &&
                                    summary.notes!.trim().isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    'Observaciones: ${summary.notes}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                                if (canMutate && hasActiveItems) ...[
                                  const SizedBox(height: 10),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: colorScheme.error,
                                        minimumSize: const Size(48, 48),
                                      ),
                                      onPressed: _isBusy
                                          ? null
                                          : () => _voidTreatment(detail),
                                      icon: const Icon(Icons.delete_outline),
                                      label: const Text('Anular tratamiento'),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      SectionHeader(
                        title: 'Insumos aplicados (${activeItems.length})',
                      ),
                      const SizedBox(height: 8),
                      if (activeItems.isEmpty)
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
                            'Tratamiento anulado: no quedan insumos activos. Los movimientos previos permanecen en el historial.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      else
                        for (final item in activeItems) ...[
                          _SeedTreatmentItemCard(
                            item: item,
                            canMutate: canMutate && campaignId != null,
                            isBusy: _isBusy,
                            onEdit: campaignId == null
                                ? null
                                : () => _editItem(detail, campaignId, item),
                            onReverse: () => _reverseItem(item),
                          ),
                          const SizedBox(height: 10),
                        ],
                      if (canMutate && campaignId != null) ...[
                        const SizedBox(height: 4),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: _isBusy
                              ? null
                              : () => _addItem(detail, campaignId),
                          icon: const Icon(Icons.add),
                          label: const Text('Agregar insumo'),
                        ),
                      ],
                      if (annulledItems.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Card(
                          clipBehavior: Clip.antiAlias,
                          color: colorScheme.surfaceContainerLow,
                          child: ExpansionTile(
                            key: PageStorageKey<String>(
                              'seed_annulled_history_${summary.id}',
                            ),
                            shape: const Border(),
                            collapsedShape: const Border(),
                            initiallyExpanded: false,
                            title: Text(
                              'Historial de cambios / anulados (${annulledItems.length})',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                            childrenPadding: const EdgeInsets.fromLTRB(
                              12,
                              0,
                              12,
                              12,
                            ),
                            children: [
                              for (var i = 0; i < annulledItems.length; i++) ...[
                                if (i > 0) const SizedBox(height: 8),
                                _SeedTreatmentItemCard(
                                  item: annulledItems[i],
                                  canMutate: false,
                                  isBusy: true,
                                  onEdit: null,
                                  onReverse: () {},
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SeedTreatmentItemCard extends StatelessWidget {
  const _SeedTreatmentItemCard({
    required this.item,
    required this.canMutate,
    required this.isBusy,
    required this.onEdit,
    required this.onReverse,
  });

  final SeedTreatmentItemDetail item;
  final bool canMutate;
  final bool isBusy;
  final VoidCallback? onEdit;
  final VoidCallback onReverse;

  bool get _isAnnulled => item.state == 'ANULADO';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final modeText =
        item.mode == SeedTreatmentCalculationModes.cantidadFija ||
            item.dosePerTonneScale6 == null
        ? 'Modo: Cantidad fija · ${formatQuantityValue(item.quantityScale4, unit: item.unit)}'
        : 'Dosis: ${ScaledDecimal.format(item.dosePerTonneScale6!, scale: ScaledDecimal.doseScale, trimTrailingZeros: true)} ${item.unit}/tn';

    if (_isAnnulled) {
      return Card(
        color: colorScheme.surfaceContainerLow,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Text(
                    item.productName,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.lineThrough,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  ApplicationStatusBadge(
                    label: 'ANULADO',
                    icon: Icons.cancel_outlined,
                    backgroundColor: colorScheme.errorContainer,
                    foregroundColor: colorScheme.onErrorContainer,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '$modeText • Excluido del costo (Bs 0.00)',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: (canMutate && !isBusy) ? onEdit : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      Text(
                        item.productName,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      ApplicationStatusBadge(
                        label: formatQuantityValue(
                          item.quantityScale4,
                          unit: item.unit,
                        ),
                        backgroundColor: colorScheme.secondaryContainer,
                        foregroundColor: colorScheme.onSecondaryContainer,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '$modeText • Bruto: ${formatBs(item.grossCents)} • '
                    'Neto: ${formatBs(item.netCents)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (item.pendingQuantityScale4 > 0) ...[
                    const SizedBox(height: 6),
                    ApplicationStatusBadge(
                      icon: Icons.warning_amber_rounded,
                      label:
                          'Pendiente factura: ${formatQuantityValue(item.pendingQuantityScale4, unit: item.unit)}',
                      backgroundColor: colorScheme.errorContainer,
                      foregroundColor: colorScheme.onErrorContainer,
                    ),
                  ],
                  if (item.notes != null && item.notes!.trim().isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Obs: ${item.notes}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          ExpansionTile(
            key: PageStorageKey<String>('seed_item_${item.id}'),
            shape: const Border(),
            collapsedShape: const Border(),
            tilePadding: const EdgeInsets.symmetric(horizontal: 14),
            childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            title: Text(
              'Desglose de lotes (${item.consumptions.length})',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            children: [
              if (item.consumptions.isEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Sin lotes asignados aún (consumo pendiente de factura).',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              else
                for (final c in item.consumptions)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '${c.originLabel}: ${formatQuantityValue(c.quantity, unit: item.unit)} × '
                        'Bs ${formatUnitCostBs(c.unitCost)} = ${formatBs(c.grossCents)}'
                        '${c.isPrepaid ? ' (Prepagado)' : ''}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ),
            ],
          ),
          if (canMutate) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: isBusy ? null : onEdit,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Editar'),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colorScheme.error,
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: isBusy ? null : onReverse,
                    icon: const Icon(Icons.undo, size: 18),
                    label: const Text('Anular ítem'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _EditSeedTreatmentHeaderSheet extends ConsumerStatefulWidget {
  const _EditSeedTreatmentHeaderSheet({
    required this.summary,
    required this.hasActiveDoseItems,
  });

  final SeedTreatmentSummary summary;
  final bool hasActiveDoseItems;

  @override
  ConsumerState<_EditSeedTreatmentHeaderSheet> createState() =>
      _EditSeedTreatmentHeaderSheetState();
}

class _EditSeedTreatmentHeaderSheetState
    extends ConsumerState<_EditSeedTreatmentHeaderSheet> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _dateController;
  late final TextEditingController _bagsController;
  late final TextEditingController _bagWeightController;
  late final TextEditingController _notesController;

  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _dateController = TextEditingController(text: widget.summary.date);
    _bagsController = TextEditingController(text: '${widget.summary.bagCount}');
    _bagWeightController = TextEditingController(
      text: ScaledDecimal.format(
        widget.summary.bagWeightKg,
        scale: ScaledDecimal.quantityScale,
        trimTrailingZeros: true,
      ),
    );
    _notesController = TextEditingController(text: widget.summary.notes ?? '');
    _bagsController.addListener(_onBasisChanged);
    _bagWeightController.addListener(_onBasisChanged);
  }

  void _onBasisChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _bagsController.removeListener(_onBasisChanged);
    _bagWeightController.removeListener(_onBasisChanged);
    _dateController.dispose();
    _bagsController.dispose();
    _bagWeightController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  int? _parsedBags() {
    final value = int.tryParse(_bagsController.text.trim());
    return (value != null && value > 0) ? value : null;
  }

  int? _parsedBagWeightKg() {
    final trimmed = _bagWeightController.text.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    try {
      final parsed = ScaledDecimal.parse(
        trimmed,
        scale: ScaledDecimal.quantityScale,
      );
      return parsed > 0 && parsed <= ScaledDecimal.maxQuantityScale4
          ? parsed
          : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final bags = _parsedBags();
    final weight = _parsedBagWeightKg();
    if (bags == null || weight == null) {
      setState(() {
        _errorMessage = 'Ingresa bolsas y peso por bolsa válidos mayores a 0.';
      });
      return;
    }
    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });
    try {
      await ref
          .read(seedTreatmentRepositoryProvider)
          .updateTreatmentHeader(
            widget.summary.id,
            bagCount: bags,
            bagWeightKg: weight,
            date: _dateController.text.trim(),
            notes: _notesController.text.trim(),
            clearNotes: _notesController.text.trim().isEmpty,
          );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isSaving = false;
        _errorMessage = mapSeedTreatmentErrorMessage(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bags = _parsedBags();
    final weight = _parsedBagWeightKg();
    BigInt? newTonnes;
    if (bags != null && weight != null) {
      newTonnes = BigInt.from(bags) * BigInt.from(weight);
    }
    final basisChanged =
        newTonnes != null && newTonnes != widget.summary.tonnesScale7;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Editar cabecera',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Cerrar',
                      onPressed: _isSaving
                          ? null
                          : () => Navigator.of(context).pop(false),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_errorMessage != null) ...[
                  ApplicationErrorBanner(message: _errorMessage!),
                  const SizedBox(height: 12),
                ],
                FieldDateChips(
                  controller: _dateController,
                  label: 'Fecha *',
                  enabled: !_isSaving,
                  validator: (value) {
                    try {
                      normalizeCanonicalApplicationIsoDate(value ?? '');
                      return null;
                    } catch (_) {
                      return 'Fecha inválida (usa AAAA-MM-DD).';
                    }
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _bagsController,
                        enabled: !_isSaving,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Bolsas de semilla *',
                        ),
                        validator: (_) =>
                            _parsedBags() == null ? 'Mayor a 0.' : null,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FieldDecimalInput(
                        controller: _bagWeightController,
                        enabled: !_isSaving,
                        decoration: const InputDecoration(
                          labelText: 'Peso por bolsa (kg) *',
                        ),
                        validator: (_) =>
                            _parsedBagWeightKg() == null ? 'Mayor a 0.' : null,
                      ),
                    ),
                  ],
                ),
                if (newTonnes != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Total semilla: ${formatSeedTonnesScale7(newTonnes)} tn',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.primary,
                    ),
                  ),
                ],
                if (basisChanged && widget.hasActiveDoseItems) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colorScheme.tertiaryContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'Se recalcularán automáticamente los insumos en modo Dosis/TN. '
                      'Los ítems de Cantidad fija se conservan intactos.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onTertiaryContainer,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                TextFormField(
                  controller: _notesController,
                  enabled: !_isSaving,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Observaciones (opcional)',
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: _isSaving
                            ? null
                            : () => Navigator.of(context).pop(false),
                        child: const Text('Cancelar'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: _isSaving ? null : _save,
                        child: _isSaving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('Guardar'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
