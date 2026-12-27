import 'dart:async';
import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/platform/field_platform_bridge.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/core/utils/decimal_expression_evaluator.dart';
import 'package:agrohoy/core/widgets/field_decimal_input.dart';
import 'package:agrohoy/features/aplicaciones/presentation/application_form_sheet.dart';
import 'package:agrohoy/features/apuntes/domain/voice_extraction.dart';
import 'package:agrohoy/features/apuntes/domain/voice_prefill_resolver.dart';
import 'package:agrohoy/features/apuntes/presentation/quick_note_sheet.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/caja_comun/presentation/cash_ledger_page.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/campanas/presentation/productores_hub_page.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/data/third_party_payments_repository.dart';
import 'package:agrohoy/features/compras/presentation/purchase_detail_sheet.dart';
import 'package:agrohoy/features/compras/presentation/purchase_form_sheet.dart';
import 'package:agrohoy/features/compras/presentation/supplier_management_sheet.dart';
import 'package:agrohoy/features/conciliacion/presentation/cuadre_home_page.dart';
import 'package:agrohoy/features/conciliacion/presentation/global_search_sheet.dart';
import 'package:agrohoy/features/exportacion/data/file_share_service.dart';
import 'package:agrohoy/features/exportacion/data/pdf_export_service.dart';
import 'package:agrohoy/features/exportacion/presentation/exportacion_providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

final class _RecordingBridge implements FieldPlatformBridge {
  final List<String> dialedPhones = <String>[];
  final List<({String phone, String? message})> whatsAppCalls =
      <({String phone, String? message})>[];
  bool dialResult = true;
  bool whatsAppResult = true;

  final _sharedCtrl = StreamController<List<String>>.broadcast();
  final _shortcutCtrl = StreamController<String>.broadcast();
  final _networkCtrl = StreamController<void>.broadcast();

  @override
  Stream<List<String>> get onSharedImages => _sharedCtrl.stream;

  @override
  Stream<String> get onShortcutAction => _shortcutCtrl.stream;

  @override
  Stream<void> get onNetworkAvailable => _networkCtrl.stream;

  @override
  Future<List<String>> consumeInitialSharedImages() async => const <String>[];

  @override
  Future<String?> consumeInitialShortcutAction() async => null;

  @override
  Future<List<String>> scanDocument({int maxPages = 10}) async =>
      const <String>[];

  @override
  Future<void> startVoiceRecording() async {}

  @override
  Future<RecordedVoiceClip?> stopVoiceRecording() async => null;

  @override
  Future<void> cancelVoiceRecording() async {}

  @override
  Future<bool> dialPhone(String phone) async {
    dialedPhones.add(phone);
    return dialResult;
  }

  @override
  Future<bool> openWhatsApp(String phone, {String? message}) async {
    whatsAppCalls.add((phone: phone, message: message));
    return whatsAppResult;
  }

  @override
  Future<bool> requestNotificationPermission() async => false;

  @override
  Future<bool> showLocalNotification({
    required int id,
    required String title,
    required String body,
    String? action,
  }) async => false;

  @override
  Future<bool> updateHomeWidget(HomeWidgetSnapshot snapshot) async => false;

  @override
  void dispose() {
    unawaited(_sharedCtrl.close());
    unawaited(_shortcutCtrl.close());
    unawaited(_networkCtrl.close());
  }
}

final class _FakeFileShareService implements FileShareService {
  final List<String> sharedPaths = <String>[];
  final List<String?> sharedSubjects = <String?>[];

  @override
  Future<void> shareFile(
    String filePath, {
    String? subject,
    String? text,
  }) async {
    sharedPaths.add(filePath);
    sharedSubjects.add(subject);
  }

  @override
  Future<void> shareText(String text, {String? subject}) async {}
}

final class _SyncPdfExportService extends PdfExportService {
  _SyncPdfExportService(this._dir);

  final Directory _dir;

