part of 'seed_treatments_sheet.dart';

/// Modal form sheet for creating a seed treatment with exact `DOSIS_TN_SEMILLA`
/// / `CANTIDAD_FIJA` calculations, compact item cards, editor sheet, and
/// sticky FIFO summary bar.
class SeedTreatmentFormSheet extends ConsumerStatefulWidget {
  const SeedTreatmentFormSheet({super.key, required this.campaignId});

  final String campaignId;

  @override
  ConsumerState<SeedTreatmentFormSheet> createState() =>
      _SeedTreatmentFormSheetState();
}

class _CompactSeedDraftLine {
  const _CompactSeedDraftLine({
    required this.product,
    required this.draft,
    this.manualLotMeta = const <String, ApplicationLotOption>{},
  });

  final Producto product;
  final SeedTreatmentLineDraft draft;
  final Map<String, ApplicationLotOption> manualLotMeta;

  _CompactSeedDraftLine clearManualLots() {
    if (draft.manualAllocations.isEmpty && manualLotMeta.isEmpty) {
      return this;
    }
    return _CompactSeedDraftLine(
      product: product,
      draft: SeedTreatmentLineDraft(
        productId: draft.productId,
        mode: draft.mode,
        dosePerTonneScale6: draft.dosePerTonneScale6,
        quantityScale4: draft.quantityScale4,
        allowCommonPrepaid: draft.allowCommonPrepaid,
        shortagePolicy: draft.shortagePolicy,
        notes: draft.notes,
      ),
    );
  }
}

