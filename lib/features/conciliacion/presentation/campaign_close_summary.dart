part of 'campaign_close_wizard_sheet.dart';

/// Read-only summary of the draft close, separate from the form mutations.
extension _CampaignCloseSummary on _CampaignCloseWizardSheetState {
  Widget _buildStepSummary(BuildContext context, CampaignClosePreview preview) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final producerNames = <String, String>{
      for (final p in preview.producers) p.id: p.nombre,
    };
    final resolutions = _buildResolutions(preview);
    final resolutionByProduct = <String, ProductDeviationResolution>{
      for (final r in resolutions) r.productId: r,
    };

    final carriedPreview = <_CarryoverPreviewLine>[];
    var carriedTotalCents = 0;

    for (final product in preview.products) {
      final res = resolutionByProduct[product.productId];
      final deductionByLot = <String, int>{
        if (res != null)
          for (final d in res.shortageDeductions) d.lotId: d.quantityScale4,
      };
      for (final lot in product.openLots) {
        final deducted = deductionByLot[lot.lotId] ?? 0;
        final remaining = lot.availableQuantity - deducted;
        if (remaining <= 0) {
          continue;
        }
        final cents = ScaledDecimal.centsFromQuantityAndUnitCost(
          quantityScale4: remaining,
          unitCostScale4: lot.unitCostScale4,
        );
        carriedTotalCents = ScaledDecimal.safeAdd(
          carriedTotalCents,
          cents,
          minValue: 0,
          maxValue: ScaledDecimal.maxCentsScale2,
        );
        carriedPreview.add(
          _CarryoverPreviewLine(
            productName: product.productName,
            unit: product.unit,
            ownerLabel: lot.ownerProducerName ?? 'Bodega común',
            quantityScale4: remaining,
            unitCostScale4: lot.unitCostScale4,
            subtotalCents: cents,
            tag: lot.originLabel,
          ),
        );
      }
      if (res != null) {
        for (final alloc in res.surplusAllocations) {
          final cents = ScaledDecimal.centsFromQuantityAndUnitCost(
            quantityScale4: alloc.quantityScale4,
            unitCostScale4: alloc.unitCostScale4,
          );
          carriedTotalCents = ScaledDecimal.safeAdd(
            carriedTotalCents,
            cents,
            minValue: 0,
            maxValue: ScaledDecimal.maxCentsScale2,
          );
          carriedPreview.add(
            _CarryoverPreviewLine(
              productName: product.productName,
              unit: product.unit,
              ownerLabel: alloc.ownerProducerId == null
                  ? 'Bodega común'
                  : (producerNames[alloc.ownerProducerId!] ?? 'Productor'),
              quantityScale4: alloc.quantityScale4,
              unitCostScale4: alloc.unitCostScale4,
              subtotalCents: cents,
              tag: 'Excedente de conteo',
            ),
          );
        }
      }
    }

    final futureItems = preview.futureCampaignReceivedItems
        .where(
          (item) =>
              item.destinationCampaignId == null ||
              (!_createNewNextCampaign &&
                  item.destinationCampaignId == _selectedNextCampaignId),
        )
        .toList(growable: false);
    var futureTotalCents = 0;
    for (final item in futureItems) {
      futureTotalCents = ScaledDecimal.safeAdd(
        futureTotalCents,
        item.subtotalCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
    }

    final nextCampaignLabel = _createNewNextCampaign
        ? _nextNameController.text.trim()
        : preview.candidateNextCampaigns
              .firstWhere((c) => c.id == _selectedNextCampaignId)
              .nombre;

    return ListView(
      children: [
        Text(
          'Paso 4 · Resumen del traspaso y confirmación',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 12),
        _WizardBanner(
          icon: Icons.lock_outline,
          message:
              'Al confirmar, "${preview.campaign.nombre}" quedará CERRADA '
              '(${_closeDateController.text.trim()}) en modo solo lectura y '
              'el stock confirmado se traspasará a "$nextCampaignLabel".',
          backgroundColor: colorScheme.tertiaryContainer,
          foregroundColor: colorScheme.onTertiaryContainer,
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                title: const Text('Arrastrar saldo de caja común'),
                subtitle: Text(
                  'Saldo de libros: Bs ${_formatCents(preview.closingCashBalanceCents)}'
                  '${preview.closingCashBalanceCents < 0 ? ' · Saldo negativo: no se traslada.' : ''}',
                ),
                value: _carryCash,
                onChanged: _isSubmitting || preview.closingCashBalanceCents <= 0
                    ? null
                    : _setCarryCash,
              ),
              SwitchListTile(
                title: const Text('Arrastrar saldos de socios'),
                subtitle: Text(
                  '${preview.openPartnerBalances.length} saldo(s) a liquidar. '
                  'No mueve efectivo. Solo se trasladan socios con lote en el destino.',
                ),
                value: _carryPartners,
                onChanged: _isSubmitting || preview.openPartnerBalances.isEmpty
                    ? null
                    : _setCarryPartners,
              ),
              if (_carryPartners)
                for (final partner in preview.openPartnerBalances)
                  ListTile(
                    title: Text(partner.producerName),
                    trailing: Text(
                      'Bs ${_formatCents(partner.netPayableTodayCents)}',
                    ),
                  ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Saldos iniciales prepagados (${carriedPreview.length})',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                if (carriedPreview.isEmpty)
                  Text(
                    'Sin saldos físicos sobrantes para arrastrar.',
                    style: theme.textTheme.bodySmall,
                  )
                else
                  for (final line in carriedPreview) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${line.productName} · ${_formatQty(line.quantityScale4, line.unit)}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            '${line.ownerLabel} · ${line.tag} · '
                            'Bs ${_formatCents(line.subtotalCents)}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                const Divider(),
                Text(
                  'Total prepagado arrastrado: Bs ${_formatCents(carriedTotalCents)}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colorScheme.primary,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Compras de campaña futura (${futureItems.length})',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                if (futureItems.isEmpty)
                  Text(
                    'Sin compras recibidas de campaña futura para traspasar.',
                    style: theme.textTheme.bodySmall,
                  )
                else
                  for (final item in futureItems)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${item.productName} · ${_formatQty(item.netQuantityScale4, item.unit)}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            'Nota ${item.noteNumber} (${item.supplierName}) · '
                            'Bs ${_formatCents(item.subtotalCents)}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                const Divider(),
                Text(
                  'Total campaña futura: Bs ${_formatCents(futureTotalCents)}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colorScheme.primary,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (preview.futureCampaignPendingPickupItems.isNotEmpty) ...[
          const SizedBox(height: 12),
          _WizardBanner(
            icon: Icons.local_shipping_outlined,
            message:
                '${preview.futureCampaignPendingPickupItems.length} ítem(s) de '
                'campaña futura siguen POR_RECOGER y no entran a bodega hasta '
                'confirmarse su recepción.',
            backgroundColor: colorScheme.secondaryContainer,
            foregroundColor: colorScheme.onSecondaryContainer,
          ),
        ],
      ],
    );
  }
}
