import 'dart:convert';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/sincronizacion/data/scoped_cloud_sync_service.dart';
import 'package:agrohoy/features/sincronizacion/domain/cloud_sync_gateway.dart';
import 'package:agrohoy/features/sincronizacion/domain/sync_models.dart';
import 'package:agrohoy/features/sincronizacion/presentation/cloud_sync_runtime.dart';
import 'package:agrohoy/features/sincronizacion/presentation/sync_diagnostics_page.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/in_memory_cloud_sync_relay.dart';

const _org = '10000000-0000-4000-8000-000000000001';
const _user = '30000000-0000-4000-8000-000000000001';
const _publishable = 'sb_publishable_test_fixture_key';

String _fakeJwt(String sub) => [
  base64Url.encode(utf8.encode('{"alg":"HS256"}')).replaceAll('=', ''),
  base64Url
      .encode(utf8.encode(jsonEncode({'role': 'authenticated', 'sub': sub})))
      .replaceAll('=', ''),
  'fixture_sig',
].join('.');

void main() {
  for (final (modeName, themeBuilder) in [
    ('light', AppTheme.light),
    ('dark', AppTheme.dark),
  ]) {
    testWidgets(
      'SyncDiagnosticsPage works offline, configures session in memory, binds campaign, syncs, resolves conflict, and signs out at 360px ($modeName)',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        final db = AppDatabase(NativeDatabase.memory());
        final relay = InMemoryCloudSyncRelay();

        late String campaignId;
        try {
          await tester.runAsync(() async {
            campaignId = await CampanasRepository(db).createCampana(
              nombre: 'Invierno 2026',
              estado: CampanaEstados.activa,
              fechaInicio: '2026-05-01',
            );
            final scope = CloudSyncScope(
              organizationId: _org,
              campaignId: campaignId,
            );
            relay.addMember(scope, _user, CloudSyncRole.operador);
            await SyncScopeStore(db).logConflict(
              scope: scope,
              table: 'lotes_stock',
              recordId: AppDatabase.newId(),
              kind: SyncConflictKind.oversoldLot.name,
              detail: 'Faltante detectado de 20 L en cierre concurrente.',
            );
          });

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(db),
                cloudSyncGatewayFactoryProvider.overrideWithValue(
                  (session, scope) =>
                      relay.gatewayFor(scope: scope, userId: session.accountId),
                ),
              ],
              child: MaterialApp(
                theme: themeBuilder(),
                home: const SyncDiagnosticsPage(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Default offline state before configuring session.
          expect(find.text('Solo en este teléfono'), findsOneWidget);
          expect(find.text('Configurar sincronización en nube'), findsOneWidget);
          expect(find.text('Stock excedido'), findsOneWidget);

          // Open session configuration dialog & fill in memory.
          await tester.tap(find.text('Configurar sincronización en nube'));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.widgetWithText(TextField, 'Origen HTTPS de Supabase'),
            'https://sync.example.invalid',
          );
          await tester.enterText(
            find.widgetWithText(TextField, 'Publishable Key'),
            _publishable,
          );
          await tester.enterText(
            find.widgetWithText(TextField, 'ID de organización (UUID)'),
            _org,
          );
          await tester.enterText(
            find.widgetWithText(TextField, 'Token JWT de sesión'),
            _fakeJwt(_user),
          );
          await tester.ensureVisible(find.text('Guardar en memoria'));
          await tester.tap(find.text('Guardar en memoria'));
          await tester.pumpAndSettle();

          expect(find.text('Sin campaña vinculada'), findsOneWidget);

          // Bind campaign explicitly.
          await tester.ensureVisible(find.text('Vincular campaña'));
          await tester.tap(find.text('Vincular campaña'));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pumpAndSettle();

          // Sync now -> Sincronizado.
          await tester.ensureVisible(find.text('Sincronizar ahora'));
          await tester.tap(find.text('Sincronizar ahora'));
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await tester.pumpAndSettle();

          final listScroll = find.byType(Scrollable).first;
          await tester.scrollUntilVisible(
            find.text('Sincronizado'),
            -140,
            scrollable: listScroll,
          );
          expect(find.text('Sincronizado'), findsOneWidget);
          expect(relay.recordCount(
            CloudSyncScope(organizationId: _org, campaignId: campaignId),
            'campanas',
          ), 1);

          // Resolve persisted conflict.
          await tester.scrollUntilVisible(
            find.text('Marcar como revisado'),
            140,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.ensureVisible(find.text('Marcar como revisado'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Marcar como revisado'));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pumpAndSettle();
          expect(
            find.text('No hay conflictos pendientes de revisión.'),
            findsOneWidget,
          );

          // Sign out wipes session from memory.
          await tester.scrollUntilVisible(
            find.text('Cerrar sesión nube'),
            -140,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.ensureVisible(find.text('Cerrar sesión nube'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Cerrar sesión nube'));
          await tester.pumpAndSettle();
          expect(find.text('Solo en este teléfono'), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await tester.runAsync(db.close);
          tester.view.reset();
        }
      },
    );
  }
}
