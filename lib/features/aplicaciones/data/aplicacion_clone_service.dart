import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../campanas/domain/campana_models.dart';
import '../../inventario/data/stock_allocation_service.dart';
import '../domain/application_draft.dart';

export '../../inventario/data/stock_allocation_service.dart'
    show StockShortagePolicy;

/// Thrown when application cloning inputs, recipe doses, or plot targets fail validation.
class ApplicationCloneValidationException implements Exception {
  const ApplicationCloneValidationException(this.message);

  final String message;

  @override
  String toString() => 'ApplicationCloneValidationException: $message';
}

class _PlannedCloneItem {
  const _PlannedCloneItem({
    required this.productId,
    required this.quantity,
    required this.mode,
    required this.dose,
    required this.notes,
    required this.allowCommonPrepaid,
    required this.shortagePolicy,
    required this.manualAllocations,
  });

  final String productId;
  final int quantity;
  final String mode;
  final int? dose;
  final String? notes;
  final bool allowCommonPrepaid;
  final StockShortagePolicy shortagePolicy;
  final List<ManualLotAllocation>? manualAllocations;
}

class _PlannedPlotClone {
  const _PlannedPlotClone({
    required this.plot,
    required this.effectiveAreaScale2,
    required this.items,
  });

  final CampanaLote plot;
  final int effectiveAreaScale2;
  final List<_PlannedCloneItem> items;
}

/// Clones an application stage and its recipe across target campaign plots atomically.
class AplicacionCloneService {
  AplicacionCloneService(this._db)
    : _allocationService = StockAllocationService(_db);

  static final RegExp _isoDatePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

  final AppDatabase _db;
  final StockAllocationService _allocationService;

