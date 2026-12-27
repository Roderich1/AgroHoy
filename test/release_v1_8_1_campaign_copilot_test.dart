import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/platform/field_platform_bridge.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/apuntes/domain/voice_extraction.dart';
import 'package:agrohoy/features/apuntes/presentation/voice_note_runtime.dart';
import 'package:agrohoy/features/asistente/data/campaign_snapshot_builder.dart';
import 'package:agrohoy/features/asistente/domain/campaign_assistant_models.dart';
import 'package:agrohoy/features/asistente/presentation/campaign_assistant_providers.dart';
import 'package:agrohoy/features/asistente/presentation/campaign_assistant_sheet.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/ocr/data/http_invoice_scanner_service.dart';
import 'package:agrohoy/features/ventas/data/ventas_repository.dart';
import 'package:agrohoy/main.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final class _VoiceBridge implements FieldPlatformBridge {
  _VoiceBridge(this._clip);

  final RecordedVoiceClip? _clip;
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
  Future<RecordedVoiceClip?> stopVoiceRecording() async => _clip;

  @override
  Future<void> cancelVoiceRecording() async {}

  @override
  Future<bool> dialPhone(String phone) async => false;

  @override
  Future<bool> openWhatsApp(String phone, {String? message}) async => false;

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

Future<({String campaignId, Campana campaign})> _seedCampaign(
  AppDatabase db,
) async {
  final campRepo = CampanasRepository(db);
  final catRepo = CatalogoRepository(db);
  final comprasRepo = ComprasRepository(db);
  final appRepo = AplicacionesRepository(db);
  final cashRepo = CashLedgerRepository(db);
  final ventasRepo = VentasRepository(db);

  final campaignId = await campRepo.createCampana(
    nombre: 'Soya Verano 2026',
    estado: CampanaEstados.activa,
    fechaInicio: '2026-01-10',
  );
  final anaId = await campRepo.createProductor(nombre: 'Ana');
  final plotId = await campRepo.createLote(
    campanaId: campaignId,
    productorId: anaId,
    nombreLote: 'Norte',
    hectareasScale2: 1000, // 10.00 ha
  );
  final supplierId = await comprasRepo.createSupplier(name: 'AgroSalinas');
  final prodId = await catRepo.createProducto(
    nombreCanonico: 'Glifosato',
    unidad: 'L',
    categoria: 'HERBICIDA',
  );
  await comprasRepo.createPurchaseNote(
    PurchaseDraft(
      campaignId: campaignId,
      supplierId: supplierId,
      number: 'A-100',
      date: '2026-01-15',
      currency: PurchaseCurrencies.bob,
      exchangeRate: 10000,
      declaredCents: 100000, // Bs 1000.00
      lines: [
        PurchaseLineDraft(
          productId: prodId,
          quantity: 100000, // 10 L
          unitPriceOriginal: 1000000, // Bs 100/L -> Bs 1000.00
          destination: PurchaseDestinations.campanaActual,
          deliveryState: PurchaseDeliveryStates.recibido,
        ),
      ],
    ),
  );
  await appRepo.createApplication(
    ApplicationDraft(
      campaignId: campaignId,
      plotId: plotId,
      stageOrder: 1,
      stageName: 'Desecación',
      area: 1000,
      date: '2026-01-20',
      items: [
        ApplicationItemDraft(
          productId: prodId,
          value: 40000, // 4 L -> leaves 6 L (Bs 600.00)
          mode: ApplicationCalculationModes.cantidadFija,
        ),
      ],
    ),
  );
  await cashRepo.recordMovement(
    campaignId: campaignId,
    category: CashCategory.openingBalance,
    date: '2026-01-12',
    description: 'Saldo inicial',
    grossCents: 250000, // Bs 2500.00
  );
  await ventasRepo.createLiquidation(
    SaleLiquidationDraft(
      campaignId: campaignId,
      industry: 'Gravetal',
      paymentDate: '2026-04-01',
      paymentState: SalePaymentStates.pagada,
      pricePerTonneScale4: 20000000, // Bs 2000/TN
      printedTotalCents: 6000000, // Bs 60000.00
      items: [
        GrainDeliveryItemDraft(
          plotId: plotId,
          guideNumber: 'G-01',
          plate: 'ABC-123',
          entryDate: '2026-03-25',
          netWeightKgScale4: 300000000, // 30000 kg = 30 TN
          discountKgScale4: 0,
        ),
      ],
    ),
  );
  final campaign = await (db.select(
    db.campanas,
  )..where((t) => t.id.equals(campaignId))).getSingle();
  return (campaignId: campaignId, campaign: campaign);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'CampaignSnapshotBuilder produces exact ScaledDecimal JSON with zero double',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      try {
        final seeded = await _seedCampaign(db);
        final summary = await CampaignSnapshotBuilder(db).build(
          seeded.campaignId,
          now: DateTime(2026, 4, 15),
        );
        expect(summary.cashBalanceText, 'Bs 2500.00');
        expect(summary.warehouseValueText, 'Bs 600.00');
        expect(summary.warehouseProductCount, 1);

        final json = summary.toBoundedJson();
        final cash = json['cash'] as Map<String, Object?>;
        expect(cash['availableBs'], 'Bs 2500.00');
        final profit = json['profitability'] as Map<String, Object?>;
        expect(profit['averageYieldTnHa'], '3.00 TN/ha');
        final warehouse = json['warehouse'] as Map<String, Object?>;
        expect(warehouse['totalValueBs'], 'Bs 600.00');
        final stages = json['stages'] as List<Object?>;
        expect(stages, isNotEmpty);
      } finally {
        await db.close();
      }
    },
  );

  test(
    'HttpInvoiceScannerService.askAssistant posts Bearer JSON and maps 501',
    () async {
      Map<String, Object?>? capturedBody;
      String? capturedAuth;
      Uri? capturedUri;

      final okClient = MockClient((req) async {
        capturedUri = req.url;
        capturedAuth = req.headers['authorization'];
        capturedBody = jsonDecode(req.body) as Map<String, Object?>;
        return http.Response(
          jsonEncode({
            'answer': 'Caja disponible: Bs 2500.00.',
            'highlights': ['Caja: Bs 2500.00'],
            'followUps': ['Ver bodega'],
            'dataSufficient': true,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final service = HttpInvoiceScannerService(
        baseUri: Uri.parse('https://ocr.example.test'),
        sessionToken: () async => 't' * 32,
        client: okClient,
      );
      final answer = await service.askAssistant(
        question: 'Resumen de caja',
        snapshot: {'cash': {'availableBs': 'Bs 2500.00'}},
        history: const [AssistantChatTurn(role: 'user', text: 'Hola')],
      );
      expect(capturedUri?.path, '/v1/assistant/ask');
      expect(capturedAuth, 'Bearer ${'t' * 32}');
      expect(capturedBody?['question'], 'Resumen de caja');
      expect(capturedBody?['history'], hasLength(1));
      expect(answer.answer, 'Caja disponible: Bs 2500.00.');
      expect(answer.highlights, ['Caja: Bs 2500.00']);
      expect(answer.followUps, ['Ver bodega']);
      expect(answer.dataSufficient, isTrue);

      final client501 = MockClient((_) async => http.Response('{}', 501));
      final service501 = HttpInvoiceScannerService(
        baseUri: Uri.parse('https://ocr.example.test'),
        sessionToken: () async => 't' * 32,
        client: client501,
      );
      await expectLater(
        service501.askAssistant(
          question: 'Hola',
          snapshot: {'a': 1},
        ),
        throwsA(
          isA<ScanTransportException>().having(
            (e) => e.code,
            'code',
            'assistant_not_supported',
          ),
        ),
      );
    },
  );

  testWidgets(
    'CampaignAssistantSheet opens from Hoy, sends chip + follow-up with history, and handles 501',
    timeout: const Timeout(Duration(seconds: 30)),
    (tester) async {
      _setCompactViewport(tester);
      final db = AppDatabase(NativeDatabase.memory());
      await tester.runAsync(() => _seedCampaign(db));

      final capturedCalls = <({
        String question,
        Map<String, Object?> snapshot,
        List<AssistantChatTurn> history,
      })>[];
      var throw501 = false;

      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              campaignAssistantAskProvider.overrideWithValue(({
                required String question,
                required Map<String, Object?> snapshot,
                List<AssistantChatTurn> history = const <AssistantChatTurn>[],
              }) async {
                if (throw501) {
                  throw const ScanTransportException('assistant_not_supported');
                }
                capturedCalls.add((
                  question: question,
                  snapshot: snapshot,
                  history: history,
                ));
                return const CampaignAssistantAnswer(
                  answer: 'La caja disponible es Bs 2500.00.',
                  highlights: ['Caja: Bs 2500.00', 'Bodega: Bs 600.00'],
                  followUps: ['¿Qué falta por etapa?'],
                  dataSufficient: true,
                );
              }),
            ],
            child: const AgroHoyApp(),
          ),
        );
        await _settleShort(tester);

        final entry = find.text('Pregúntale a AgroHoy');
        await tester.scrollUntilVisible(
          entry,
          220,
          scrollable: find.byType(Scrollable).first,
        );
        await _settleShort(tester);
        await tester.tap(entry);
        await _settleShort(tester);

        expect(find.byType(CampaignAssistantSheet), findsOneWidget);
        await tester.tap(find.text('Resumen de caja y por cobrar'));
        await _settleShort(tester);

        expect(capturedCalls.length, 1);
        final firstSnapCash =
            capturedCalls.first.snapshot['cash'] as Map<String, Object?>;
        expect(firstSnapCash['availableBs'], 'Bs 2500.00');
        expect(find.text('La caja disponible es Bs 2500.00.'), findsOneWidget);
        expect(find.text('Caja: Bs 2500.00'), findsOneWidget);

        await tester.tap(find.text('¿Qué falta por etapa?'));
        await _settleShort(tester);

        expect(capturedCalls.length, 2);
        expect(capturedCalls[1].history, hasLength(2));

        throw501 = true;
        await tester.enterText(
          find.byKey(const ValueKey<String>('assistant-question-input')),
          'Ver márgenes',
        );
        await tester.tap(find.byTooltip('Enviar pregunta'));
        await _settleShort(tester);

        expect(
          find.text('Actualiza el servidor en Railway para activar el copiloto.'),
          findsOneWidget,
        );
        expect(find.text('Reintentar'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await _disposeApp(tester, db);
      }
    },
  );

  testWidgets(
    'CampaignAssistantSheet shows offline summary (light & dark) and supports voice dictation',
    timeout: const Timeout(Duration(seconds: 30)),
    (tester) async {
      _setCompactViewport(tester);
      final tempDir = Directory.systemTemp.createTempSync('agrohoy-v181-voice-');
      final clipFile = File('${tempDir.path}${Platform.pathSeparator}q.m4a')
        ..writeAsBytesSync(List<int>.filled(72, 1), flush: true);
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final db = AppDatabase(NativeDatabase.memory());
      late Campana campaign;
      await tester.runAsync(() async {
        campaign = (await _seedCampaign(db)).campaign;
      });

      try {
        // 1) Offline summary in light mode
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('scope-offline'),
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              campaignAssistantAskProvider.overrideWithValue(null),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(body: CampaignAssistantSheet(campaign: campaign)),
            ),
          ),
        );
        await _settleShort(tester);
        expect(find.text('Resumen rápido offline'), findsOneWidget);
        expect(find.text('Bs 2500.00'), findsOneWidget);
        expect(find.text('Configurar servidor'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 2) Connected voice dictation in dark mode
        final askedQuestions = <String>[];
        final bridge = _VoiceBridge(
          RecordedVoiceClip(path: clipFile.path, durationMs: 2000),
        );
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('scope-voice'),
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              fieldPlatformBridgeProvider.overrideWithValue(bridge),
              voiceExtractorProvider.overrideWithValue(({
                required Uint8List audioBytes,
                String mimeType = 'audio/mp4',
                String? referenceDate,
                ScanExtractionHints? hints,
              }) async => const VoiceExtraction(
                transcript: '¿Cuánto hay en bodega?',
                summary: 'Consulta bodega',
                suggestedIntent: 'field_note',
              )),
              campaignAssistantAskProvider.overrideWithValue(({
                required String question,
                required Map<String, Object?> snapshot,
                List<AssistantChatTurn> history = const <AssistantChatTurn>[],
              }) async {
                askedQuestions.add(question);
                return const CampaignAssistantAnswer(
                  answer: 'Tienes Bs 600.00 en bodega.',
                  highlights: ['Bodega: Bs 600.00'],
                  followUps: [],
                  dataSufficient: true,
                );
              }),
            ],
            child: MaterialApp(
              key: const ValueKey('assistant-dark-voice'),
              theme: AppTheme.dark(),
              home: Scaffold(body: CampaignAssistantSheet(campaign: campaign)),
            ),
          ),
        );
        await _settleShort(tester);

        await tester.tap(find.byTooltip('Dictar pregunta'));
        await tester.pump();
        expect(find.byTooltip('Detener dictado'), findsOneWidget);

        await tester.tap(find.byTooltip('Detener dictado'));
        await _settleShort(tester);

        expect(askedQuestions, ['¿Cuánto hay en bodega?']);
        expect(find.text('Tienes Bs 600.00 en bodega.'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await _disposeApp(tester, db);
      }
    },
  );
}
