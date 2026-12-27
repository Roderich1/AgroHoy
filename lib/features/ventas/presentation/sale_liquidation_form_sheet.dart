import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/collapsible_details_section.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/dirty_form_guard.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../../core/widgets/field_feedback.dart';
import '../../../core/widgets/photo_viewer_dialog.dart';
import '../../campanas/domain/campana_models.dart';
import '../../compras/domain/purchase_draft.dart';
import '../../ocr/data/product_alias_matcher.dart';
import '../../ocr/presentation/scan_queue_sheet.dart';
import '../../ocr/presentation/scan_review_evidence.dart';
import '../data/ventas_repository.dart';
import 'sale_liquidation_detail_sheet.dart';
import 'sale_trip_editor_sheet.dart';
import 'ventas_providers.dart';

const String _openGrainScanQueueResult = '__OPEN_GRAIN_SCAN_QUEUE__';

/// Opens a modal bottom sheet to create or edit a grain sale liquidation and
/// its delivery trips.
Future<bool> showSaleLiquidationFormSheet(
  BuildContext context, {
  required String campaignId,
  required List<PlotWithRelations> campaignPlots,
  SaleLiquidationDetail? existing,
  QueuedScanReview? scanReview,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final rootNav =
      Navigator.maybeOf(context, rootNavigator: true) ??
      Navigator.maybeOf(context);
  final isCreate = existing == null;
  final savedId = await showModalBottomSheet<String?>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => SaleLiquidationFormSheet(
      campaignId: campaignId,
      campaignPlots: campaignPlots,
      existing: existing,
      scanReview: scanReview,
    ),
  );
  if (savedId == _openGrainScanQueueResult) {
    if (context.mounted) {
      await showScanQueueSheet(
        context,
        campaignId: campaignId,
        kind: 'grain',
        onReview: (reviewContext, review) => showSaleLiquidationFormSheet(
          reviewContext,
          campaignId: campaignId,
          campaignPlots: campaignPlots,
          scanReview: review,
        ),
      );
    }
    return false;
  }
  if (savedId != null && isCreate && messenger != null && messenger.mounted) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 5),
          content: const Text('Liquidación registrada.'),
          action: savedId.isEmpty
              ? null
              : SnackBarAction(
                  label: 'Ver',
                  onPressed: () {
                    if (rootNav != null && rootNav.mounted) {
                      final navCtx = rootNav.context;
                      if (navCtx.mounted) {
                        showSaleLiquidationDetailSheet(
                          navCtx,
                          liquidationId: savedId,
                          isCampaignClosed: false,
                          campaignPlots: campaignPlots,
                        );
                      }
                    }
                  },
                ),
        ),
      );
  }
  return savedId != null;
}

class SaleLiquidationFormSheet extends ConsumerStatefulWidget {
  const SaleLiquidationFormSheet({
    super.key,
    required this.campaignId,
    required this.campaignPlots,
    this.existing,
    this.scanReview,
  });

  final String campaignId;
  final List<PlotWithRelations> campaignPlots;
  final SaleLiquidationDetail? existing;
  final QueuedScanReview? scanReview;

  @override
  ConsumerState<SaleLiquidationFormSheet> createState() =>
      _SaleLiquidationFormSheetState();
}