  static void _validateIsoDate(String value) {
    final match = _isoDatePattern.firstMatch(value);
    if (match == null) {
      throw ApplicationCloneValidationException(
        'Invalid ISO application date "$value"; expected YYYY-MM-DD.',
      );
    }
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final parsed = DateTime.utc(year, month, day);
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
      throw ApplicationCloneValidationException(
        'Invalid calendar date "$value".',
      );
    }
  }

  /// Clones [sourceApplicationId] onto each plot in [targetPlotIds] within a
  /// single atomic transaction, allocating inventory for every recipe item.
  ///
  /// Reversed source items (`estado != 'ACTIVO'` or marked with
  /// `ANULACION_ITEM`) are always excluded. When [customItems] is provided, it
  /// replaces the derived source recipe (allowing edited doses, mode switches,
  /// added products, and single-target manual lot allocations). Otherwise, when
  /// [includedItemIds] is provided, only eligible active source items whose IDs
  /// are in [includedItemIds] are cloned.
  /// [targetStageOrder] and [targetStageName] override the stage when cloning
  /// to another agronomic stage (which also allows including the source plot).
  /// When [overrideNotes] is `true`, [notes] replaces `sourceApp.observaciones`.
  Future<List<String>> clone({
    required String sourceApplicationId,
    required List<String> targetPlotIds,
    Set<String>? includedItemIds,
    List<ApplicationItemDraft>? customItems,
    String? fechaAplicacion,
    Map<String, int>? targetAreaOverrides,
    int? targetStageOrder,
    String? targetStageName,
    String? notes,
    bool overrideNotes = false,
    bool allowCommonPrepaid = false,
    StockShortagePolicy shortagePolicy = StockShortagePolicy.block,
  }) async {
    if (targetPlotIds.isEmpty) {
      throw const ApplicationCloneValidationException(
        'Target plot IDs cannot be empty.',
      );
    }
    final targetPlotIdSet = targetPlotIds.toSet();
    if (targetPlotIdSet.length != targetPlotIds.length) {
      throw const ApplicationCloneValidationException(
        'Target plot IDs must be distinct.',
      );
    }
    if (fechaAplicacion != null) {
      _validateIsoDate(fechaAplicacion);
    }
    if ((targetStageOrder == null) != (targetStageName == null)) {
      throw const ApplicationCloneValidationException(
        'targetStageOrder and targetStageName must be provided together.',
      );
    }
    String? normalizedTargetStageName;
    if (targetStageOrder != null && targetStageName != null) {
      if (targetStageOrder < 1 || targetStageOrder > 32767) {
        throw ApplicationCloneValidationException(
          'Invalid targetStageOrder $targetStageOrder; expected 1..32767.',
        );
      }
      normalizedTargetStageName = targetStageName.trim();
      if (normalizedTargetStageName.isEmpty ||
          normalizedTargetStageName.length > 120) {
        throw const ApplicationCloneValidationException(
          'targetStageName must be between 1 and 120 characters.',
        );
      }
    }
    if (customItems != null) {
      if (customItems.isEmpty) {
        throw const ApplicationCloneValidationException(
          'Custom items cannot be empty.',
        );
      }
      if (targetPlotIds.length > 1 &&
          customItems.any((item) => item.manualAllocations.isNotEmpty)) {
        throw const ApplicationCloneValidationException(
          'Manual lot allocations are only supported when cloning to a single target plot.',
        );
      }
    }
    if (targetAreaOverrides != null) {
      for (final entry in targetAreaOverrides.entries) {
        if (!targetPlotIdSet.contains(entry.key)) {
          throw ApplicationCloneValidationException(
            'Target area override key ${entry.key} is not in targetPlotIds.',
          );
        }
        if (entry.value <= 0 || entry.value > ScaledDecimal.maxAreaScale2) {
          throw ApplicationCloneValidationException(
            'Invalid target area override ${entry.value} for plot ${entry.key}.',
          );
        }
      }
    }

    return _db.transaction(() async {
      final sourceApp = await (_db.select(
        _db.aplicaciones,
      )..where((t) => t.id.equals(sourceApplicationId))).getSingleOrNull();
      if (sourceApp == null) {
        throw ApplicationCloneValidationException(
          'Source application not found: $sourceApplicationId',
        );
      }

      final campaign = await (_db.select(
        _db.campanas,
      )..where((t) => t.id.equals(sourceApp.campanaId))).getSingleOrNull();
      if (campaign == null || campaign.estado == CampanaEstados.cerrada) {
        throw ApplicationCloneValidationException(
          'Cannot clone applications in a closed campaign: '
          '${sourceApp.campanaId}.',
        );
      }

      final linkedSeedTreatment =
          await (_db.select(_db.siembraTratamientos)
                ..where((t) => t.aplicacionId.equals(sourceApplicationId)))
              .getSingleOrNull();
      if (linkedSeedTreatment != null) {
        throw ApplicationCloneValidationException(
          'Cannot clone seed treatment application $sourceApplicationId via '
          'foliar clone service.',
        );
      }

      final effectiveStageOrder = targetStageOrder ?? sourceApp.ordenEtapa;
      final effectiveStageName =
          normalizedTargetStageName ?? sourceApp.nombreEtapa.trim();
      final isSameStage =
          effectiveStageName.toLowerCase() ==
              sourceApp.nombreEtapa.trim().toLowerCase() &&
          effectiveStageOrder == sourceApp.ordenEtapa;

      if (isSameStage && targetPlotIds.contains(sourceApp.campanaLoteId)) {
        throw ApplicationCloneValidationException(
          'Target plot IDs cannot include source plot ${sourceApp.campanaLoteId}.',
        );
      }

      final sourcePlot = await (_db.select(
        _db.campanaLotes,
      )..where((t) => t.id.equals(sourceApp.campanaLoteId))).getSingleOrNull();
      if (sourcePlot == null || sourcePlot.campanaId != sourceApp.campanaId) {
        throw ApplicationCloneValidationException(
          'Source application plot ${sourceApp.campanaLoteId} is invalid for '
          'campaign ${sourceApp.campanaId}.',
        );
      }

      final targetPlots = <CampanaLote>[];
      for (final plotId in targetPlotIds) {
        final plot = await (_db.select(
          _db.campanaLotes,
        )..where((t) => t.id.equals(plotId))).getSingleOrNull();
        if (plot == null) {
          throw ApplicationCloneValidationException(
            'Target plot not found: $plotId',
          );
        }
        if (plot.campanaId != sourceApp.campanaId) {
          throw ApplicationCloneValidationException(
            'Target plot $plotId belongs to campaign ${plot.campanaId}, '
            'expected ${sourceApp.campanaId}.',
          );
        }
        final effectiveArea = targetAreaOverrides?[plot.id] ?? plot.hectareas;
        if (effectiveArea <= 0 || effectiveArea > ScaledDecimal.maxAreaScale2) {
          throw ApplicationCloneValidationException(
            'Invalid area $effectiveArea for target plot $plotId.',
          );
        }
        targetPlots.add(plot);
      }

      final sourceItems =
          await (_db.select(_db.aplicacionItems)
                ..where((t) => t.aplicacionId.equals(sourceApplicationId))
                ..orderBy([(t) => OrderingTerm.asc(t.id)]))
              .get();

      final activeStateItems = sourceItems
          .where((item) => item.estado == applicationItemStateActivo)
          .toList(growable: false);
      final activeStateItemIds = activeStateItems
          .map((item) => item.id)
          .toList(growable: false);
      final reversedItemIds = <String>{};
      if (activeStateItemIds.isNotEmpty) {
        final linkedSeedItems = await (_db.select(
          _db.siembraTratamientoItems,
        )..where((t) => t.aplicacionItemId.isIn(activeStateItemIds))).get();
        if (linkedSeedItems.isNotEmpty) {
          throw ApplicationCloneValidationException(
            'Cannot clone seed treatment items via foliar clone service.',
          );
        }

        final markers =
            await (_db.select(_db.movimientosKardex)..where(
                  (t) =>
                      t.tipo.equals('APLICACION') &
                      t.loteStockId.isNull() &
                      t.referenciaTabla.equals('aplicacion_items') &
                      t.referenciaId.isIn(activeStateItemIds) &
                      t.cantidadSigned.equals(0) &
                      t.observaciones.equals(itemReversalMarker),
                ))
                .get();
        for (final marker in markers) {
          final id = marker.referenciaId;
          if (id != null) {
            reversedItemIds.add(id);
          }
        }
      }

      final activeItems = activeStateItems
          .where(
            (item) =>
                !reversedItemIds.contains(item.id) &&
                (includedItemIds == null || includedItemIds.contains(item.id)),
          )
          .toList(growable: false);

      final effectiveDate = fechaAplicacion ?? sourceApp.fechaAplicacion;
      final effectiveNotes = overrideNotes
          ? _normalizeOptional(notes)
          : sourceApp.observaciones;
      final plannedClones = <_PlannedPlotClone>[];
      final useSinglePlotManual = targetPlots.length == 1;
      for (final plot in targetPlots) {
        final effectiveArea = targetAreaOverrides?[plot.id] ?? plot.hectareas;
        final plannedItems = <_PlannedCloneItem>[];
        if (customItems != null) {
          for (final draft in customItems) {
            final resolved = draft.resolveQuantity(areaScale2: effectiveArea);
            final effectiveAllowCommon =
                draft.allowCommonPrepaid || allowCommonPrepaid;
            final effectivePolicy =
                draft.shortagePolicy == StockShortagePolicy.pendingInvoice ||
                    shortagePolicy == StockShortagePolicy.pendingInvoice
                ? StockShortagePolicy.pendingInvoice
                : StockShortagePolicy.block;
            plannedItems.add(
              _PlannedCloneItem(
                productId: draft.productId,
                quantity: resolved.quantityScale4,
                mode: draft.mode,
                dose: resolved.doseScale6,
                notes: _normalizeOptional(draft.notes),
                allowCommonPrepaid: effectiveAllowCommon,
                shortagePolicy: effectivePolicy,
                manualAllocations:
                    useSinglePlotManual && draft.manualAllocations.isNotEmpty
                    ? draft.manualAllocations
                    : null,
              ),
            );
          }
        } else {
          for (final item in activeItems) {
            final quantity = _resolveTargetQuantity(
              item,
              targetAreaScale2: effectiveArea,
            );
            plannedItems.add(
              _PlannedCloneItem(
                productId: item.productoId,
                quantity: quantity,
                mode: item.modoCalculo,
                dose: item.dosisHa,
                notes: item.observaciones,
                allowCommonPrepaid: allowCommonPrepaid,
                shortagePolicy: shortagePolicy,
                manualAllocations: null,
              ),
            );
          }
        }
        plannedClones.add(
          _PlannedPlotClone(
            plot: plot,
            effectiveAreaScale2: effectiveArea,
            items: plannedItems,
          ),
        );
      }

      final now = AppDatabase.nowMicros();
      final clonedApplicationIds = <String>[];

      for (final planned in plannedClones) {
        final clonedAppId = AppDatabase.newId();
        await _db
            .into(_db.aplicaciones)
            .insert(
              AplicacionesCompanion.insert(
                id: clonedAppId,
                syncStatus: const Value('PENDING'),
                updatedAt: Value(now),
                createdAt: Value(now),
                campanaId: sourceApp.campanaId,
                campanaLoteId: planned.plot.id,
                ordenEtapa: effectiveStageOrder,
                nombreEtapa: effectiveStageName,
                hectareasAplicadas: planned.effectiveAreaScale2,
                fechaAplicacion: effectiveDate,
                observaciones: Value(effectiveNotes),
              ),
            );

        for (final plannedItem in planned.items) {
          await _allocationService.recordItem(
            applicationId: clonedAppId,
            productId: plannedItem.productId,
            quantity: plannedItem.quantity,
            mode: plannedItem.mode,
            dose: plannedItem.dose,
            notes: plannedItem.notes,
            allowCommonPrepaid: plannedItem.allowCommonPrepaid,
            shortagePolicy: plannedItem.shortagePolicy,
            manualAllocations: plannedItem.manualAllocations,
          );
        }

        clonedApplicationIds.add(clonedAppId);
      }

      return List<String>.unmodifiable(clonedApplicationIds);
    });
  }

  String? _normalizeOptional(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    return trimmed;
  }

  int _resolveTargetQuantity(
    AplicacionItem item, {
    required int targetAreaScale2,
  }) {
    if (item.modoCalculo == 'CANTIDAD_FIJA') {
      final fixedQty = item.cantidadAplicada;
      if (fixedQty <= 0 || fixedQty > ScaledDecimal.maxQuantityScale4) {
        throw ApplicationCloneValidationException(
          'Invalid fixed quantity $fixedQty for item ${item.id}.',
        );
      }
      return fixedQty;
    }

    if (item.modoCalculo == 'DOSIS_HA') {
      final dose = item.dosisHa;
      if (dose == null || dose <= 0 || dose > ScaledDecimal.maxDoseScale6) {
        throw ApplicationCloneValidationException(
          'Invalid dose ($dose) for DOSIS_HA item ${item.id}.',
        );
      }
      final quantity = ScaledDecimal.quantityFromDoseAndArea(
        doseScale6: dose,
        areaScale2: targetAreaScale2,
      );
      if (quantity <= 0 || quantity > ScaledDecimal.maxQuantityScale4) {
        throw ApplicationCloneValidationException(
          'Derived quantity $quantity out of range for item ${item.id}.',
        );
      }
      return quantity;
    }

    throw ApplicationCloneValidationException(
      'Unsupported calculation mode "${item.modoCalculo}" on item ${item.id}.',
    );
  }
}
