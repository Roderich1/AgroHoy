import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/grouped_menu_card.dart';
import '../../../core/widgets/section_header.dart';
import '../../aplicaciones/presentation/application_detail_sheet.dart';
import '../../aplicaciones/presentation/application_providers.dart';
import '../../caja_comun/presentation/cash_ledger_providers.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../campanas/domain/campana_models.dart';
import '../../catalogo/data/catalogo_providers.dart';
import '../../compras/presentation/compras_providers.dart';
import '../../compras/presentation/purchase_detail_sheet.dart';
import '../../costos_operativos/presentation/operating_costs_providers.dart';
import '../../inventario/presentation/bodega_providers.dart';
import '../../ocr/data/product_alias_matcher.dart';
import '../../ventas/presentation/sale_liquidation_detail_sheet.dart';
import '../../ventas/presentation/ventas_providers.dart';

/// Opens the campaign-wide instant search sheet across all 7 AgroHoy modules.
Future<void> showGlobalSearchSheet(
  BuildContext context, {
  required Campana campaign,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => GlobalSearchSheet(campaign: campaign),
  );
}

class GlobalSearchSheet extends ConsumerStatefulWidget {
  const GlobalSearchSheet({super.key, required this.campaign});

  final Campana campaign;

  @override
  ConsumerState<GlobalSearchSheet> createState() => _GlobalSearchSheetState();
}

class _GlobalSearchSheetState extends ConsumerState<GlobalSearchSheet> {
  final _searchController = TextEditingController();
  String _rawQuery = '';

  static const int _maxPerSection = 5;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _clear() {
    _searchController.clear();
    setState(() => _rawQuery = '');
  }

