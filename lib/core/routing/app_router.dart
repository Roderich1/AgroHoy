import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/aplicaciones/presentation/aplicaciones_page.dart';
import '../../features/apuntes/presentation/field_notes_inbox_page.dart';
import '../../features/caja_comun/presentation/cash_ledger_page.dart';
import '../../features/campanas/presentation/producer_notebook_page.dart';
import '../../features/campanas/presentation/productores_hub_page.dart';
import '../../features/catalogo/presentation/catalogo_page.dart';
import '../../features/compras/presentation/compras_page.dart';
import '../../features/conciliacion/presentation/campaign_closing_hub_page.dart';
import '../../features/conciliacion/presentation/cuadre_home_page.dart';
import '../../features/costos_operativos/presentation/operating_costs_page.dart';
import '../../features/exportacion/presentation/export_backup_page.dart';
import '../../features/inventario/presentation/bodega_page.dart';
import '../../features/sincronizacion/presentation/sync_diagnostics_page.dart';
import '../../features/ventas/presentation/ventas_page.dart';
import 'app_shell.dart';

/// Stable application router provider for MaterialApp.router.
final routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    initialLocation: '/inicio',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/inicio',
                builder: (context, state) => const CuadreHomePage(),
                routes: [
                  GoRoute(
                    path: 'ventas',
                    builder: (context, state) => VentasPage(
                      initialCampaignId:
                          state.uri.queryParameters['campanaId'],
                      scanRequestToken:
                          state.uri.queryParameters['openScans'],
                    ),
                  ),
                  GoRoute(
                    path: 'exportar',
                    builder: (context, state) => ExportBackupPage(
                      initialCampaignId:
                          state.uri.queryParameters['campanaId'],
                    ),
                  ),
                  GoRoute(
                    path: 'costos',
                    builder: (context, state) => OperatingCostsPage(
                      initialCampaignId:
                          state.uri.queryParameters['campanaId'],
                    ),
                  ),
                  GoRoute(
                    path: 'caja',
                    builder: (context, state) => CashLedgerPage(
                      initialCampaignId:
                          state.uri.queryParameters['campanaId'],
                    ),
                  ),
                  GoRoute(
                    path: 'apuntes',
                    builder: (context, state) => FieldNotesInboxPage(
                      initialCampaignId:
                          state.uri.queryParameters['campanaId'],
                    ),
                  ),
                  GoRoute(
                    path: 'cierre',
                    builder: (context, state) => CampaignClosingHubPage(
                      initialCampaignId:
                          state.uri.queryParameters['campanaId'],
                    ),
                  ),
                  GoRoute(
                    path: 'sincronizacion',
                    builder: (context, state) => const SyncDiagnosticsPage(),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/compras',
                builder: (context, state) => ComprasPage(
                  initialCampaignId: state.uri.queryParameters['campanaId'],
                  initialTab: state.uri.queryParameters['tab'],
                  scanRequestToken: state.uri.queryParameters['openScans'],
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/aplicaciones',
                builder: (context, state) => const AplicacionesPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/bodega',
                builder: (context, state) => BodegaPage(
                  initialCampaignId: state.uri.queryParameters['campanaId'],
                  initialTab: state.uri.queryParameters['tab'],
                ),
                routes: [
                  GoRoute(
                    path: 'catalogo',
                    builder: (context, state) => const CatalogoPage(),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/productores',
                builder: (context, state) => const ProductoresHubPage(),
                routes: [
                  GoRoute(
                    path: ':producerId',
                    builder: (context, state) => ProducerNotebookPage(
                      producerId: state.pathParameters['producerId']!,
                      initialCampaignId:
                          state.uri.queryParameters['campanaId'],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );

  ref.onDispose(router.dispose);
  return router;
});