  @override
  Future<File> exportCashMovementReceiptPdfFile({
    required String campaignName,
    required CashLedgerEntry entry,
    String? generatedDateIso,
  }) async {
    final file = File(
      '${_dir.path}${Platform.pathSeparator}comprobante_caja_${entry.date}.pdf',
    );
    file.writeAsBytesSync(<int>[0x25, 0x50, 0x44, 0x46], flush: true);
    return file;
  }
}

void _setCompactViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> _settleShort(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
}

Future<void> _disposeApp(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await _settleShort(tester);
  await tester.runAsync(db.close);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DecimalExpressionEvaluator & FieldDecimalInput', () {
    test('evaluates exact BigInt rational expressions and rejects invalid', () {
      expect(evaluateDecimalExpression('4*20'), '80');
      expect(evaluateDecimalExpression('120+85'), '205');
      expect(evaluateDecimalExpression('45*6.96'), '313.2');
      expect(evaluateDecimalExpression('45*6.96', useComma: true), '313,2');
      expect(evaluateDecimalExpression('10+2*5'), '20');
      expect(evaluateDecimalExpression('(10+2)*5'), '60');
      expect(evaluateDecimalExpression('100/4'), '25');
      expect(evaluateDecimalExpression('10×3÷2'), '15');
      expect(evaluateDecimalExpression('10/0'), isNull);
      expect(evaluateDecimalExpression('12.50'), isNull);
      expect(evaluateDecimalExpression('1.484,82'), isNull);
      expect(evaluateDecimalExpression('5-12'), isNull);
      expect(evaluateDecimalExpression('1000000000000*2'), isNull);
    });

    testWidgets(
      'renders = <resultado> chip and evaluates on tap and submit',
      timeout: const Timeout(Duration(seconds: 30)),
      (tester) async {
        _setCompactViewport(tester);
        final controller = TextEditingController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: FieldDecimalInput(
                  controller: controller,
                  showDecimalKey: true,
                  decoration: const InputDecoration(labelText: 'Cantidad'),
                ),
              ),
            ),
          ),
        );

        await tester.enterText(find.byType(TextFormField), '4*20');
        await tester.pump();

        expect(find.text('= 80'), findsOneWidget);
        final chip = find.byType(ActionChip);
        expect(tester.getSize(chip).height, greaterThanOrEqualTo(48));

        await tester.tap(chip);
        await tester.pump();
        expect(controller.text, '80');
        expect(find.text('= 80'), findsNothing);

        await tester.enterText(find.byType(TextFormField), '10+2*5');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(controller.text, '20');
      },
    );
  });

  group('VoicePrefillResolver & deep prefill from QuickNoteSheet', () {
    test('extractQuantityNumber parses field quantities conservatively', () {
      expect(VoicePrefillResolver.extractQuantityNumber('40 litros'), '40');
      expect(VoicePrefillResolver.extractQuantityNumber('2,5 L'), '2.5');
      expect(VoicePrefillResolver.extractQuantityNumber('15 kg'), '15');
      expect(VoicePrefillResolver.extractQuantityNumber('sin numero'), isNull);
    });

    testWidgets(
      'opens ApplicationFormSheet prefilled with plot/product/qty',
      timeout: const Timeout(Duration(seconds: 30)),
      (tester) async {
        _setCompactViewport(tester);
        final db = AppDatabase(NativeDatabase.memory());
        late String campaignId;
        await tester.runAsync(() async {
          final campRepo = CampanasRepository(db);
          final catRepo = CatalogoRepository(db);
          campaignId = await campRepo.createCampana(
            nombre: 'Verano 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-01-10',
          );
          final marcoId = await campRepo.createProductor(nombre: 'Marco');
          await campRepo.createLote(
            campanaId: campaignId,
            productorId: marcoId,
            nombreLote: 'Norte',
            hectareasScale2: 4000,
          );
          final productId = await catRepo.createProducto(
            nombreCanonico: 'Glifosato 48%',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          await catRepo.createAlias(productoId: productId, alias: 'Glifo');
        });

        final voice = const VoiceExtraction(
          transcript: 'Fumigué 40 litros de Glifo en lote Norte de Marco',
          summary: 'Fumigada Norte con Glifosato',
          suggestedIntent: 'application',
          date: '2026-04-12',
          party: 'Marco',
          plotHint: 'Norte',
          productHint: 'Glifo',
          quantityHint: '40 litros',
        );

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [appDatabaseProvider.overrideWithValue(db)],
              child: MaterialApp(
                theme: AppTheme.light(),
                home: Scaffold(
                  body: Builder(
                    builder: (ctx) => Center(
                      child: ElevatedButton(
                        onPressed: () => showQuickNoteSheet(
                          ctx,
                          campaignId: campaignId,
                          initialVoiceExtraction: voice,
                        ),
                        child: const Text('Abrir'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Abrir'));
          await _settleShort(tester);

          final destBtn = find.text('Abrir en Fumigada');
          expect(destBtn, findsOneWidget);
          await tester.ensureVisible(destBtn);
          await tester.tap(destBtn);
          await _settleShort(tester);

          expect(find.byType(ApplicationFormSheet), findsOneWidget);
          expect(find.textContaining('Glifosato 48%'), findsWidgets);
          expect(find.textContaining('40'), findsWidgets);
          expect(tester.takeException(), isNull);
        } finally {
          await _disposeApp(tester, db);
        }
      },
    );

    testWidgets(
      'opens PurchaseFormSheet prefilled with supplier/product/qty',
      timeout: const Timeout(Duration(seconds: 30)),
      (tester) async {
        _setCompactViewport(tester);
        final db = AppDatabase(NativeDatabase.memory());
        late String campaignId;
        await tester.runAsync(() async {
          final campRepo = CampanasRepository(db);
          final comprasRepo = ComprasRepository(db);
          final catRepo = CatalogoRepository(db);
          campaignId = await campRepo.createCampana(
            nombre: 'Verano 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-01-10',
          );
          await comprasRepo.createSupplier(name: 'AgroSalinas');
          await catRepo.createProducto(
            nombreCanonico: 'Glifosato 48%',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
        });

        final voice = const VoiceExtraction(
          transcript: 'Compré 20 litros de Glifosato en AgroSalinas',
          summary: 'Compra Glifosato AgroSalinas',
          suggestedIntent: 'purchase',
          date: '2026-04-12',
          party: 'AgroSalinas',
          productHint: 'Glifosato 48%',
          quantityHint: '20 litros',
        );

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [appDatabaseProvider.overrideWithValue(db)],
              child: MaterialApp(
                theme: AppTheme.dark(),
                home: Scaffold(
                  body: Builder(
                    builder: (ctx) => Center(
                      child: ElevatedButton(
                        onPressed: () => showQuickNoteSheet(
                          ctx,
                          campaignId: campaignId,
                          initialVoiceExtraction: voice,
                        ),
                        child: const Text('Abrir'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Abrir'));
          await _settleShort(tester);

          final destBtn = find.text('Abrir en Compras');
          expect(destBtn, findsOneWidget);
          await tester.ensureVisible(destBtn);
          await tester.tap(destBtn);
          await _settleShort(tester);

          expect(find.byType(PurchaseFormSheet), findsOneWidget);
          expect(find.textContaining('Glifosato 48%'), findsWidgets);
          expect(find.textContaining('20'), findsWidgets);
          expect(tester.takeException(), isNull);
        } finally {
          await _disposeApp(tester, db);
        }
      },
    );
  });

  group('GlobalSearchSheet from Hoy', () {
    testWidgets(
      'searches across modules at 360x800 in light and dark mode',
      timeout: const Timeout(Duration(seconds: 30)),
      (tester) async {
        _setCompactViewport(tester);
        final db = AppDatabase(NativeDatabase.memory());
        await tester.runAsync(() async {
          final campRepo = CampanasRepository(db);
          final comprasRepo = ComprasRepository(db);
          final catRepo = CatalogoRepository(db);
          final cashRepo = CashLedgerRepository(db);

          final campaignId = await campRepo.createCampana(
            nombre: 'Soya 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-02-01',
          );
          final marcoId = await campRepo.createProductor(
            nombre: 'Marco',
            telefono: '70123456',
          );
          await campRepo.createLote(
            campanaId: campaignId,
            productorId: marcoId,
            nombreLote: 'Sur',
            hectareasScale2: 2000,
          );
          final supplierId = await comprasRepo.createSupplier(
            name: 'Salinas Agro',
            phone: '71234567',
          );
          final productId = await catRepo.createProducto(
            nombreCanonico: 'Paraquat',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          await comprasRepo.createPurchaseNote(
            PurchaseDraft(
              campaignId: campaignId,
              supplierId: supplierId,
              number: 'SAL-101',
              date: '2026-02-05',
              currency: PurchaseCurrencies.bob,
              exchangeRate: 69600,
              declaredCents: 100000,
              lines: [
                PurchaseLineDraft(
                  productId: productId,
                  quantity: 100000,
                  unitPriceOriginal: 100000,
                  destination: PurchaseDestinations.campanaActual,
                  deliveryState: PurchaseDeliveryStates.recibido,
                ),
              ],
            ),
          );
          await cashRepo.recordMovement(
            campaignId: campaignId,
            date: '2026-02-06',
            category: CashCategory.partnerWithdrawalAdvance,
            description: 'Anticipo Marco',
            grossCents: 50000,
            partnerId: marcoId,
          );
        });

        final router = GoRouter(
          routes: [
            GoRoute(path: '/', builder: (_, _) => const CuadreHomePage()),
            GoRoute(
              path: '/productores/:id',
              builder: (_, _) => const Scaffold(body: Text('Libreta destino')),
            ),
            GoRoute(
              path: '/inicio/caja',
              builder: (_, _) => const Scaffold(body: Text('Caja destino')),
            ),
          ],
        );

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [appDatabaseProvider.overrideWithValue(db)],
              child: MaterialApp.router(
                theme: AppTheme.light(),
                darkTheme: AppTheme.dark(),
                routerConfig: router,
              ),
            ),
          );
          await _settleShort(tester);

          final searchBtn = find.byKey(
            const ValueKey<String>('global-search-button'),
          );
          expect(searchBtn, findsOneWidget);
          expect(tester.getSize(searchBtn).width, greaterThanOrEqualTo(48));
          expect(tester.getSize(searchBtn).height, greaterThanOrEqualTo(48));

          await tester.tap(searchBtn);
          await _settleShort(tester);
          expect(find.byType(GlobalSearchSheet), findsOneWidget);

          await tester.enterText(
            find.byKey(const ValueKey<String>('global-search-input')),
            'Marco',
          );
          await _settleShort(tester);
          expect(find.text('Caja Común (1)'), findsOneWidget);
          expect(find.text('Productores y Lotes (1)'), findsOneWidget);

          await tester.enterText(
            find.byKey(const ValueKey<String>('global-search-input')),
            'Salinas',
          );
          await _settleShort(tester);
          expect(find.text('Compras (1)'), findsOneWidget);

          await tester.tap(
            find.descendant(
              of: find.byType(GlobalSearchSheet),
              matching: find.textContaining('SAL-101'),
            ),
          );
          await _settleShort(tester);
          expect(find.byType(PurchaseDetailSheet), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          await _disposeApp(tester, db);
        }
      },
    );
  });

  group('Phone/WhatsApp normalization & contacts UI + PDF receipts', () {
    test('normalizeBolivianWhatsAppPhone handles local and intl formats', () {
      expect(normalizeBolivianWhatsAppPhone('70123456'), '59170123456');
      expect(normalizeBolivianWhatsAppPhone('6555-1234'), '59165551234');
      expect(normalizeBolivianWhatsAppPhone('+591 7012 3456'), '59170123456');
      expect(normalizeBolivianWhatsAppPhone('123'), isNull);
      expect(normalizeBolivianWhatsAppPhone('   '), isNull);
    });

    test(
      'builds valid Unicode PDF bytes for cash movement and third-party payment',
      () async {
        final pdfService = PdfExportService();
        final db = AppDatabase(NativeDatabase.memory());
        try {
          final campRepo = CampanasRepository(db);
          final cashRepo = CashLedgerRepository(db);
          final comprasRepo = ComprasRepository(db);
          final catRepo = CatalogoRepository(db);
          final tpRepo = ThirdPartyPaymentsRepository(db);

          final campaignId = await campRepo.createCampana(
            nombre: 'Invierno Ñuflo',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final partnerId = await campRepo.createProductor(nombre: 'José Peña');
          await campRepo.createLote(
            campanaId: campaignId,
            productorId: partnerId,
            nombreLote: 'Lote 1',
            hectareasScale2: 1000,
          );
          await cashRepo.recordMovement(
            campaignId: campaignId,
            date: '2026-05-05',
            category: CashCategory.partnerContribution,
            description: 'Aporte José Peña campaña',
            grossCents: 150000,
            partnerId: partnerId,
          );

          final snapshot = await cashRepo.watchSnapshot(campaignId).first;
          final cashBytes = await pdfService.buildCashMovementReceiptPdfBytes(
            campaignName: 'Invierno Ñuflo',
            entry: snapshot.entries.first,
            compress: false,
          );
          expect(cashBytes.length, greaterThan(1000));
          expect(String.fromCharCodes(cashBytes.take(4)), '%PDF');

          final supplierId = await comprasRepo.createSupplier(name: 'Salinas');
          final productId = await catRepo.createProducto(
            nombreCanonico: 'Glifosato',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          final savedNote = await comprasRepo.createPurchaseNote(
            PurchaseDraft(
              campaignId: campaignId,
              supplierId: supplierId,
              number: 'TP-01',
              date: '2026-05-06',
              currency: PurchaseCurrencies.bob,
              exchangeRate: 69600,
              declaredCents: 50000,
              lines: [
                PurchaseLineDraft(
                  productId: productId,
                  quantity: 50000,
                  unitPriceOriginal: 1000000,
                  destination: PurchaseDestinations.terceroPorCobrar,
                  thirdPartyName: 'Ramón Núñez',
                  deliveryState: PurchaseDeliveryStates.recibido,
                ),
              ],
            ),
          );
          final itemRows = await (db.select(
            db.notaCompraItems,
          )..where((t) => t.notaCompraId.equals(savedNote.noteId))).get();
          await tpRepo.registerPayment(
            itemId: itemRows.single.id,
            date: '2026-05-07',
            amountCents: 20000,
            notes: 'Abono inicial',
          );
          final accounts = await tpRepo.watchAccounts(campaignId).first;
          final tpBytes = await pdfService
              .buildThirdPartyPaymentReceiptPdfBytes(
                account: accounts.single,
                payment: accounts.single.payments.single,
                compress: false,
              );
          expect(tpBytes.length, greaterThan(1000));
          expect(String.fromCharCodes(tpBytes.take(4)), '%PDF');
        } finally {
          await db.close();
        }
      },
    );

    testWidgets(
      'ProductoresHubPage shows Llamar/Abrir WhatsApp only when telefono exists',
      timeout: const Timeout(Duration(seconds: 30)),
      (tester) async {
        _setCompactViewport(tester);
        final db = AppDatabase(NativeDatabase.memory());
        await tester.runAsync(() async {
          final campRepo = CampanasRepository(db);
          await campRepo.createProductor(
            nombre: 'Con Tel',
            telefono: '70112233',
          );
          await campRepo.createProductor(nombre: 'Sin Tel');
        });

        final bridge = _RecordingBridge();

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(db),
                fieldPlatformBridgeProvider.overrideWithValue(bridge),
              ],
              child: MaterialApp(
                key: const ValueKey('productores-hub-test'),
                theme: AppTheme.light(),
                home: const ProductoresHubPage(),
              ),
            ),
          );
          await _settleShort(tester);

          expect(find.text('Llamar'), findsOneWidget);
          expect(find.text('Abrir WhatsApp'), findsOneWidget);
          await tester.tap(find.text('Llamar'));
          await tester.pump();
          await tester.tap(find.text('Abrir WhatsApp'));
          await tester.pump();
          expect(bridge.dialedPhones, ['70112233']);
          expect(bridge.whatsAppCalls.single.phone, '70112233');
          expect(tester.takeException(), isNull);
        } finally {
          await _disposeApp(tester, db);
        }
      },
    );

    testWidgets(
      'SupplierManagementSheet shows phone actions and SnackBar when launch fails',
      timeout: const Timeout(Duration(seconds: 30)),
      (tester) async {
        _setCompactViewport(tester);
        final db = AppDatabase(NativeDatabase.memory());
        await tester.runAsync(() async {
          final comprasRepo = ComprasRepository(db);
          await comprasRepo.createSupplier(
            name: 'Prov Tel',
            phone: '69887766',
          );
        });

        final bridge = _RecordingBridge()..dialResult = false;

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(db),
                fieldPlatformBridgeProvider.overrideWithValue(bridge),
              ],
              child: MaterialApp(
                key: const ValueKey('supplier-sheet-test'),
                theme: AppTheme.dark(),
                home: const Scaffold(body: SupplierManagementSheet()),
              ),
            ),
          );
          await _settleShort(tester);

          expect(find.text('Llamar'), findsOneWidget);
          await tester.tap(find.text('Llamar'));
          await tester.pump();
          expect(
            find.text('No se pudo abrir la aplicación en este teléfono.'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        } finally {
          await _disposeApp(tester, db);
        }
      },
    );

    testWidgets(
      'generates and shares cash movement PDF receipt from CashLedgerPage',
      timeout: const Timeout(Duration(seconds: 30)),
      (tester) async {
        _setCompactViewport(tester);
        final tempDir = Directory.systemTemp.createTempSync('agrohoy-v172-pdf-');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final pdfService = _SyncPdfExportService(tempDir);
        final shareService = _FakeFileShareService();

        final db = AppDatabase(NativeDatabase.memory());
        late String campaignId;
        await tester.runAsync(() async {
          final campRepo = CampanasRepository(db);
          final cashRepo = CashLedgerRepository(db);
          campaignId = await campRepo.createCampana(
            nombre: 'Invierno Ñuflo',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final partnerId = await campRepo.createProductor(nombre: 'José Peña');
          await campRepo.createLote(
            campanaId: campaignId,
            productorId: partnerId,
            nombreLote: 'Lote 1',
            hectareasScale2: 1000,
          );
          await cashRepo.recordMovement(
            campaignId: campaignId,
            date: '2026-05-05',
            category: CashCategory.partnerContribution,
            description: 'Aporte José Peña campaña',
            grossCents: 150000,
            partnerId: partnerId,
          );
        });

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(db),
                pdfExportServiceProvider.overrideWithValue(pdfService),
                fileShareServiceProvider.overrideWithValue(shareService),
              ],
              child: MaterialApp(
                theme: AppTheme.light(),
                home: CashLedgerPage(initialCampaignId: campaignId),
              ),
            ),
          );
          await _settleShort(tester);

          final pdfBtn = find.text('Comprobante PDF');
          await tester.drag(
            find.descendant(
              of: find.byType(TabBarView),
              matching: find.byType(ListView),
            ).first,
            const Offset(0, -400),
          );
          await _settleShort(tester);
          expect(pdfBtn, findsOneWidget);
          await tester.tap(pdfBtn);
          await _settleShort(tester);

          expect(shareService.sharedPaths.length, 1);
          expect(File(shareService.sharedPaths.single).existsSync(), isTrue);
          expect(
            shareService.sharedSubjects.single,
            contains('Comprobante de caja'),
          );
          expect(tester.takeException(), isNull);
        } finally {
          await _disposeApp(tester, db);
        }
      },
    );
  });
}
