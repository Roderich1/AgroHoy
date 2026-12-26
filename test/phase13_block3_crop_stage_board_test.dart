import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/aplicaciones/presentation/aplicaciones_page.dart';
import 'package:agrohoy/features/aplicaciones/presentation/clone_application_sheet.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'CropStageBoard shows 2/3 applied, opens CloneApplicationSheet preselected for pending plot, and switches to Lista at 360px',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          final campaigns = CampanasRepository(db);
          final campId = await campaigns.createCampana(
            nombre: 'Invierno 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final ana = await campaigns.createProductor(nombre: 'Ana');
          final beto = await campaigns.createProductor(nombre: 'Beto');
          final carlos = await campaigns.createProductor(nombre: 'Carlos');
          final plotAna = await campaigns.createLote(
            campanaId: campId,
            productorId: ana,
            nombreLote: 'Lote Ana',
            hectareasScale2: 2000,
          );
          final plotBeto = await campaigns.createLote(
            campanaId: campId,
            productorId: beto,
            nombreLote: 'Lote Beto',
            hectareasScale2: 1500,
          );
          await campaigns.createLote(
            campanaId: campId,
            productorId: carlos,
            nombreLote: 'Lote Carlos',
            hectareasScale2: 3000,
          );

          final prodId = await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Glifosato 480',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          final compras = ComprasRepository(db);
          final supplierId = await compras.createSupplier(name: 'Prov');
          await compras.createPurchase(
            PurchaseDraft(
              campaignId: campId,
              supplierId: supplierId,
              number: 'NV-1',
              date: '2026-05-02',
              declaredCents: 1000000,
              lines: [
                PurchaseLineDraft(
                  productId: prodId,
                  quantity: 1000000, // 100 L
                  unitPriceOriginal: 1000000, // 100.00 Bs/L
                ),
              ],
            ),
          );

          final apps = AplicacionesRepository(db);
          await apps.createApplication(
            ApplicationDraft(
              campaignId: campId,
              plotId: plotAna,
              date: '2026-05-10',
              stageOrder: 1,
              stageName: 'Herbicida',
              area: 2000,
              items: [
                ApplicationItemDraft(
                  productId: prodId,
                  mode: ApplicationCalculationModes.dosisHa,
                  value: 1000000, // 1 L/ha
                ),
              ],
            ),
          );
          await apps.createApplication(
            ApplicationDraft(
              campaignId: campId,
              plotId: plotBeto,
              date: '2026-05-11',
              stageOrder: 1,
              stageName: 'Herbicida',
              area: 1500,
              items: [
                ApplicationItemDraft(
                  productId: prodId,
                  mode: ApplicationCalculationModes.dosisHa,
                  value: 1000000,
                ),
              ],
            ),
          );
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const AplicacionesPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Por etapa'), findsOneWidget);
        expect(find.text('Lista'), findsOneWidget);
        expect(find.text('Herbicida (2/3)'), findsOneWidget);
        expect(find.text('Aplicado'), findsNWidgets(2));
        expect(find.text('Falta cargar'), findsOneWidget);

        final copyBtn = find.textContaining('Copiar mezcla de');
        expect(copyBtn, findsOneWidget);
        await tester.scrollUntilVisible(
          copyBtn,
          120,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.tap(copyBtn);
        await tester.pumpAndSettle();

        expect(find.byType(CloneApplicationSheet), findsOneWidget);
        final carlosTile = find.descendant(
          of: find.byType(CloneApplicationSheet),
          matching: find.ancestor(
            of: find.textContaining('Lote Carlos'),
            matching: find.byType(CheckboxListTile),
          ),
        );
        expect(carlosTile, findsOneWidget);
        expect(tester.widget<CheckboxListTile>(carlosTile).value, isTrue);
        Navigator.of(tester.element(find.byType(CloneApplicationSheet))).pop();
        await tester.pumpAndSettle();

        // Check Siembra / Inoc. chip
        await tester.tap(find.text('Siembra / Inoc. (0/3)'));
        await tester.pumpAndSettle();
        expect(find.text('Falta cargar'), findsNWidgets(3));

        // Switch to Lista mode
        await tester.tap(find.text('Lista'));
        await tester.pumpAndSettle();
        expect(find.text('Nueva aplicación'), findsOneWidget);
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
