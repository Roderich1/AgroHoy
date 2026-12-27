import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/sincronizacion/data/in_memory_remote_sync_gateway.dart';
import 'package:agrohoy/features/sincronizacion/presentation/sync_providers.dart';
import 'package:agrohoy/features/sincronizacion/presentation/sync_status_banner.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const narrowSize = Size(360, 800);

  Future<void> disposeAppAndDb(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(db.close);
    tester.view.reset();
  }

  testWidgets(
    'SyncStatusBanner shows pending count offline and transitions to Sincronizado on sync at 360px',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      final gateway = InMemoryRemoteSyncGateway(reachable: true);

      try {
        await tester.runAsync(() async {
          await CampanasRepository(db).createCampana(
            nombre: 'Invierno 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
        });

        tester.view.physicalSize = narrowSize;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              remoteSyncGatewayProvider.overrideWithValue(gateway),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const Scaffold(body: SyncStatusBanner()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Sin conexión · 7 cambios pendientes'), findsOneWidget);
        await tester.tap(find.text('Sincronizar'));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(find.text('Sincronizado'), findsOneWidget);
        expect(gateway.countOf('campanas'), 1);
      } finally {
        await disposeAppAndDb(tester, db);
      }
    },
  );
}