class _SaleLiquidationFormSheetState
    extends ConsumerState<SaleLiquidationFormSheet> {
  final _formKey = GlobalKey<FormState>();
  final _industryController = TextEditingController();
  final _collectionCenterController = TextEditingController();
  final _clientController = TextEditingController();
  final _pricePerTonneController = TextEditingController();
  final _printedTotalController = TextEditingController();
  final _paymentDateController = TextEditingController();
  final _notesController = TextEditingController();

  late String _grain;
  late String _paymentState;
  String? _photoPath;
  bool _isSaving = false;
  bool _allowPop = false;
  bool _registerInCashLedger = false;
  String? _errorMessage;

  final List<SaleTripDraftData> _trips = <SaleTripDraftData>[];

  late final String _initialHeaderSignature;
  late final String _initialTripsSignature;
  bool _lastKnownDirty = false;

  String _headerSignature() => [
    _industryController.text,
    _collectionCenterController.text,
    _clientController.text,
    _pricePerTonneController.text,
    _printedTotalController.text,
    _paymentDateController.text,
    _notesController.text,
    _grain,
    _paymentState,
    _photoPath ?? '',
    _registerInCashLedger,
  ].join('\u0000');

  String _tripsSignature() => _trips
      .map(
        (t) => [
          t.isAdjustment,
          t.plotId ?? '',
          t.dateText,
          t.guideText,
          t.plateText,
          t.netKgText,
          t.discountKgText,
          t.auditedKgText,
          t.priceOverrideText,
          t.notesText,
        ].join('|'),
      )
      .join('\u0001');

  bool get _isDirty =>
      _headerSignature() != _initialHeaderSignature ||
      _tripsSignature() != _initialTripsSignature;

  void _syncDirtyState() {
    final current = _isDirty;
    if (current != _lastKnownDirty && mounted) {
      setState(() => _lastKnownDirty = current);
    }
  }

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    if (existing != null) {
      final liq = existing.liquidation;
      _industryController.text = liq.industria;
      _collectionCenterController.text = liq.acopio ?? '';
      _clientController.text = liq.cliente ?? '';
      _pricePerTonneController.text = _formatPriceInput(liq.precioTnBs);
      _printedTotalController.text = ScaledDecimal.format(
        liq.totalImpresoBs,
        scale: ScaledDecimal.centsScale,
      );
      _paymentDateController.text = liq.fechaPago ?? '';
      _notesController.text = liq.observaciones ?? '';
      _grain = liq.grano;
      _paymentState = liq.estadoPago;
      _photoPath = liq.fotoBoletaUrl;

      for (final itemDetail in existing.items) {
        final item = itemDetail.item;
        _trips.add(
          SaleTripDraftData(
            isAdjustment: item.pesoNetoKg < 0,
            plotId: item.campanaLoteId,
            dateText: item.fechaIngreso,
            guideText: item.nroGuia,
            plateText: item.placa ?? '',
            netKgText: formatKgScale4(item.pesoNetoKg),
            discountKgText: formatKgScale4(item.descuentoKg),
            auditedKgText: item.pesoLiquidoAuditadoKg != null
                ? formatKgScale4(item.pesoLiquidoAuditadoKg!)
                : '',
            priceOverrideText: item.precioUnitBs != liq.precioTnBs
                ? _formatPriceInput(item.precioUnitBs)
                : '',
            notesText: item.observaciones ?? '',
          ),
        );
      }
    } else {
      _grain = GrainTypes.soya;
      _paymentState = SalePaymentStates.pendiente;
      final scan = widget.scanReview?.extraction;
      if (scan != null) {
        _industryController.text = scan.header['industry'] ?? '';
        final currency = scan.header['currency'];
        final inBob = currency == null || currency == 'BOB';
        if (inBob) _printedTotalController.text = scan.header['total'] ?? '';
        _paymentDateController.text = scan.header['paymentDate'] ?? '';
        _notesController.text = scan.header['notes'] ?? '';
        String? priceInBob(Map<String, String?> line) {
          final lineCurrency = line['currency'] ?? currency;
          return lineCurrency == null || lineCurrency == 'BOB'
              ? line['unitPrice']
              : null;
        }

        final prices = scan.lines.map(priceInBob).toSet();
        if (prices.length == 1) {
          _pricePerTonneController.text = prices.single ?? '';
        }
        for (var i = 0; i < scan.lines.length; i++) {
          final line = scan.lines[i];
          final net = line['netWeight'] ?? '';
          final matchedPlotId = _matchPlotForScannedProducer(
            line['producer'],
            widget.campaignPlots,
          );
          _trips.add(
            SaleTripDraftData(
              isAdjustment: net.startsWith('-'),
              plotId: matchedPlotId,
              dateText: scan.header['date'] ?? '',
              guideText: line['guide'] ?? '',
              plateText: line['plate'] ?? '',
              netKgText: net,
              discountKgText: line['discountWeight'] ?? '',
              auditedKgText: line['liquidWeight'] ?? '',
              priceOverrideText: priceInBob(line) ?? '',
              notesText: [
                ?line['notes'],
                if (line['producer'] case final producer?)
                  'Productor leído: $producer',
              ].join(' · '),
              ocrWarnings: ScanReviewEvidence.lineWarnings(scan, i),
            ),
          );
        }
      }
    }

    _initialHeaderSignature = _headerSignature();
    _initialTripsSignature = _tripsSignature();
    for (final c in [
      _industryController,
      _collectionCenterController,
      _clientController,
      _paymentDateController,
      _notesController,
    ]) {
      c.addListener(_syncDirtyState);
    }
    _pricePerTonneController.addListener(_onPreviewChanged);
    _printedTotalController.addListener(_onPreviewChanged);
  }

  @override
  void dispose() {
    for (final c in [
      _industryController,
      _collectionCenterController,
      _clientController,
      _paymentDateController,
      _notesController,
    ]) {
      c.removeListener(_syncDirtyState);
    }
    _pricePerTonneController.removeListener(_onPreviewChanged);
    _printedTotalController.removeListener(_onPreviewChanged);
    _industryController.dispose();
    _collectionCenterController.dispose();
    _clientController.dispose();
    _pricePerTonneController.dispose();
    _printedTotalController.dispose();
    _paymentDateController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _onPreviewChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  static String? _matchPlotForScannedProducer(
    String? rawProducer,
    List<PlotWithRelations> plots,
  ) {
    final trimmed = rawProducer?.trim();
    if (trimmed == null || trimmed.isEmpty || plots.isEmpty) {
      return null;
    }
    final normalizedQuery = ProductAliasMatcher.normalize(trimmed);
    if (normalizedQuery.isEmpty) {
      return null;
    }

    // 1. Exact normalized match against producer + plot name combinations.
    final exactPlotMatches = plots.where((plot) {
      final comboA = ProductAliasMatcher.normalize(
        '${plot.productor.nombre} ${plot.lote.nombreLote}',
      );
      final comboB = ProductAliasMatcher.normalize(
        '${plot.lote.nombreLote} ${plot.productor.nombre}',
      );
      return normalizedQuery == comboA || normalizedQuery == comboB;
    }).toList(growable: false);
    if (exactPlotMatches.length == 1) {
      return exactPlotMatches.first.lote.id;
    }

    // 2. Group plots by producer and only auto-select if one producer leads
    // clearly AND has exactly one plot in this campaign.
    final plotsByProducer = <String, List<PlotWithRelations>>{};
    for (final plot in plots) {
      plotsByProducer.putIfAbsent(plot.productor.id, () => []).add(plot);
    }
    final scoredProducers = [
      for (final entry in plotsByProducer.entries)
        (
          plots: entry.value,
          score: ProductAliasMatcher.scoreText(
            trimmed,
            entry.value.first.productor.nombre,
          ),
        ),
    ]..sort((a, b) => b.score.compareTo(a.score));
    if (scoredProducers.isEmpty) {
      return null;
    }
    final top = scoredProducers.first;
    final hasClearLead =
        scoredProducers.length == 1 ||
        top.score - scoredProducers[1].score >= 10;
    if (top.score >= 80 && hasClearLead && top.plots.length == 1) {
      return top.plots.single.lote.id;
    }
    return null;
  }

  static String _formatPriceInput(int priceScale4) {
    final trimmed = ScaledDecimal.format(
      priceScale4,
      scale: ScaledDecimal.priceScale,
      trimTrailingZeros: true,
    );
    final dotIndex = trimmed.indexOf('.');
    if (dotIndex < 0) {
      return '$trimmed.00';
    }
    final decimals = trimmed.length - dotIndex - 1;
    return decimals == 1 ? '${trimmed}0' : trimmed;
  }

  Future<void> _openAddTrip({required bool isAdjustment}) async {
    if (_isSaving) return;
    final result = await showSaleTripEditorSheet(
      context,
      campaignPlots: widget.campaignPlots,
      headerPricePerTonneScale4: _parsePriceScale4(_pricePerTonneController.text),
      initialIsAdjustment: isAdjustment,
      allowAddAnother: !isAdjustment,
      onCommitAddAnother: (data) {
        if (!mounted) return;
        setState(() {
          _trips.add(data);
          _errorMessage = null;
        });
      },
    );
    if (!mounted || result == null || result.action != SaleTripEditorAction.save) {
      return;
    }
    setState(() {
      _trips.add(result.data);
      _errorMessage = null;
    });
  }

  Future<void> _editTripAt(int index) async {
    if (_isSaving || index < 0 || index >= _trips.length) return;
    final result = await showSaleTripEditorSheet(
      context,
      campaignPlots: widget.campaignPlots,
      headerPricePerTonneScale4: _parsePriceScale4(_pricePerTonneController.text),
      existing: _trips[index],
      allowRemove: true,
    );
    if (!mounted || result == null) return;
    if (result.action == SaleTripEditorAction.remove) {
      _removeTripRow(index);
      return;
    }
    setState(() {
      _trips[index] = result.data;
      _errorMessage = null;
    });
  }

  void _removeTripRow(int index) {
    if (index < 0 || index >= _trips.length) return;
    setState(() {
      _trips.removeAt(index);
      _errorMessage = null;
    });
  }

  Future<void> _pickPhoto(ImageSource source) async {
    final store = ref.read(salePhotoStoreProvider);
    try {
      final picked = await store.pickImage(source);
      if (picked == null || !mounted) {
        return;
      }
      final savedPath = await store.persistPickedImage(picked);
      if (!mounted) {
        await store.deleteIfManaged(savedPath);
        return;
      }
      final oldPath = _photoPath;
      setState(() => _photoPath = savedPath);
      if (oldPath != null &&
          oldPath != widget.existing?.liquidation.fotoBoletaUrl) {
        await store.deleteIfManaged(oldPath);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _errorMessage = mapDatabaseErrorMessage(error);
        });
      }
    }
  }

  int? _parsePriceScale4(String text) {
    return ScaledDecimal.tryParseLocale(
      text,
      scale: ScaledDecimal.priceScale,
      minValue: 0,
      maxValue: ScaledDecimal.maxPriceScale4,
    );
  }

  int? _parseCents(String text) {
    return ScaledDecimal.tryParseLocale(
      text,
      scale: ScaledDecimal.centsScale,
      minValue: -ScaledDecimal.maxCentsScale2,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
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

  int _computeTripLiquidKg(SaleTripDraftData trip) {
    final netKg = _parseSignedKgScale4(trip.netKgText) ?? 0;
    final discountKg = trip.isAdjustment || trip.discountKgText.trim().isEmpty
        ? 0
        : (_parseNonNegativeKgScale4(trip.discountKgText) ?? 0);
    return netKg - discountKg;
  }

  int _computeTotalLiquidKg() {
    var total = 0;
    for (final trip in _trips) {
      total = ScaledDecimal.safeAdd(
        total,
        _computeTripLiquidKg(trip),
        minValue: -ScaledDecimal.maxQuantityScale4,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
    }
    return total;
  }

  int? _computeEstimatedYieldScale4(int totalLiquidKgScale4) {
    if (totalLiquidKgScale4 <= 0) return null;
    final seenPlotIds = <String>{};
    var totalHaScale2 = 0;
    final plotById = <String, PlotWithRelations>{
      for (final p in widget.campaignPlots) p.lote.id: p,
    };
    for (final trip in _trips) {
      final pid = trip.plotId;
      if (pid == null || !seenPlotIds.add(pid)) continue;
      final plot = plotById[pid];
      if (plot != null && plot.lote.hectareas > 0) {
        totalHaScale2 = ScaledDecimal.safeAdd(
          totalHaScale2,
          plot.lote.hectareas,
          minValue: 0,
          maxValue: ScaledDecimal.maxAreaScale2,
        );
      }
    }
    if (totalHaScale2 <= 0) return null;
    // kg (scale 4) = TN (scale 7); ha (scale 2).
    // TN/ha (scale 4) = round(totalLiquidKgScale4 / (totalHaScale2 * 10)).
    final num = BigInt.from(totalLiquidKgScale4);
    final denom = BigInt.from(totalHaScale2) * BigInt.from(10);
    final rounded = (num + denom ~/ BigInt.two) ~/ denom;
    if (!rounded.isValidInt || rounded <= BigInt.zero) return null;
    return rounded.toInt();
  }

  GrainDeliveryAudit? _buildTripAudit(SaleTripDraftData trip) {
    if (trip.isAdjustment) return null;
    final netKg = _parseSignedKgScale4(trip.netKgText);
    final discountKg = trip.discountKgText.trim().isEmpty
        ? 0
        : _parseNonNegativeKgScale4(trip.discountKgText);
    if (netKg == null || netKg == 0 || discountKg == null) return null;
    final liquidKg = netKg - discountKg;
    final auditedKg = trip.auditedKgText.trim().isEmpty
        ? null
        : _parseSignedKgScale4(trip.auditedKgText);
    final unitPrice = trip.priceOverrideText.trim().isNotEmpty
        ? (_parsePriceScale4(trip.priceOverrideText) ?? 0)
        : (_parsePriceScale4(_pricePerTonneController.text) ?? 0);
    return GrainDeliveryAudit.fromValues(
      guideNumber: trip.guideText.trim().isEmpty ? 'S/N' : trip.guideText.trim(),
      netWeightKgScale4: netKg,
      discountKgScale4: discountKg,
      liquidWeightKgScale4: liquidKg,
      unitPricePerTonneScale4: unitPrice,
      storedTotalCents: computeGrainTotalCents(
        liquidKgScale4: liquidKg,
        pricePerTonneScale4: unitPrice,
      ),
      auditedLiquidWeightKgScale4: auditedKg,
    );
  }

  SaleLiquidationAudit? _buildPreviewAudit() {
    final headerPrice = _parsePriceScale4(_pricePerTonneController.text);
    final printedCents = _parseCents(_printedTotalController.text);
    if (headerPrice == null || printedCents == null || _trips.isEmpty) {
      return null;
    }

    final inputs = <GrainDeliveryAuditInput>[];
    for (final trip in _trips) {
      final netKg = _parseSignedKgScale4(trip.netKgText);
      final discountKg = trip.discountKgText.trim().isEmpty
          ? 0
          : _parseNonNegativeKgScale4(trip.discountKgText);
      if (netKg == null || netKg == 0 || discountKg == null) {
        return null;
      }
      final liquidKg = netKg - discountKg;
      final unitPrice = trip.priceOverrideText.trim().isEmpty
          ? headerPrice
          : _parsePriceScale4(trip.priceOverrideText);
      if (unitPrice == null) {
        return null;
      }
      final auditedKg = trip.auditedKgText.trim().isEmpty
          ? null
          : _parseSignedKgScale4(trip.auditedKgText);
      if (trip.auditedKgText.trim().isNotEmpty && auditedKg == null) {
        return null;
      }
      final totalCents = computeGrainTotalCents(
        liquidKgScale4: liquidKg,
        pricePerTonneScale4: unitPrice,
      );
      inputs.add(
        GrainDeliveryAuditInput(
          guideNumber: trip.guideText.trim().isEmpty
              ? 'S/N'
              : trip.guideText.trim(),
          netWeightKgScale4: netKg,
          discountKgScale4: discountKg,
          liquidWeightKgScale4: liquidKg,
          unitPricePerTonneScale4: unitPrice,
          storedTotalCents: totalCents,
          auditedLiquidWeightKgScale4: auditedKg,
        ),
      );
    }

    return SaleLiquidationAudit.evaluate(
      printedTotalCents: printedCents,
      items: inputs,
    );
  }

  Future<void> _showAuditModal(SaleLiquidationAudit audit) {
    return showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _LiveAuditCard(audit: audit),
              const SizedBox(height: 12),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: () => Navigator.of(sheetContext).pop(),
                child: const Text('Entendido'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    if (_trips.isEmpty) {
      setState(() {
        _errorMessage = 'Agrega al menos un viaje o ajuste de grano.';
      });
      return;
    }

    final headerPrice = _parsePriceScale4(_pricePerTonneController.text);
    final printedCents = _parseCents(_printedTotalController.text);
    if (headerPrice == null || printedCents == null) {
      setState(() {
        _errorMessage = 'Revisa el precio/TN y el total impreso.';
      });
      return;
    }
    if (_registerInCashLedger && printedCents <= 0) {
      setState(
        () => _errorMessage = 'El total cobrado debe ser mayor que cero.',
      );
      return;
    }

    final draftItems = <GrainDeliveryItemDraft>[];
    for (final trip in _trips) {
      final plotId = trip.plotId;
      if (plotId == null || plotId.isEmpty) {
        setState(() {
          _errorMessage = 'Selecciona un lote/productor en todos los viajes.';
        });
        return;
      }
      final netKg = _parseSignedKgScale4(trip.netKgText);
      final discountKg = trip.discountKgText.trim().isEmpty
          ? 0
          : _parseNonNegativeKgScale4(trip.discountKgText);
      if (netKg == null || netKg == 0 || discountKg == null) {
        setState(() {
          _errorMessage = 'Revisa los pesos de las guías ingresadas.';
        });
        return;
      }
      final auditedKg = trip.auditedKgText.trim().isEmpty
          ? null
          : _parseSignedKgScale4(trip.auditedKgText);
      final priceOverride = trip.priceOverrideText.trim().isEmpty
          ? null
          : _parsePriceScale4(trip.priceOverrideText);

      draftItems.add(
        GrainDeliveryItemDraft(
          plotId: plotId,
          entryDate: trip.dateText.trim(),
          guideNumber: trip.guideText.trim(),
          plate: trip.plateText,
          netWeightKgScale4: netKg,
          discountKgScale4: discountKg,
          unitPricePerTonneScale4: priceOverride,
          auditedLiquidWeightKgScale4: auditedKg,
          notes: trip.notesText,
        ),
      );
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    SaleLiquidationDraft buildDraft(String? photoPath) => SaleLiquidationDraft(
      campaignId: widget.campaignId,
      industry: _industryController.text,
      collectionCenter: _collectionCenterController.text,
      client: _clientController.text,
      grain: _grain,
      paymentDate: _paymentDateController.text.trim().isEmpty
          ? null
          : _paymentDateController.text.trim(),
      paymentState: _paymentState,
      pricePerTonneScale4: headerPrice,
      photoPath: photoPath,
      printedTotalCents: printedCents,
      notes: _notesController.text,
      items: draftItems,
    );

    final photoStore = ref.read(salePhotoStoreProvider);
    String? createdPhotoPath;
    try {
      final repo = ref.read(ventasRepositoryProvider);
      final existing = widget.existing;
      final scan = widget.scanReview;
      String savedId = '';
      if (existing == null && scan != null) {
        if (_photoPath == null && scan.pages.isNotEmpty) {
          createdPhotoPath = await photoStore.persistJpegBytes(
            scan.pages.first,
          );
        }
        final draft = buildDraft(_photoPath ?? createdPhotoPath);
        savedId = await scan.confirm(
          () => repo.createLiquidation(
            draft,
            registerInCashLedger: _registerInCashLedger,
          ),
        );
      } else if (existing == null) {
        savedId = await repo.createLiquidation(
          buildDraft(_photoPath),
          registerInCashLedger: _registerInCashLedger,
        );
      } else {
        await repo.updateLiquidation(
          existing.liquidation.id,
          buildDraft(_photoPath),
        );
        savedId = existing.liquidation.id;
      }
      if (mounted) {
        triggerSuccessHaptic();
        _allowPop = true;
        Navigator.of(context).pop(savedId);
      }
    } catch (error) {
      await photoStore.deleteIfManaged(createdPhotoPath);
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
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final previewAudit = _buildPreviewAudit();
    final totalLiquidKg = _computeTotalLiquidKg();
    final estYieldScale4 = _computeEstimatedYieldScale4(totalLiquidKg);
    final isEditing = widget.existing != null;
    final plotById = <String, PlotWithRelations>{
      for (final p in widget.campaignPlots) p.lote.id: p,
    };

    return DirtyFormGuard(
      isDirty: _isDirty && !_allowPop,
      isSaving: _isSaving,
      child: FractionallySizedBox(
        heightFactor: 0.94,
        child: SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomInset),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          isEditing
                              ? 'Editar liquidación de venta'
                              : 'Nueva liquidación de venta',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (widget.scanReview != null &&
                          widget.scanReview!.pages.isNotEmpty)
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: () => showMemoryPhotoViewerDialog(
                            context,
                            pages: widget.scanReview!.pages,
                            title: 'Boleta escaneada',
                          ),
                          icon: const Icon(
                            Icons.photo_library_outlined,
                            size: 18,
                          ),
                          label: const Text('Ver foto'),
                        ),
                      IconButton(
                        tooltip: 'Cerrar',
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
                  const SizedBox(height: 12),
                  if (_errorMessage != null) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _errorMessage!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (widget.scanReview case final scan?)
                            ScanReviewEvidence(review: scan),
                          if (widget.existing == null &&
                              widget.scanReview == null) ...[
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(48),
                              ),
                              onPressed: _isSaving
                                  ? null
                                  : () async {
                                      if (_isDirty && !_allowPop) {
                                        final discard =
                                            await confirmDiscardChanges(
                                              context,
                                            );
                                        if (!discard || !context.mounted) {
                                          return;
                                        }
                                      }
                                      if (!context.mounted) return;
                                      _allowPop = true;
                                      Navigator.of(
                                        context,
                                      ).pop(_openGrainScanQueueResult);
                                    },
                              icon: const Icon(
                                Icons.document_scanner_outlined,
                              ),
                              label: const Text('Escanear boleta con foto'),
                            ),
                            const SizedBox(height: 12),
                          ],
                          TextFormField(
                            controller: _industryController,
                            decoration: const InputDecoration(
                              labelText: 'Industria *',
                              hintText: 'Ej. Prolega / Gravetal',
                            ),
                            maxLength: 120,
                            validator: (value) {
                              if ((value?.trim() ?? '').isEmpty) {
                                return 'Ingresa el nombre de la industria.';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 10),
                          DropdownButtonFormField<String>(
                            key: ValueKey<String>('grain-$_grain'),
                            initialValue: _grain,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Grano',
                            ),
                            items: GrainTypes.values
                                .map(
                                  (g) => DropdownMenuItem<String>(
                                    value: g,
                                    child: Text(GrainTypes.label(g)),
                                  ),
                                )
                                .toList(growable: false),
                            onChanged: (value) {
                              if (value != null) {
                                setState(() => _grain = value);
                              }
                            },
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _pricePerTonneController,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Precio base por TN (Bs) *',
                              prefixText: 'Bs ',
                              hintText: 'Ej. 2500,00',
                            ),
                            validator: (value) {
                              if ((value?.trim() ?? '').isEmpty) {
                                return 'Ingresa el precio por tonelada.';
                              }
                              if (_parsePriceScale4(value!) == null) {
                                return 'Precio inválido (>= 0).';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _printedTotalController,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                              signed: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Total impreso boleta (Bs) *',
                              prefixText: 'Bs ',
                            ),
                            validator: (value) {
                              if ((value?.trim() ?? '').isEmpty) {
                                return 'Ingresa el total impreso.';
                              }
                              if (_parseCents(value!) == null) {
                                return 'Monto inválido.';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                            key: ValueKey<String>('pay-$_paymentState'),
                            initialValue: _paymentState,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Estado de pago',
                            ),
                            items: SalePaymentStates.values
                                .map(
                                  (s) => DropdownMenuItem<String>(
                                    value: s,
                                    child: Text(SalePaymentStates.label(s)),
                                  ),
                                )
                                .toList(growable: false),
                            onChanged: _isSaving
                                ? null
                                : (value) {
                                    if (value != null) {
                                      setState(() {
                                        _paymentState = value;
                                        if (value != SalePaymentStates.pagada) {
                                          _registerInCashLedger = false;
                                        }
                                      });
                                    }
                                  },
                          ),
                          const SizedBox(height: 12),
                          FieldDateChips(
                            controller: _paymentDateController,
                            label: _registerInCashLedger
                                ? 'Fecha de pago *'
                                : 'Fecha de pago (opcional)',
                            enabled: !_isSaving,
                            validator: (value) {
                              final trimmed = value?.trim() ?? '';
                              if (trimmed.isEmpty) {
                                return _registerInCashLedger
                                    ? 'Indica la fecha en que recibiste el pago.'
                                    : null;
                              }
                              try {
                                normalizeCanonicalIsoDate(trimmed);
                                return null;
                              } on ArgumentError {
                                return 'Usa el formato AAAA-MM-DD.';
                              }
                            },
                          ),
                          if (widget.existing == null) ...[
                            const SizedBox(height: 8),
                            SwitchListTile.adaptive(
                              contentPadding: EdgeInsets.zero,
                              title: const Text(
                                'Registrar también en Caja Común',
                              ),
                              subtitle: Text(
                                _paymentState == SalePaymentStates.pagada
                                    ? 'Confirma que recibiste el total impreso de la boleta.'
                                    : 'Disponible cuando la venta esté pagada.',
                              ),
                              value: _registerInCashLedger,
                              onChanged:
                                  !_isSaving &&
                                      _paymentState == SalePaymentStates.pagada
                                  ? (value) => setState(
                                      () => _registerInCashLedger = value,
                                    )
                                  : null,
                            ),
                          ],
                          const SizedBox(height: 10),
                          CollapsibleDetailsSection(
                            initiallyExpanded:
                                widget.existing != null ||
                                widget.scanReview != null ||
                                _collectionCenterController.text
                                    .trim()
                                    .isNotEmpty ||
                                _clientController.text.trim().isNotEmpty ||
                                _notesController.text.trim().isNotEmpty,
                            children: [
                              TextFormField(
                                controller: _collectionCenterController,
                                decoration: const InputDecoration(
                                  labelText: 'Acopio / Silo (opcional)',
                                ),
                                maxLength: 120,
                              ),
                              const SizedBox(height: 10),
                              TextFormField(
                                controller: _clientController,
                                decoration: const InputDecoration(
                                  labelText: 'Cliente (opcional)',
                                ),
                                maxLength: 120,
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
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                onPressed: () => _pickPhoto(ImageSource.camera),
                                icon: const Icon(Icons.photo_camera_outlined),
                                label: const Text('Foto boleta'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () =>
                                    _pickPhoto(ImageSource.gallery),
                                icon: const Icon(Icons.photo_library_outlined),
                                label: const Text('Galería'),
                              ),
                              if (_photoPath != null)
                                TextButton.icon(
                                  onPressed: () =>
                                      setState(() => _photoPath = null),
                                  icon: const Icon(Icons.delete_outline),
                                  label: const Text('Quitar foto'),
                                ),
                            ],
                          ),
                          if (_photoPath != null) ...[
                            const SizedBox(height: 8),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image.file(
                                File(_photoPath!),
                                height: 110,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => const Text(
                                  'Foto adjunta guardada localmente.',
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Viajes / Guías (${_trips.length})',
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              TextButton.icon(
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                ),
                                onPressed: _isSaving
                                    ? null
                                    : () => _openAddTrip(isAdjustment: true),
                                icon: const Icon(
                                  Icons.exposure_neg_1,
                                  size: 18,
                                ),
                                label: const Text('Agregar ajuste'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (_trips.isEmpty)
                            Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: colorScheme.surfaceContainer,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: colorScheme.outlineVariant,
                                ),
                              ),
                              child: Text(
                                'Sin viajes todavía. Toca "Agregar viaje" para cargar los camiones de la liquidación.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            )
                          else
                            for (var i = 0; i < _trips.length; i++) ...[
                              _CompactTripCard(
                                trip: _trips[i],
                                plot: plotById[_trips[i].plotId],
                                liquidKg: _computeTripLiquidKg(_trips[i]),
                                audit: _buildTripAudit(_trips[i]),
                                onTap: () => _editTripAt(i),
                                onRemove: () => _removeTripRow(i),
                              ),
                              const SizedBox(height: 8),
                            ],
                          const SizedBox(height: 6),
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                            ),
                            onPressed: _isSaving
                                ? null
                                : () => _openAddTrip(isAdjustment: false),
                            icon: const Icon(Icons.add),
                            label: const Text('Agregar viaje'),
                          ),
                          const SizedBox(height: 12),
                        ],
                      ),
                    ),
                  ),
                  if (_trips.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Material(
                      color: previewAudit != null && previewAudit.hasDiscrepancy
                          ? colorScheme.errorContainer
                          : semantic.neutralBg,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: previewAudit == null
                            ? null
                            : () => _showAuditModal(previewAudit),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '${_trips.length} viaje(s) · '
                                      '${formatTonnesFromKgScale4(totalLiquidKg, decimals: 2)} TN'
                                      '${previewAudit != null ? ' · Calc: Bs ${ScaledDecimal.format(previewAudit.calculatedTotalCents, scale: 2)}' : ''}'
                                      '${estYieldScale4 != null ? ' · ${ScaledDecimal.formatYieldTonnesPerHa(estYieldScale4)} TN/ha' : ''}',
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                        color:
                                            previewAudit != null &&
                                                previewAudit.hasDiscrepancy
                                            ? colorScheme.onErrorContainer
                                            : colorScheme.onSurface,
                                      ),
                                    ),
                                    if (previewAudit != null &&
                                        previewAudit.hasDiscrepancy) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        'Alerta de auditoría en vivo · Tocar para ver',
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                              color:
                                                  colorScheme.onErrorContainer,
                                            ),
                                      ),
                                    ] else if (previewAudit != null) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        'Auditoría en línea OK · Tocar para detalle',
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: semantic.neutralFg,
                                            ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (previewAudit != null)
                                Icon(
                                  previewAudit.hasDiscrepancy
                                      ? Icons.warning_amber_rounded
                                      : Icons.verified_outlined,
                                  size: 20,
                                  color: previewAudit.hasDiscrepancy
                                      ? colorScheme.onErrorContainer
                                      : semantic.successFg,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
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
                          onPressed: _isSaving ? null : _save,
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
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CompactTripCard extends StatelessWidget {
  const _CompactTripCard({
    required this.trip,
    required this.plot,
    required this.liquidKg,
    required this.audit,
    required this.onTap,
    required this.onRemove,
  });

  final SaleTripDraftData trip;
  final PlotWithRelations? plot;
  final int liquidKg;
  final GrainDeliveryAudit? audit;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final guide = trip.guideText.trim().isEmpty ? 'S/N' : trip.guideText.trim();
    final producerPlot = plot == null
        ? 'Sin lote'
        : '${plot!.productor.nombre} (${plot!.lote.nombreLote})';
    final hasDigitSwap = audit?.hasDigitTransposition ?? false;
    final hasWeightDiff = audit?.hasWeightDiscrepancy ?? false;
    final hasOcrWarnings = trip.ocrWarnings.isNotEmpty;

    return Card(
      clipBehavior: Clip.antiAlias,
      shape: hasOcrWarnings
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                color: semantic.warningFg.withValues(alpha: 0.55),
                width: 1.5,
              ),
            )
          : null,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '$guide · $producerPlot',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${formatKgScale4(liquidKg)} kg',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: trip.isAdjustment
                                ? colorScheme.tertiary
                                : colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${trip.dateText}'
                          '${trip.plateText.trim().isNotEmpty ? ' · ${trip.plateText.trim()}' : ''}'
                          ' · ${formatTonnesFromKgScale4(liquidKg, decimals: 2)} TN',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (trip.isAdjustment)
                          _TripMiniChip(
                            label: 'Ajuste',
                            bg: colorScheme.tertiaryContainer,
                            fg: colorScheme.onTertiaryContainer,
                          )
                        else if (hasDigitSwap)
                          _TripMiniChip(
                            label: 'Inversión dígitos',
                            bg: semantic.dangerBg,
                            fg: semantic.dangerFg,
                          )
                        else if (hasWeightDiff)
                          _TripMiniChip(
                            label: 'Dif. balanza',
                            bg: semantic.warningBg,
                            fg: semantic.warningFg,
                          ),
                      ],
                    ),
                    if (hasOcrWarnings) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: semantic.warningBg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 14,
                              color: semantic.warningFg,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                trip.ocrWarnings.join(' · '),
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: semantic.warningFg,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Quitar viaje',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: onRemove,
                icon: Icon(
                  Icons.delete_outline,
                  size: 20,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TripMiniChip extends StatelessWidget {
  const _TripMiniChip({
    required this.label,
    required this.bg,
    required this.fg,
  });

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: fg,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _LiveAuditCard extends StatelessWidget {
  const _LiveAuditCard({required this.audit});

  final SaleLiquidationAudit audit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasAlert = audit.hasDiscrepancy;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: hasAlert
            ? colorScheme.errorContainer
            : colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            hasAlert ? 'Alerta de auditoría en vivo' : 'Auditoría en línea OK',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: hasAlert
                  ? colorScheme.onErrorContainer
                  : colorScheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Peso líquido: ${formatTonnesFromKgScale4(audit.totalLiquidKgScale4)} TN · '
            'Calculado: Bs ${ScaledDecimal.format(audit.calculatedTotalCents, scale: ScaledDecimal.centsScale)} · '
            'Impreso: Bs ${ScaledDecimal.format(audit.printedTotalCents, scale: ScaledDecimal.centsScale)}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: hasAlert
                  ? colorScheme.onErrorContainer
                  : colorScheme.onPrimaryContainer,
            ),
          ),
          if (audit.alerts.isNotEmpty) ...[
            const SizedBox(height: 6),
            for (final alert in audit.alerts)
              Text(
                '• $alert',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onErrorContainer,
                ),
              ),
          ],
        ],
      ),
    );
  }
}
