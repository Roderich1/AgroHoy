import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_semantic_colors.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/core/theme/theme_mode_provider.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/main.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const narrowSize = Size(360, 800);

  Finder navLabel(String label) => find.descendant(
    of: find.byType(NavigationBar),
    matching: find.byTooltip(label),
  );

  Future<void> disposeAppAndDb(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(db.close);
    tester.view.reset();
  }

  test(
    'AppTheme light and dark define cobalt/slate palette and AppSemanticColors',
    () {
      final light = AppTheme.light();
      final dark = AppTheme.dark();

      expect(light.colorScheme.primary, const Color(0xFF1E4E8C));
      expect(light.colorScheme.surface, const Color(0xFFF1F5F9));
      expect(light.colorScheme.onSurface, const Color(0xFF111827));
      expect(light.colorScheme.surfaceContainerHigh, const Color(0xFFE8EEF5));
      expect(light.colorScheme.outlineVariant, const Color(0xFFE2E8F0));
      expect(light.colorScheme.outline, const Color(0xFF7E8FA3));
      expect(light.colorScheme.onSurfaceVariant, const Color(0xFF475569));
      expect(
        light.colorScheme.surfaceContainerLowest,
        const Color(0xFFFFFFFF),
      );
      expect(light.scaffoldBackgroundColor, const Color(0xFFF1F5F9));
      expect(
        light.appBarTheme.backgroundColor,
        const Color(0xFFFFFFFF),
      );
      expect(light.bottomSheetTheme.showDragHandle, isTrue);
      expect(light.navigationBarTheme.height, 60);
      expect(
        light.navigationBarTheme.labelBehavior,
        NavigationDestinationLabelBehavior.alwaysHide,
      );

      expect(dark.colorScheme.primary, const Color(0xFF60A5FA));
      expect(dark.colorScheme.surface, const Color(0xFF090F1A));
      expect(dark.colorScheme.surfaceContainerHigh, const Color(0xFF1E2C45));
      expect(dark.colorScheme.outlineVariant, const Color(0xFF243247));
      expect(dark.colorScheme.outline, const Color(0xFF64748B));
      expect(
        dark.colorScheme.surfaceContainerLowest,
        const Color(0xFF121B2E),
      );
      expect(dark.scaffoldBackgroundColor, const Color(0xFF090F1A));
      expect(
        dark.appBarTheme.backgroundColor,
        const Color(0xFF121B2E),
      );
      expect(dark.bottomSheetTheme.showDragHandle, isTrue);

      final lightSemantic = light.extension<AppSemanticColors>();
      final darkSemantic = dark.extension<AppSemanticColors>();
      expect(lightSemantic, AppSemanticColors.light);
      expect(darkSemantic, AppSemanticColors.dark);

      final copied = lightSemantic!.copyWith(
        successFg: const Color(0xFF000000),
      );
      expect(copied.successFg, const Color(0xFF000000));
      expect(copied.dangerFg, AppSemanticColors.light.dangerFg);

      final lerped = lightSemantic.lerp(darkSemantic, 1.0);
      expect(lerped.successBg, darkSemantic!.successBg);
      expect(lerped.dangerFg, darkSemantic.dangerFg);
    },
  );

  testWidgets(
    'AppTheme.moneyHeroStyle exposes 28sp bold tabular figures',
    (WidgetTester tester) async {
      late TextStyle heroStyle;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) {
              heroStyle = AppTheme.moneyHeroStyle(context);
              return Text('Bs 1,234.56', style: heroStyle);
            },
          ),
        ),
      );
      expect(heroStyle.fontSize, 28);
      expect(heroStyle.fontWeight, FontWeight.w700);
      expect(heroStyle.letterSpacing, -0.5);
      expect(
        heroStyle.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
    },
  );

  testWidgets(
    'ThemeModeNotifier cycles system -> light -> dark -> system from CuadreHomePage',
    (WidgetTester tester) async {
      final tempDir = Directory.systemTemp.createTempSync('agrohoy_theme_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final db = AppDatabase(NativeDatabase.memory());
      try {
        tester.view.physicalSize = narrowSize;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              themeModeSupportDirProvider.overrideWithValue(
                () async => tempDir,
              ),
            ],
            child: const AgroHoyApp(),
          ),
        );
        await tester.pumpAndSettle();

        MaterialApp readMaterialApp() =>
            tester.widget<MaterialApp>(find.byType(MaterialApp));

        expect(readMaterialApp().themeMode, ThemeMode.system);

        final toggleFinder = find.byKey(
          const ValueKey<String>('theme-mode-toggle'),
        );
        expect(toggleFinder, findsOneWidget);
        expect(tester.getSize(toggleFinder).height, greaterThanOrEqualTo(48));
        expect(tester.getSize(toggleFinder).width, greaterThanOrEqualTo(48));

        // 1) system -> light
        await tester.tap(toggleFinder);
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pumpAndSettle();
        expect(readMaterialApp().themeMode, ThemeMode.light);

        // 2) light -> dark
        await tester.tap(toggleFinder);
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pumpAndSettle();
        expect(readMaterialApp().themeMode, ThemeMode.dark);

        // 3) dark -> system
        await tester.tap(toggleFinder);
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(readMaterialApp().themeMode, ThemeMode.system);

        final container = ProviderScope.containerOf(
          tester.element(find.byType(AgroHoyApp)),
        );
        await tester.runAsync(
          () => container
              .read(themeModeProvider.notifier)
              .pendingPersistence
              .timeout(const Duration(seconds: 2)),
        );

        final savedFile = File('${tempDir.path}/theme_mode.txt');
        expect(savedFile.existsSync(), isTrue);
        expect(savedFile.readAsStringSync().trim(), 'system');
      } finally {
        final container = ProviderScope.containerOf(
          tester.element(find.byType(AgroHoyApp)),
        );
        await tester.runAsync(
          () => container.read(themeModeProvider.notifier).pendingPersistence,
        );
        await disposeAppAndDb(tester, db);
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      }
    },
  );

  testWidgets(
    '360px smoke render passes in both light and dark modes across primary tabs without overflows',
    (WidgetTester tester) async {
      final tempDir = Directory.systemTemp.createTempSync('agrohoy_smoke_th_');
      final db = AppDatabase(NativeDatabase.memory());
      try {
        await tester.runAsync(() async {
          final campId = await CampanasRepository(db).createCampana(
            nombre: 'Invierno 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final prodId = await CampanasRepository(db).createProductor(
            nombre: 'Carlos Mendoza',
          );
          await CampanasRepository(db).createLote(
            campanaId: campId,
            productorId: prodId,
            nombreLote: 'Lote Principal',
            hectareasScale2: 2000,
          );
          await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Glifosato 480 SL',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
        });

        tester.view.physicalSize = narrowSize;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              themeModeSupportDirProvider.overrideWithValue(
                () async => tempDir,
              ),
            ],
            child: const AgroHoyApp(),
          ),
        );
        await tester.pumpAndSettle();

        final toggleFinder = find.byKey(
          const ValueKey<String>('theme-mode-toggle'),
        );

        // Light mode pass: Inicio -> Compras -> Bodega
        await tester.tap(toggleFinder);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.tap(navLabel('Compras'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.tap(navLabel('Bodega'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Dark mode pass: Inicio -> Compras -> Bodega
        await tester.tap(navLabel('Inicio'));
        await tester.pumpAndSettle();
        await tester.tap(toggleFinder);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.tap(navLabel('Compras'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.tap(navLabel('Bodega'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      } finally {
        final container = ProviderScope.containerOf(
          tester.element(find.byType(AgroHoyApp)),
        );
        await tester.runAsync(
          () => container.read(themeModeProvider.notifier).pendingPersistence,
        );
        await disposeAppAndDb(tester, db);
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      }
    },
  );
}
