import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/ocr/domain/invoice_scanner_models.dart';
import 'package:agrohoy/features/ocr/presentation/ocr_review_sheet.dart';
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

  testWidgets(
    'OcrReviewSheet matches fuzzy alias, allows manual edit, and supports offline fallback at 360px',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          final catalogo = CatalogoRepository(db);
          final prodId = await catalogo.createProducto(
            nombreCanonico: 'Glifosato 480 SL',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          await catalogo.createAlias(
            productoId: prodId,
            alias: 'Roundup Full II',
          );
        });

        tester.view.physicalSize = narrowSize;
        tester.view.devicePixelRatio = 1.0;

        OcrReviewedPurchase? confirmedOnline;
        OcrReviewedPurchase? confirmedOffline;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => Column(
                    children: [
                      ElevatedButton(
                        onPressed: () async {
                          confirmedOnline = await showOcrReviewSheet(
                            context,
                            photoName: 'nota_101.jpg',
                            draft: const ScannedInvoiceDraft(
                              kind: InvoiceScanDocumentKind.purchaseNote,
                              documentNumber: 'NV-101',
                              isoDate: '2026-05-04',
                              declaredTotalCents: 160000,
                              lines: <ScannedInvoiceLine>[
                                ScannedInvoiceLine(
                                  rawProductName: 'Rounup Full II',
                                  quantityScale4: 200000,
                                  unitPriceScale4: 800000,
                                ),
                              ],
                            ),
                          );
                        },
                        child: const Text('Abrir OCR online'),
                      ),
                      ElevatedButton(
                        onPressed: () async {
                          confirmedOffline = await showOcrReviewSheet(
                            context,
                            photoName: 'nota_offline.jpg',
                            draft: const ScannedInvoiceDraft(
                              kind: InvoiceScanDocumentKind.purchaseNote,
                              isOfflineFallback: true,
                              notice:
                                  'Sin conexión: completa los datos manualmente.',
                            ),
                          );
                        },
                        child: const Text('Abrir OCR offline'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Abrir OCR online'));
        await tester.pumpAndSettle();

        expect(find.text('Revisión de lectura OCR'), findsOneWidget);
        expect(find.text('Glifosato 480 SL'), findsOneWidget);
        expect(find.textContaining('(alias)'), findsOneWidget);

        await tester.tap(find.text('Aplicar borrador'));
        await tester.pumpAndSettle();

        expect(confirmedOnline, isNotNull);
        expect(confirmedOnline!.documentNumber, 'NV-101');
        expect(confirmedOnline!.lines, hasLength(1));
        expect(confirmedOnline!.lines.single.product?.nombreCanonico, 'Glifosato 480 SL');

        await tester.tap(find.text('Abrir OCR offline'));
        await tester.pumpAndSettle();
        expect(find.text('Continuar en modo manual'), findsOneWidget);

        await tester.tap(find.text('Continuar en modo manual'));
        await tester.pumpAndSettle();
        expect(confirmedOffline?.isOfflineFallback, isTrue);
      } finally {
        await disposeAppAndDb(tester, db);
      }
    },
  );
}