  bool _matches(String normalizedQuery, Iterable<String?> fields) {
    if (normalizedQuery.isEmpty) return false;
    for (final field in fields) {
      if (field == null || field.isEmpty) continue;
      if (ProductAliasMatcher.normalize(field).contains(normalizedQuery)) {
        return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final campaign = widget.campaign;
    final campaignId = campaign.id;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final query = ProductAliasMatcher.normalize(_rawQuery);
    final height = MediaQuery.sizeOf(context).height * 0.88;

    final purchases =
        ref.watch(purchaseNotesStreamProvider(campaignId)).value ?? const [];
    final applications =
        ref
            .watch(
              applicationsStreamProvider((
                campaignId: campaignId,
                producerId: null,
                plotId: null,
                stageOrder: null,
                stageName: null,
              )),
            )
            .value ??
        const [];
    final catalog = ref.watch(catalogoStreamProvider('')).value ?? const [];
    final stockLayers =
        ref.watch(stockLayersProvider(campaignId)).value ?? const [];
    final liquidations =
        ref.watch(campaignLiquidationsProvider(campaignId)).value ?? const [];
    final cashSnapshot = ref.watch(cashLedgerSnapshotProvider(campaignId)).value;
    final operatingCosts =
        ref.watch(operatingCostEntriesProvider(campaignId)).value ?? const [];
    final plots = ref.watch(lotesStreamProvider('')).value ?? const [];
    final producers = ref.watch(productoresStreamProvider('')).value ?? const [];

    final stockByProduct = <String, int>{};
    for (final layer in stockLayers) {
      if (layer.cantidadDisponible > 0) {
        stockByProduct[layer.productoId] =
            (stockByProduct[layer.productoId] ?? 0) + layer.cantidadDisponible;
      }
    }

    final matchingPurchases = query.isEmpty
        ? const []
        : purchases
              .where(
                (p) => _matches(query, [
                  p.note.nroNota,
                  p.supplier.nombre,
                  p.note.fecha,
                  p.note.observaciones,
                  p.searchableText,
                ]),
              )
              .toList(growable: false);

    final matchingApps = query.isEmpty
        ? const []
        : applications
              .where(
                (a) => _matches(query, [
                  a.producerName,
                  a.plotName,
                  a.stageName,
                  a.date,
                  a.notes,
                  ...a.productNames,
                ]),
              )
              .toList(growable: false);

    final matchingCatalog = query.isEmpty
        ? const []
        : catalog
              .where(
                (c) => _matches(query, [
                  c.producto.nombreCanonico,
                  c.producto.categoria,
                  for (final alias in c.aliases) alias.alias,
                ]),
              )
              .toList(growable: false);

    final matchingLiquidations = query.isEmpty
        ? const []
        : liquidations
              .where(
                (l) => _matches(query, [
                  l.liquidation.industria,
                  l.liquidation.cliente,
                  l.liquidation.acopio,
                  l.liquidation.grano,
                  l.liquidation.fechaPago,
                  l.liquidation.observaciones,
                  for (final name in l.producerNames) name,
                ]),
              )
              .toList(growable: false);

    final cashEntries = cashSnapshot?.entries ?? const [];
    final matchingCash = query.isEmpty
        ? const []
        : cashEntries
              .where(
                (e) => _matches(query, [
                  e.description,
                  e.category.label,
                  e.partnerName,
                  e.date,
                ]),
              )
              .toList(growable: false);

    final matchingCosts = query.isEmpty
        ? const []
        : operatingCosts
              .where(
                (c) => _matches(query, [
                  c.detail,
                  c.kind.label,
                  c.reference,
                  c.thirdPartyName,
                  c.date,
                ]),
              )
              .toList(growable: false);

    final campaignPlots = plots
        .where((p) => p.campana.id == campaignId)
        .toList(growable: false);
    final plotCountByProducer = <String, int>{};
    final plotNamesByProducer = <String, List<String>>{};
    for (final p in campaignPlots) {
      plotCountByProducer[p.productor.id] =
          (plotCountByProducer[p.productor.id] ?? 0) + 1;
      (plotNamesByProducer[p.productor.id] ??= <String>[]).add(
        p.lote.nombreLote,
      );
    }
    final matchingProducers = query.isEmpty
        ? const []
        : producers
              .where(
                (prod) => _matches(query, [
                  prod.nombre,
                  prod.telefono,
                  ...(plotNamesByProducer[prod.id] ?? const <String>[]),
                ]),
              )
              .toList(growable: false);

    final totalResults =
        matchingPurchases.length +
        matchingApps.length +
        matchingCatalog.length +
        matchingLiquidations.length +
        matchingCash.length +
        matchingCosts.length +
        matchingProducers.length;

    void openAfterPop(VoidCallback action) {
      Navigator.of(context).pop();
      action();
    }

    final rootContext = Navigator.of(context).context;

    return SizedBox(
      height: height,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Buscar en ${campaign.nombre}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey<String>('global-search-input'),
                  controller: _searchController,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Proveedor, producto, productor, nota, lote...',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _rawQuery.isNotEmpty
                        ? IconButton(
                            tooltip: 'Limpiar búsqueda',
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            onPressed: _clear,
                            icon: const Icon(Icons.close_rounded),
                          )
                        : null,
                  ),
                  onChanged: (value) => setState(() => _rawQuery = value),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: query.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.manage_search_rounded,
                            size: 48,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Busca al instante en toda la campaña',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Compras, fumigadas, productos en bodega, ventas, '
                            'caja común, costos operativos y productores.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : totalResults == 0
                ? EmptyStateView(
                    icon: Icons.search_off_rounded,
                    title: 'Sin resultados',
                    message:
                        'No encontramos coincidencias para "${_rawQuery.trim()}" '
                        'en ${campaign.nombre}.',
                    action: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: _clear,
                      child: const Text('Limpiar búsqueda'),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    children: [
                      if (matchingPurchases.isNotEmpty) ...[
                        _buildSectionHeader(
                          'Compras',
                          matchingPurchases.length,
                        ),
                        const SizedBox(height: 6),
                        GroupedMenuCard(
                          items: [
                            for (final entry in matchingPurchases.take(
                              _maxPerSection,
                            ))
                              GroupedMenuItem(
                                icon: Icons.receipt_long_outlined,
                                title:
                                    'Nota ${entry.note.nroNota}'
                                    ' · ${entry.supplier.nombre}',
                                subtitle:
                                    '${entry.note.fecha} · Bs ${ScaledDecimal.format(entry.calculatedCents, scale: 2)}',
                                onTap: () => openAfterPop(() {
                                  if (rootContext.mounted) {
                                    showPurchaseDetailSheet(
                                      rootContext,
                                      summary: entry,
                                    );
                                  }
                                }),
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),
                      ],
                      if (matchingApps.isNotEmpty) ...[
                        _buildSectionHeader('Aplicaciones', matchingApps.length),
                        const SizedBox(height: 6),
                        GroupedMenuCard(
                          items: [
                            for (final entry in matchingApps.take(
                              _maxPerSection,
                            ))
                              GroupedMenuItem(
                                icon: Icons.agriculture_outlined,
                                title:
                                    '${entry.stageName} · ${entry.producerName}',
                                subtitle:
                                    '${entry.plotName} · ${entry.date}',
                                onTap: () => openAfterPop(() {
                                  if (rootContext.mounted) {
                                    showApplicationDetail(
                                      rootContext,
                                      entry.id,
                                    );
                                  }
                                }),
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),
                      ],
                      if (matchingCatalog.isNotEmpty) ...[
                        _buildSectionHeader(
                          'Productos / Bodega',
                          matchingCatalog.length,
                        ),
                        const SizedBox(height: 6),
                        GroupedMenuCard(
                          items: [
                            for (final entry in matchingCatalog.take(
                              _maxPerSection,
                            ))
                              GroupedMenuItem(
                                icon: Icons.inventory_2_outlined,
                                title: entry.producto.nombreCanonico,
                                subtitle:
                                    'Stock: ${ScaledDecimal.format(stockByProduct[entry.producto.id] ?? 0, scale: ScaledDecimal.quantityScale, trimTrailingZeros: true)} ${entry.producto.unidad}',
                                onTap: () => openAfterPop(() {
                                  if (rootContext.mounted) {
                                    GoRouter.of(rootContext).push(
                                      '/bodega?campanaId=${Uri.encodeQueryComponent(campaignId)}&tab=stock',
                                    );
                                  }
                                }),
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),
                      ],
                      if (matchingLiquidations.isNotEmpty) ...[
                        _buildSectionHeader(
                          'Ventas / Liquidaciones',
                          matchingLiquidations.length,
                        ),
                        const SizedBox(height: 6),
                        GroupedMenuCard(
                          items: [
                            for (final entry in matchingLiquidations.take(
                              _maxPerSection,
                            ))
                              GroupedMenuItem(
                                icon: Icons.local_shipping_outlined,
                                title: entry.liquidation.industria,
                                subtitle:
                                    '${entry.producerNames.join(', ')} · Bs ${ScaledDecimal.format(entry.liquidation.totalImpresoBs, scale: 2)}',
                                onTap: () => openAfterPop(() {
                                  if (rootContext.mounted) {
                                    showSaleLiquidationDetailSheet(
                                      rootContext,
                                      liquidationId: entry.liquidation.id,
                                      isCampaignClosed:
                                          campaign.estado ==
                                          CampanaEstados.cerrada,
                                      campaignPlots: campaignPlots,
                                    );
                                  }
                                }),
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),
                      ],
                      if (matchingCash.isNotEmpty) ...[
                        _buildSectionHeader('Caja Común', matchingCash.length),
                        const SizedBox(height: 6),
                        GroupedMenuCard(
                          items: [
                            for (final entry in matchingCash.take(
                              _maxPerSection,
                            ))
                              GroupedMenuItem(
                                icon: Icons.account_balance_wallet_outlined,
                                title: entry.description,
                                subtitle:
                                    '${entry.date} · ${entry.category.label} · Bs ${ScaledDecimal.format(entry.signedCents, scale: 2)}',
                                onTap: () => openAfterPop(() {
                                  if (rootContext.mounted) {
                                    GoRouter.of(rootContext).push(
                                      '/inicio/caja?campanaId=${Uri.encodeQueryComponent(campaignId)}',
                                    );
                                  }
                                }),
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),
                      ],
                      if (matchingCosts.isNotEmpty) ...[
                        _buildSectionHeader(
                          'Costos Operativos',
                          matchingCosts.length,
                        ),
                        const SizedBox(height: 6),
                        GroupedMenuCard(
                          items: [
                            for (final entry in matchingCosts.take(
                              _maxPerSection,
                            ))
                              GroupedMenuItem(
                                icon: Icons.construction_outlined,
                                title: entry.detail,
                                subtitle:
                                    '${entry.date} · ${entry.kind.label} · Bs ${ScaledDecimal.format(entry.amountCents, scale: 2)}',
                                onTap: () => openAfterPop(() {
                                  if (rootContext.mounted) {
                                    GoRouter.of(rootContext).push(
                                      '/inicio/costos?campanaId=${Uri.encodeQueryComponent(campaignId)}',
                                    );
                                  }
                                }),
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),
                      ],
                      if (matchingProducers.isNotEmpty) ...[
                        _buildSectionHeader(
                          'Productores y Lotes',
                          matchingProducers.length,
                        ),
                        const SizedBox(height: 6),
                        GroupedMenuCard(
                          items: [
                            for (final prod in matchingProducers.take(
                              _maxPerSection,
                            ))
                              GroupedMenuItem(
                                icon: Icons.person_outline_rounded,
                                title: prod.nombre,
                                subtitle:
                                    '${plotCountByProducer[prod.id] ?? 0} lote(s)'
                                    '${(prod.telefono ?? '').trim().isNotEmpty ? ' · Tel: ${prod.telefono!.trim()}' : ''}',
                                onTap: () => openAfterPop(() {
                                  if (rootContext.mounted) {
                                    GoRouter.of(rootContext).push(
                                      '/productores/${Uri.encodeComponent(prod.id)}?campanaId=${Uri.encodeQueryComponent(campaignId)}',
                                    );
                                  }
                                }),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title, int total) {
    final label = total > _maxPerSection
        ? '$title ($_maxPerSection de $total)'
        : '$title ($total)';
    return SectionHeader(title: label);
  }
}
