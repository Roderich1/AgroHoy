import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/platform/field_platform_bridge.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../../core/widgets/field_feedback.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/soft_icon_box.dart';
import '../../../core/widgets/status_badge.dart';
import '../../apuntes/presentation/voice_note_runtime.dart';
import '../../exportacion/presentation/exportacion_providers.dart';
import '../../ocr/data/http_invoice_scanner_service.dart';
import '../../ocr/presentation/scan_queue_sheet.dart';
import '../domain/campaign_assistant_models.dart';
import 'campaign_assistant_providers.dart';

/// Opens the read-only campaign copilot bottom sheet (text + voice + offline
/// deterministic snapshot summary).
Future<void> showCampaignAssistantSheet(
  BuildContext context, {
  required Campana campaign,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => CampaignAssistantSheet(campaign: campaign),
  );
}

final class _AssistantThreadMessage {
  const _AssistantThreadMessage.user(this.question)
    : answer = null,
      loadedScopes = const <String>[];
  const _AssistantThreadMessage.assistant(
    this.answer, {
    this.loadedScopes = const <String>[],
  }) : question = null;

  final String? question;
  final CampaignAssistantAnswer? answer;
  final List<String> loadedScopes;

  bool get isUser => question != null;
}

class CampaignAssistantSheet extends ConsumerStatefulWidget {
  const CampaignAssistantSheet({super.key, required this.campaign});

  final Campana campaign;

  @override
  ConsumerState<CampaignAssistantSheet> createState() =>
      _CampaignAssistantSheetState();
}

