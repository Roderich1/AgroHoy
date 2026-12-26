import 'dart:convert';
import 'dart:typed_data';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_semantic_colors.dart';
import 'package:agrohoy/features/compras/presentation/compras_page.dart';
import 'package:agrohoy/features/ocr/data/scan_queue_repository.dart';
import 'package:agrohoy/features/ocr/domain/scan_extraction.dart';
import 'package:agrohoy/features/ocr/presentation/scan_review_evidence.dart';
import 'package:agrohoy/features/ventas/presentation/ventas_page.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;

void main() {
  for (final kind in ['purchase', 'grain']) {
    testWidgets(
      'opens editable queued OCR evidence for $kind without posting',
      (tester) async {
        final db = AppDatabase(NativeDatabase.memory());
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        try {
          await tester.runAsync(() async {
            await db
                .into(db.campanas)
                .insert(
                  CampanasCompanion.insert(
                    id: 'campaign',
                    nombre: 'Fixture',
                    fechaInicio: '2026-12-01',
                  ),
                );
            final queue = ScanQueueRepository(db);
            final jpeg = Uint8List.fromList(
              image.encodeJpg(image.Image(width: 8, height: 8)),
            );
            await queue.enqueue(
              campaignId: 'campaign',
              kind: kind,
              pages: [ScanPageInput(jpeg, List.filled(64, 'a').join())],
            );
            final job = (await queue.claimNext())!;
            await queue.complete(
              job,
              jsonEncode({
                'kind': kind,
                'header': {
                  for (final key in ScanExtraction.headerKeys) key: null,
                  'number': 'OCR-123',
                  'industry': 'Industria de prueba',
                  'currency': 'BOB',
                  'date': '2026-12-18',
                  'total': '50.00',
                },
                'lines': [
                  {
                    for (final key in ScanExtraction.lineKeys) key: null,
                    'label': 'Insumo',
                    'quantity': '2',
                    'unitPrice': '25',
                    'subtotal': '50.00',
                    'guide': 'G-10',
                    'netWeight': '2000',
                    'liquidWeight': '2000',
                  },
                ],
                'uncertain': ['header.total'],
              }),
            );
          });
          await tester.pumpWidget(
            ProviderScope(
              overrides: [appDatabaseProvider.overrideWithValue(db)],
              child: MaterialApp(
                home: kind == 'purchase'
                    ? const ComprasPage()
                    : const VentasPage(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byTooltip(
              kind == 'purchase'
                  ? 'Escanear nota'
                  : 'Escanear liquidación de grano',
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Listo para revisar'));
          await tester.pumpAndSettle();
          expect(find.byType(ScanReviewEvidence), findsOneWidget);
          expect(find.textContaining('Total impreso'), findsWidgets);
          if (kind == 'purchase') {
            final warning = find.ancestor(
              of: find.text('Total impreso: Lectura incierta'),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is ColoredBox &&
                    widget.color == AppSemanticColors.light.warningBg,
              ),
            );
            expect(warning, findsOneWidget);
          }
          expect(
            find.text(kind == 'purchase' ? 'OCR-123' : 'Industria de prueba'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          await tester.runAsync(() async {
            expect(await db.select(db.notasCompra).get(), isEmpty);
            expect(await db.select(db.liquidacionesVenta).get(), isEmpty);
            expect(await db.select(db.movimientosKardex).get(), isEmpty);
          });
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await tester.runAsync(db.close);
        }
      },
    );
  }
}