class _SeedTreatmentFormSheetState
    extends ConsumerState<SeedTreatmentFormSheet> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _bagCountController = TextEditingController();
  final TextEditingController _bagWeightController = TextEditingController();
  late final TextEditingController _dateController;
  final TextEditingController _notesController = TextEditingController();

  final List<_CompactSeedDraftLine> _lines = <_CompactSeedDraftLine>[];

  String? _selectedPlotId;
  bool _isSaving = false;
  bool _allowPop = false;
  String? _errorMessage;

  late final String _initialDate;
  bool _lastKnownDirty = false;

  bool get _isDirty =>
      _selectedPlotId != null ||
      _bagCountController.text.isNotEmpty ||
      _bagWeightController.text.isNotEmpty ||
      _dateController.text != _initialDate ||
      _notesController.text.isNotEmpty ||
      _lines.isNotEmpty;

  void _syncDirtyState() {
    final current = _isDirty;
    if (current != _lastKnownDirty && mounted) {
      setState(() => _lastKnownDirty = current);
    }
  }

  int _previewRequestId = 0;
  bool _isPreviewLoading = false;
  List<SeedTreatmentItemPreview>? _previews;
  List<Producto> _previewProducts = const <Producto>[];
  String? _previewError;

  @override
  void initState() {
    super.initState();
    _dateController = TextEditingController(text: todayApplicationIsoDate());
    _initialDate = _dateController.text;
    _notesController.addListener(_syncDirtyState);
    _bagCountController.addListener(_onPreviewRelevantInputChanged);
    _bagWeightController.addListener(_onPreviewRelevantInputChanged);
    _dateController.addListener(_onPreviewRelevantInputChanged);
  }

  @override
  void dispose() {
    _notesController.removeListener(_syncDirtyState);
    _bagCountController.removeListener(_onPreviewRelevantInputChanged);
    _bagWeightController.removeListener(_onPreviewRelevantInputChanged);
    _dateController.removeListener(_onPreviewRelevantInputChanged);
    _bagCountController.dispose();
    _bagWeightController.dispose();
    _dateController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _onPreviewRelevantInputChanged() {
    if (!mounted) {
      return;
    }
    setState(() {});
    _refreshPreview();
  }

  int? _parseBagCount() {
    final parsed = int.tryParse(_bagCountController.text.trim());
    if (parsed == null || parsed <= 0 || parsed > 999999999) {
      return null;
    }
    return parsed;
  }

  int? _parseBagWeightKg() =>
      tryParseSeedBagWeightKg(_bagWeightController.text);

  SeedTreatmentBasis? _buildBasis() {
    final bags = _parseBagCount();
    final weightKg = _parseBagWeightKg();
    if (bags == null || weightKg == null) {
      return null;
    }
    return SeedTreatmentBasis(bagCount: bags, bagWeightKg: weightKg);
  }

  Future<void> _openAddItemSheet() async {
    if (_isSaving) {
      return;
    }
    final result = await showSeedTreatmentItemEditorWithMeta(
      context,
      campaignId: widget.campaignId,
      plotId: _selectedPlotId,
      basis: _buildBasis(),
      allowAddAnother: true,
      onCommitAddAnother: (draft, product, lotMeta) {
        if (!mounted) return;
        setState(() {
          if (_lines.any((l) => l.product.id == product.id)) {
            _errorMessage =
                'No repitas "${product.nombreCanonico}" en el mismo tratamiento.';
            return;
          }
          _lines.add(
            _CompactSeedDraftLine(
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
    if (_lines.any((l) => l.product.id == product.id)) {
      setState(() {
        _errorMessage =
            'No repitas "${product.nombreCanonico}" en el mismo tratamiento.';
      });
      return;
    }
    setState(() {
      _lines.add(
        _CompactSeedDraftLine(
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
    final result = await showSeedTreatmentItemEditorWithMeta(
      context,
      campaignId: widget.campaignId,
      plotId: _selectedPlotId,
      basis: _buildBasis(),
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
    final duplicateOther = _lines.asMap().entries.any(
      (e) => e.key != index && e.value.product.id == product.id,
    );
    if (duplicateOther) {
      setState(() {
        _errorMessage =
            'No repitas "${product.nombreCanonico}" en el mismo tratamiento.';
      });
      return;
    }
    setState(() {
      _lines[index] = _CompactSeedDraftLine(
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

  ({SeedTreatmentDraft draft, List<Producto> products})?
  _buildPreviewPayload() {
    final plotId = _selectedPlotId;
    final basis = _buildBasis();
    if (plotId == null || plotId.isEmpty || basis == null || _lines.isEmpty) {
      return null;
    }

    final seenProductIds = <String>{};
    final lineDrafts = <SeedTreatmentLineDraft>[];
    final products = <Producto>[];

    for (final line in _lines) {
      if (!seenProductIds.add(line.product.id)) {
        return null;
      }
      if (line.draft.mode == SeedTreatmentCalculationModes.dosisTnSemilla) {
        final dose = line.draft.dosePerTonneScale6;
        if (dose == null) return null;
        try {
          basis.quantityForDose(dose);
        } catch (_) {
          return null;
        }
      } else if (line.draft.quantityScale4 == null) {
        return null;
      }
      products.add(line.product);
      lineDrafts.add(line.draft);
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

    return (
      draft: SeedTreatmentDraft(
        campaignId: widget.campaignId,
        plotId: plotId,
        date: previewDate,
        bagCount: basis.bagCount,
        bagWeightKg: basis.bagWeightKg,
        lines: lineDrafts,
      ),
      products: products,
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
          .read(seedTreatmentRepositoryProvider)
          .previewTreatment(payload.draft);
      if (!mounted || requestId != _previewRequestId) {
        return;
      }
      setState(() {
        _isPreviewLoading = false;
        _previews = result;
        _previewProducts = payload.products;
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
        _previewError = mapSeedTreatmentErrorMessage(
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
              _SeedFifoPreviewCard(
                isLoading: _isPreviewLoading,
                errorMessage: _previewError,
                previews: _previews,
                previewProducts: _previewProducts,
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

  Future<void> _save(List<PlotWithRelations> campaignPlots) async {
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

    final basis = _buildBasis();
    if (basis == null) {
      setState(() {
        _errorMessage = 'Ingresa bolsas y peso por bolsa válidos mayores a 0.';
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
        _errorMessage = 'Agrega al menos un insumo al tratamiento.';
      });
      return;
    }

    final seenProductIds = <String>{};
    final lineDrafts = <SeedTreatmentLineDraft>[];
    final productsById = <String, Producto>{};
    for (final line in _lines) {
      if (!seenProductIds.add(line.product.id)) {
        setState(() {
          _errorMessage =
              'No repitas "${line.product.nombreCanonico}" en el mismo tratamiento.';
        });
        return;
      }
      productsById[line.product.id] = line.product;
      lineDrafts.add(line.draft);
    }

    final notesTrimmed = _notesController.text.trim();
    final draft = SeedTreatmentDraft(
      campaignId: widget.campaignId,
      plotId: _selectedPlotId!,
      date: canonicalDate,
      bagCount: basis.bagCount,
      bagWeightKg: basis.bagWeightKg,
      notes: notesTrimmed.isEmpty ? null : notesTrimmed,
      lines: lineDrafts,
    );

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final createdId = await ref
          .read(seedTreatmentRepositoryProvider)
          .createTreatment(draft);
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
        _errorMessage = mapSeedTreatmentErrorMessage(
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

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.94;
    final basis = _buildBasis();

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
                        'Nuevo tratamiento de semilla',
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
                                'No hay lotes registrados en esta campaña. Crea un lote en Productores antes de registrar tratamientos.',
                          ),
                          const SizedBox(height: 12),
                        ],
                        DropdownButtonFormField<String>(
                          key: ValueKey<String?>('seed_plot_$effectivePlotId'),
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
                              : (value) {
                                  final changedPlot = value != _selectedPlotId;
                                  var clearedManual = false;
                                  setState(() {
                                    _selectedPlotId = value;
                                    if (changedPlot) {
                                      for (var i = 0; i < _lines.length; i++) {
                                        if (_lines[i]
                                            .draft
                                            .manualAllocations
                                            .isNotEmpty) {
                                          clearedManual = true;
                                          _lines[i] = _lines[i]
                                              .clearManualLots();
                                        }
                                      }
                                    }
                                    _errorMessage = null;
                                  });
                                  if (clearedManual) {
                                    ScaffoldMessenger.of(context)
                                      ..hideCurrentSnackBar()
                                      ..showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'Se restableció a FIFO al cambiar la parcela.',
                                          ),
                                        ),
                                      );
                                  }
                                  _refreshPreview();
                                },
                          validator: (value) {
                            if (value == null || value.isEmpty) {
                              return 'Selecciona un lote.';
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
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _bagCountController,
                                enabled: !_isSaving,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Bolsas de semilla *',
                                  hintText: 'Ej. 44',
                                ),
                                validator: (value) {
                                  final parsed = int.tryParse(
                                    (value ?? '').trim(),
                                  );
                                  if (parsed == null || parsed <= 0) {
                                    return 'Ingresa bolsas > 0';
                                  }
                                  return null;
                                },
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: FieldDecimalInput(
                                controller: _bagWeightController,
                                enabled: !_isSaving,
                                showDecimalKey: true,
                                decoration: const InputDecoration(
                                  labelText: 'Peso por bolsa (kg) *',
                                  hintText: 'Ej. 50',
                                ),
                                validator: (value) {
                                  if (tryParseSeedBagWeightKg(value ?? '') ==
                                      null) {
                                    return 'Ingresa kg > 0';
                                  }
                                  return null;
                                },
                              ),
                            ),
                          ],
                        ),
                        if (basis != null) ...[
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: ApplicationStatusBadge(
                              icon: Icons.scale_outlined,
                              label:
                                  'Toneladas de semilla: ${formatSeedTonnesScale7(basis.tonnesScale7)} tn',
                            ),
                          ),
                        ],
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
                              'Sin insumos todavía. Toca "Agregar insumo" para agregar inoculantes.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          )
                        else
                          for (var i = 0; i < _lines.length; i++) ...[
                            _CompactSeedLineCard(
                              line: _lines[i],
                              basis: basis,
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
                          _SeedFifoPreviewCard(
                            isLoading: _isPreviewLoading,
                            errorMessage: _previewError,
                            previews: _previews,
                            previewProducts: _previewProducts,
                            lines: _lines,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              _SeedStickySummaryBar(
                itemCount: _lines.length,
                basis: basis,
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
                        onPressed: _isSaving || campaignPlots.isEmpty
                            ? null
                            : () => _save(campaignPlots),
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