class _CampaignAssistantSheetState
    extends ConsumerState<CampaignAssistantSheet> {
  static const List<String> _quickQuestions = <String>[
    'Resumen de caja y por cobrar',
    '¿Qué falta cargar por etapa?',
    'Stock en bodega y pendientes sin factura',
    '¿Qué socio tiene mejor y peor margen?',
    'Detalle de compras y proveedores',
  ];
  static const String _compareCampaignsQuestion =
      'Comparar con otras campañas';

  final _inputController = TextEditingController();
  final _scrollController = ScrollController();
  final List<_AssistantThreadMessage> _messages = <_AssistantThreadMessage>[];
  final List<AssistantChatTurn> _history = <AssistantChatTurn>[];

  CampaignSnapshotSummary? _offlineSummary;
  bool _loadingOfflineSummary = false;
  bool _isAsking = false;
  String _askingStatusText = 'Analizando datos de la campaña…';
  bool _isRecording = false;
  bool _isTranscribing = false;
  int _recordSeconds = 0;
  Timer? _recordTimer;
  String? _errorMessage;
  String? _lastFailedQuestion;

  @override
  void initState() {
    super.initState();
    unawaited(_loadOfflineSummary());
  }

  @override
  void dispose() {
    _recordTimer?.cancel();
    if (_isRecording) {
      unawaited(ref.read(fieldPlatformBridgeProvider).cancelVoiceRecording());
    }
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadOfflineSummary() async {
    if (_loadingOfflineSummary) return;
    setState(() => _loadingOfflineSummary = true);
    try {
      final summary = await ref
          .read(campaignSnapshotBuilderProvider)
          .build(widget.campaign.id);
      if (!mounted) return;
      setState(() {
        _offlineSummary = summary;
        _loadingOfflineSummary = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _loadingOfflineSummary = false);
      }
    }
  }

  String _mapAssistantError(Object error) {
    if (error is ScanTransportException) {
      return switch (error.code) {
        'unauthorized' => 'Sesión expirada. Revisa tu conexión OCR.',
        'assistant_not_supported' =>
          'Actualiza el servidor en Railway para activar el copiloto.',
        'rate_limited' =>
          'Se alcanzó el límite temporal de consultas. Espera un momento.',
        'timeout' => 'La consulta tardó demasiado. Intenta nuevamente.',
        'network' => 'Sin conexión con el servidor. Revisa tu señal.',
        'voice_not_supported' =>
          'El servidor conectado aún no admite transcripción de voz.',
        _ => 'No se pudo consultar al copiloto. Intenta nuevamente.',
      };
    }
    return 'No se pudo consultar al copiloto. Intenta nuevamente.';
  }

  void _clearConversation() {
    if (_isAsking) return;
    setState(() {
      _messages.clear();
      _history.clear();
      _errorMessage = null;
      _lastFailedQuestion = null;
    });
  }

  String _formatAnswerForShare(CampaignAssistantAnswer answer) {
    final buffer = StringBuffer(answer.answer);
    if (answer.highlights.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln();
      for (final point in answer.highlights) {
        buffer.writeln('• $point');
      }
    }
    return buffer.toString().trim();
  }

  Future<void> _copyAnswer(CampaignAssistantAnswer answer) async {
    await Clipboard.setData(
      ClipboardData(text: _formatAnswerForShare(answer)),
    );
    if (!mounted) return;
    triggerSuccessHaptic();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Respuesta copiada.')),
      );
  }

  Future<void> _shareAnswer(CampaignAssistantAnswer answer) async {
    try {
      await ref
          .read(fileShareServiceProvider)
          .shareText(
            _formatAnswerForShare(answer),
            subject: 'Copiloto AgroHoy · ${widget.campaign.nombre}',
          );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('No se pudo compartir la respuesta.'),
          ),
        );
    }
  }

  Future<void> _askQuestion(String rawQuestion) async {
    final askFn = ref.read(campaignAssistantAskProvider);
    final question = rawQuestion.trim();
    if (askFn == null || question.isEmpty || _isAsking || _isTranscribing) {
      return;
    }

    final priorHistory = _history.length > 8
        ? _history.sublist(_history.length - 8)
        : List<AssistantChatTurn>.of(_history);

    setState(() {
      _isAsking = true;
      _askingStatusText = 'Analizando datos de la campaña…';
      _errorMessage = null;
      _lastFailedQuestion = null;
      _inputController.clear();
      _messages.add(_AssistantThreadMessage.user(question));
    });
    _scrollToBottom();

    try {
      final summary = await ref
          .read(campaignSnapshotBuilderProvider)
          .build(widget.campaign.id);
      final retriever = ref.read(campaignDetailRetrieverProvider);
      final entities = await retriever.loadEntityNames(widget.campaign.id);
      final initialScopes = retriever.detectScopesForQuestion(
        question,
        producerNames: entities.producerNames,
        plotNames: entities.plotNames,
        supplierNames: entities.supplierNames,
        productNamesAndAliases: entities.productNamesAndAliases,
      );
      final loadedDetails = await retriever.loadScopes(
        widget.campaign.id,
        initialScopes,
      );
      var payload = retriever.buildEnrichedPayload(
        basePayload: summary.toBoundedJson(),
        loadedDetails: loadedDetails,
      );
      var answer = await askFn(
        question: question,
        snapshot: payload,
        history: priorHistory,
      );
      if (!mounted) return;

      // Resolve missing scopes transparently with strictly 1 extra round.
      final missingScopes = answer.requestScopes
          .where(
            (scope) =>
                AssistantDetailScopes.all.contains(scope) &&
                !loadedDetails.containsKey(scope),
          )
          .toSet();
      if (missingScopes.isNotEmpty) {
        setState(
          () => _askingStatusText = 'Consultando detalle en la base local…',
        );
        final extraDetails = await retriever.loadScopes(
          widget.campaign.id,
          missingScopes,
        );
        loadedDetails.addAll(extraDetails);
        payload = retriever.buildEnrichedPayload(
          basePayload: summary.toBoundedJson(),
          loadedDetails: loadedDetails,
        );
        answer = await askFn(
          question: question,
          snapshot: payload,
          history: priorHistory,
        );
        if (!mounted) return;
      }

      final usedScopes = loadedDetails.keys.toList(growable: false)..sort();
      triggerSuccessHaptic();
      setState(() {
        _offlineSummary = summary;
        _messages.add(
          _AssistantThreadMessage.assistant(answer, loadedScopes: usedScopes),
        );
        _history
          ..add(AssistantChatTurn(role: 'user', text: question))
          ..add(
            AssistantChatTurn(
              role: 'assistant',
              text: answer.answer.length > 800
                  ? answer.answer.substring(0, 800)
                  : answer.answer,
            ),
          );
        while (_history.length > 8) {
          _history.removeAt(0);
        }
        _isAsking = false;
      });
      _scrollToBottom();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isAsking = false;
        _lastFailedQuestion = question;
        _errorMessage = _mapAssistantError(error);
      });
      _scrollToBottom();
    }
  }

  Future<void> _startVoiceQuestion() async {
    if (_isAsking || _isRecording || _isTranscribing) return;
    setState(() => _errorMessage = null);
    try {
      await ref.read(fieldPlatformBridgeProvider).startVoiceRecording();
      if (!mounted) return;
      _recordTimer?.cancel();
      setState(() {
        _isRecording = true;
        _recordSeconds = 0;
      });
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || !_isRecording) return;
        final next = _recordSeconds + 1;
        if (next >= 60) {
          unawaited(_stopVoiceQuestion());
        } else {
          setState(() => _recordSeconds = next);
        }
      });
    } on VoicePermissionDeniedException {
      if (mounted) {
        setState(
          () => _errorMessage =
              'Permite acceso al micrófono para dictar preguntas.',
        );
      }
    } on VoiceRecorderUnavailableException {
      if (mounted) {
        setState(
          () => _errorMessage =
              'Grabación de voz no disponible en este dispositivo.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _errorMessage = 'No se pudo iniciar la grabación de voz.',
        );
      }
    }
  }

  Future<void> _stopVoiceQuestion() async {
    if (!_isRecording) return;
    _recordTimer?.cancel();
    _recordTimer = null;
    setState(() {
      _isRecording = false;
      _errorMessage = null;
    });

    RecordedVoiceClip? clip;
    try {
      clip = await ref.read(fieldPlatformBridgeProvider).stopVoiceRecording();
    } on VoicePermissionDeniedException {
      if (mounted) {
        setState(
          () => _errorMessage =
              'Permite acceso al micrófono para dictar preguntas.',
        );
      }
      return;
    } on VoiceRecorderUnavailableException {
      if (mounted) {
        setState(
          () => _errorMessage =
              'Grabación de voz no disponible en este dispositivo.',
        );
      }
      return;
    } catch (_) {
      if (mounted) {
        setState(
          () => _errorMessage = 'No se pudo finalizar la grabación de voz.',
        );
      }
      return;
    }

    if (!mounted) return;
    if (clip == null) {
      setState(
        () => _errorMessage = 'Mantén la grabación al menos 1 segundo.',
      );
      return;
    }

    final extractor = ref.read(voiceExtractorProvider);
    if (extractor == null) {
      setState(
        () => _errorMessage =
            'Conecta tu servidor Gemini OCR para dictar preguntas.',
      );
      return;
    }

    setState(() => _isTranscribing = true);
    try {
      final file = File(clip.path);
      final bytes = file.readAsBytesSync();
      ScanExtractionHints? hints;
      try {
        hints = await buildCampaignVoiceHints(
          ref.read(appDatabaseProvider),
          campaignId: widget.campaign.id,
        );
      } catch (_) {
        hints = null;
      }
      final extraction = await extractor(
        audioBytes: bytes,
        mimeType: 'audio/mp4',
        referenceDate: FieldDateChips.formatIso(DateTime.now()),
        hints: hints,
      );
      if (clip.path.contains('voice_recordings')) {
        try {
          if (file.existsSync()) file.deleteSync();
        } catch (_) {}
      }
      if (!mounted) return;
      final spoken = extraction.transcript.trim().isNotEmpty
          ? extraction.transcript.trim()
          : extraction.summary.trim();
      setState(() => _isTranscribing = false);
      if (spoken.isEmpty) {
        setState(
          () => _errorMessage = 'No se detectó una pregunta clara en el audio.',
        );
        return;
      }
      await _askQuestion(spoken);
    } catch (error) {
      if (mounted) {
        setState(() {
          _isTranscribing = false;
          _errorMessage = _mapAssistantError(error);
        });
      }
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  String _formatSeconds(int total) {
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final askFn = ref.watch(campaignAssistantAskProvider);
    final height = MediaQuery.sizeOf(context).height * 0.88;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SizedBox(
        height: height,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 10),
              child: Row(
                children: [
                  SoftIconBox(
                    icon: Icons.auto_awesome_rounded,
                    color: colorScheme.primary,
                    size: 40,
                    iconSize: 20,
                    borderRadius: 12,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Copiloto de campaña',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '${widget.campaign.nombre} · Solo lectura',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_messages.isNotEmpty && !_isAsking)
                    IconButton(
                      tooltip: 'Limpiar conversación',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      onPressed: _clearConversation,
                      icon: const Icon(Icons.delete_sweep_outlined),
                    ),
                  IconButton(
                    tooltip: 'Cerrar',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: askFn == null
                  ? _buildOfflineContent(theme, colorScheme, semantic)
                  : _buildConnectedContent(theme, colorScheme, semantic),
            ),
            if (askFn != null)
              _buildInputBar(theme, colorScheme, semantic),
          ],
        ),
      ),
    );
  }

  Widget _buildOfflineContent(
    ThemeData theme,
    ColorScheme colorScheme,
    AppSemanticColors semantic,
  ) {
    final summary = _offlineSummary;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Conecta tu servidor Gemini OCR para hacer preguntas con IA.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Mientras tanto, puedes consultar al instante el resumen exacto sin conexión.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: () async {
                      await showOcrConnectionDialog(context, ref);
                    },
                    icon: const Icon(Icons.settings_outlined, size: 18),
                    label: const Text('Configurar servidor'),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        const SectionHeader(title: 'Resumen rápido offline'),
        const SizedBox(height: 8),
        if (_loadingOfflineSummary && summary == null)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (summary != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _SummaryMetricRow(
                    label: 'Caja disponible',
                    value: summary.cashBalanceText,
                    highlightColor: semantic.successFg,
                  ),
                  const Divider(height: 16),
                  _SummaryMetricRow(
                    label: 'Por cobrar',
                    value: summary.totalReceivableText,
                  ),
                  const Divider(height: 16),
                  _SummaryMetricRow(
                    label: 'Valor en bodega',
                    value:
                        '${summary.warehouseValueText} (${summary.warehouseProductCount} prod.)',
                  ),
                  const Divider(height: 16),
                  _SummaryMetricRow(
                    label: 'Pendientes',
                    value: summary.totalPendingCount == 0
                        ? 'Todo al día'
                        : '${summary.totalPendingCount} (${summary.pendingNotesCount} apuntes, ${summary.pendingPickupCount} por recoger, ${summary.pendingShortageCount} sin factura)',
                  ),
                  if (summary.stagesSummary.isNotEmpty) ...[
                    const Divider(height: 16),
                    Text(
                      'Avance de etapas',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (final stage in summary.stagesSummary)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          '${stage.order}. ${stage.name}: ${stage.appliedCount}/${stage.totalPlots} lotes',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildConnectedContent(
    ThemeData theme,
    ColorScheme colorScheme,
    AppSemanticColors semantic,
  ) {
    if (_messages.isEmpty && !_isAsking && _errorMessage == null) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Preguntas rápidas',
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final q in _quickQuestions)
                ActionChip(
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  label: Text(q),
                  onPressed: () => unawaited(_askQuestion(q)),
                ),
              if ((_offlineSummary?.otherCampaignsCount ?? 0) > 0)
                ActionChip(
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  label: const Text(_compareCampaignsQuestion),
                  onPressed: () =>
                      unawaited(_askQuestion(_compareCampaignsQuestion)),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colorScheme.outlineVariant),
            ),
            child: Text(
              'Basado en datos locales exactos · Solo lectura. El copiloto nunca inventa cifras ni modifica registros.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      );
    }

    return ListView(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      children: [
        for (final msg in _messages) ...[
          if (msg.isUser)
            Align(
              alignment: Alignment.centerRight,
              child: Container(
                margin: const EdgeInsets.only(bottom: 10, left: 40),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.primary,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  msg.question!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onPrimary,
                  ),
                ),
              ),
            )
          else
            _AssistantAnswerCard(
              answer: msg.answer!,
              loadedScopes: msg.loadedScopes,
              semantic: semantic,
              onFollowUp: _isAsking ? null : (q) => unawaited(_askQuestion(q)),
              onCopy: () => unawaited(_copyAnswer(msg.answer!)),
              onShare: () => unawaited(_shareAnswer(msg.answer!)),
            ),
        ],
        if (_isAsking)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(
              children: [
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _askingStatusText,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (_errorMessage != null)
          Container(
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: semantic.dangerBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _errorMessage!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: semantic.dangerFg,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (_lastFailedQuestion != null) ...[
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      foregroundColor: semantic.dangerFg,
                      side: BorderSide(color: semantic.dangerFg),
                    ),
                    onPressed: _isAsking
                        ? null
                        : () => unawaited(_askQuestion(_lastFailedQuestion!)),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Reintentar'),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildInputBar(
    ThemeData theme,
    ColorScheme colorScheme,
    AppSemanticColors semantic,
  ) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border(top: BorderSide(color: colorScheme.outlineVariant)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (_isRecording)
            Expanded(
              child: Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: semantic.dangerBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.fiber_manual_record,
                      size: 16,
                      color: semantic.dangerFg,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${_formatSeconds(_recordSeconds)} / 01:00',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: semantic.dangerFg,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            Expanded(
              child: TextField(
                key: const ValueKey<String>('assistant-question-input'),
                controller: _inputController,
                enabled: !_isAsking && !_isTranscribing,
                maxLength: 800,
                maxLines: 2,
                minLines: 1,
                textInputAction: TextInputAction.send,
                onSubmitted: (value) => unawaited(_askQuestion(value)),
                decoration: InputDecoration(
                  counterText: '',
                  hintText: _isTranscribing
                      ? 'Transcribiendo pregunta…'
                      : 'Pregunta sobre caja, stock, lotes o socios...',
                  isDense: true,
                ),
              ),
            ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: _isRecording ? 'Detener dictado' : 'Dictar pregunta',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: (_isAsking || _isTranscribing)
                ? null
                : () => _isRecording
                    ? unawaited(_stopVoiceQuestion())
                    : unawaited(_startVoiceQuestion()),
            icon: Icon(
              _isRecording ? Icons.stop_rounded : Icons.mic_none_rounded,
              color: _isRecording ? semantic.dangerFg : colorScheme.primary,
            ),
          ),
          IconButton.filled(
            tooltip: 'Enviar pregunta',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: (_isAsking || _isRecording || _isTranscribing)
                ? null
                : () => unawaited(_askQuestion(_inputController.text)),
            icon: const Icon(Icons.send_rounded, size: 20),
          ),
        ],
      ),
    );
  }
}

class _AssistantAnswerCard extends StatelessWidget {
  const _AssistantAnswerCard({
    required this.answer,
    required this.loadedScopes,
    required this.semantic,
    required this.onFollowUp,
    required this.onCopy,
    required this.onShare,
  });

  final CampaignAssistantAnswer answer;
  final List<String> loadedScopes;
  final AppSemanticColors semantic;
  final void Function(String question)? onFollowUp;
  final VoidCallback onCopy;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!answer.dataSufficient) ...[
              StatusBadge(
                label: 'Faltan registros en la campaña para una respuesta completa.',
                backgroundColor: semantic.warningBg,
                foregroundColor: semantic.warningFg,
              ),
              const SizedBox(height: 8),
            ],
            Text(
              answer.answer,
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
            ),
            if (answer.highlights.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (final point in answer.highlights)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '• ',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colorScheme.primary,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          point,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            if (answer.followUps.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final followUp in answer.followUps)
                    ActionChip(
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      label: Text(followUp),
                      onPressed: onFollowUp == null
                          ? null
                          : () => onFollowUp!(followUp),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            if (loadedScopes.isNotEmpty) ...[
              Text(
                'Datos consultados: ${loadedScopes.map(AssistantDetailScopes.labelEs).join(' · ')}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
            ],
            Text(
              'Basado en datos locales exactos · Solo lectura',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton.icon(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: onCopy,
                  icon: const Icon(Icons.copy_outlined, size: 18),
                  label: const Text('Copiar'),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: onShare,
                  icon: const Icon(Icons.share_outlined, size: 18),
                  label: const Text('Compartir'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SummaryMetricRow extends StatelessWidget {
  const _SummaryMetricRow({
    required this.label,
    required this.value,
    this.highlightColor,
  });

  final String label;
  final String value;
  final Color? highlightColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          flex: 2,
          child: Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 3,
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: highlightColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
