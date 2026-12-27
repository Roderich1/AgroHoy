import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/platform/field_platform_bridge.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../../core/widgets/field_decimal_input.dart';
import '../../../core/widgets/field_feedback.dart';
import '../../../core/widgets/form_sheet_scaffold.dart';
import '../../../core/widgets/soft_icon_box.dart';
import '../../aplicaciones/presentation/application_form_sheet.dart';
import '../../caja_comun/presentation/cash_movement_form_sheet.dart';
import '../../campanas/domain/campana_models.dart';
import '../../compras/presentation/purchase_form_sheet.dart';
import '../../costos_operativos/presentation/operating_cost_form_sheet.dart';
import '../../ocr/data/http_invoice_scanner_service.dart';
import '../../ocr/data/product_alias_matcher.dart';
import '../data/field_notes_repository.dart';
import '../domain/voice_extraction.dart';
import '../domain/voice_prefill_resolver.dart';
import 'field_notes_providers.dart';
import 'voice_note_runtime.dart';

/// Opens the 5-second quick field note capture sheet for [campaignId].
Future<bool?> showQuickNoteSheet(
  BuildContext context, {
  required String campaignId,
  String? initialPhotoPath,
  VoiceExtraction? initialVoiceExtraction,
  String? sourceVoiceJobId,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => QuickNoteSheet(
      campaignId: campaignId,
      initialPhotoPath: initialPhotoPath,
      initialVoiceExtraction: initialVoiceExtraction,
      sourceVoiceJobId: sourceVoiceJobId,
    ),
  );
}

/// Minimal field-note capture form (voice dictation, note, optional amount,
/// optional photo). Works fully offline by queueing audio clips locally.
class QuickNoteSheet extends ConsumerStatefulWidget {
  const QuickNoteSheet({
    super.key,
    required this.campaignId,
    this.initialPhotoPath,
    this.initialVoiceExtraction,
    this.sourceVoiceJobId,
  });

  final String campaignId;
  final String? initialPhotoPath;
  final VoiceExtraction? initialVoiceExtraction;
  final String? sourceVoiceJobId;

  @override
  ConsumerState<QuickNoteSheet> createState() => _QuickNoteSheetState();
}

class _QuickNoteSheetState extends ConsumerState<QuickNoteSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _dateController;
  final _noteController = TextEditingController();
  final _amountController = TextEditingController();
  final _picker = ImagePicker();

  String? _photoPath;
  bool _isSaving = false;
  bool _isRecording = false;
  bool _isTranscribing = false;
  int _recordSeconds = 0;
  Timer? _recordTimer;
  VoiceExtraction? _voiceSuggestion;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _dateController = TextEditingController(
      text: FieldDateChips.formatIso(DateTime.now()),
    );
    final initialPhoto = widget.initialPhotoPath?.trim();
    if (initialPhoto != null && initialPhoto.isNotEmpty) {
      _photoPath = initialPhoto;
    }
    final initialVoice = widget.initialVoiceExtraction;
    if (initialVoice != null) {
      _applyVoiceExtraction(initialVoice, notify: false);
    }
  }

  @override
  void dispose() {
    _recordTimer?.cancel();
    if (_isRecording) {
      unawaited(ref.read(fieldPlatformBridgeProvider).cancelVoiceRecording());
    }
    _dateController.dispose();
    _noteController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  void _applyVoiceExtraction(VoiceExtraction voice, {bool notify = true}) {
    final text = voice.summary.trim().isNotEmpty
        ? voice.summary.trim()
        : voice.transcript.trim();
    if (text.isNotEmpty) {
      _noteController.text = text.length > 300 ? text.substring(0, 300) : text;
    }
    final cents = voice.amountCentsBob;
    if (cents != null) {
      _amountController.text = ScaledDecimal.format(cents, scale: 2);
    }
    final rawDate = voice.date?.trim();
    if (rawDate != null && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(rawDate)) {
      _dateController.text = rawDate;
    }
    _voiceSuggestion = voice;
    if (notify && mounted) {
      setState(() {});
    }
  }

  Future<void> _startRecording() async {
    if (_isSaving || _isRecording || _isTranscribing) return;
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
          unawaited(_stopRecording());
        } else {
          setState(() => _recordSeconds = next);
        }
      });
    } on VoicePermissionDeniedException {
      if (mounted) {
        setState(
          () => _errorMessage =
              'Permite acceso al micrófono para grabar notas de voz.',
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
          () => _errorMessage =
              'No se pudo iniciar la grabación de voz.',
        );
      }
    }
  }

  Future<void> _cancelRecording() async {
    _recordTimer?.cancel();
    _recordTimer = null;
    if (mounted) {
      setState(() {
        _isRecording = false;
        _recordSeconds = 0;
      });
    }
    await ref.read(fieldPlatformBridgeProvider).cancelVoiceRecording();
  }

  Future<void> _queueOfflineClip(RecordedVoiceClip clip) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await ref
        .read(voiceNoteQueueProvider.notifier)
        .enqueue(
          campaignId: widget.campaignId,
          sourceAudioPath: clip.path,
          durationMs: clip.durationMs,
        );
    unawaited(
      requestNotificationPermissionOnceIfAndroid(
        ref.read(fieldPlatformBridgeProvider),
      ),
    );
    if (!mounted) return;
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          duration: Duration(seconds: 4),
          content: Text(
            'Sin señal: nota de voz guardada en cola. Se transcribirá al recuperar conexión.',
          ),
        ),
      );
    Navigator.of(context).pop(false);
  }

  Future<void> _stopRecording() async {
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
              'Permite acceso al micrófono para grabar notas de voz.',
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
      try {
        await _queueOfflineClip(clip);
      } catch (error) {
        if (mounted) {
          setState(() => _errorMessage = mapDatabaseErrorMessage(error));
        }
      }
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
          campaignId: widget.campaignId,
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
      triggerSuccessHaptic();
      setState(() => _isTranscribing = false);
      _applyVoiceExtraction(extraction);
    } on ScanTransportException catch (error) {
      if (!mounted) return;
      setState(() => _isTranscribing = false);
      if (error.retryable) {
        try {
          await _queueOfflineClip(clip);
        } catch (_) {
          if (mounted) {
            setState(
              () => _errorMessage =
                  'Sin señal y no se pudo encolar la nota de voz.',
            );
          }
        }
      } else {
        setState(
          () => _errorMessage = error.code == 'voice_not_supported'
              ? 'El servidor conectado aún no admite transcripción de voz.'
              : 'No se pudo transcribir el audio. Intenta de nuevo.',
        );
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _isTranscribing = false);
      try {
        await _queueOfflineClip(clip);
      } catch (_) {
        if (mounted) {
          setState(
            () => _errorMessage = 'No se pudo transcribir la nota de voz.',
          );
        }
      }
    }
  }

  String _enrichNoteWithParty(String noteText, String? partyHint) {
    final base = noteText.trim();
    final party = partyHint?.trim() ?? '';
    if (party.isEmpty) return base;
    if (base.isEmpty) return party;
    final normBase = ProductAliasMatcher.normalize(base);
    final normParty = ProductAliasMatcher.normalize(party);
    if (normParty.isEmpty || normBase.contains(normParty)) return base;
    return '$party · $base';
  }

  Future<void> _openSuggestedDestination(VoiceExtraction voice) async {
    final rawNoteText = _noteController.text.trim().isNotEmpty
        ? _noteController.text.trim()
        : voice.summary;
    final noteText = _enrichNoteWithParty(rawNoteText, voice.party);
    final dateText = _dateController.text.trim();
    final rawAmount = _amountController.text.trim();
    final estimatedCents = rawAmount.isEmpty
        ? voice.amountCentsBob
        : ScaledDecimal.tryParseLocale(
            rawAmount,
            scale: ScaledDecimal.centsScale,
            minValue: 1,
            maxValue: ScaledDecimal.maxCentsScale2,
          );
    final voiceJobId = widget.sourceVoiceJobId;

    FieldNotePrefill makePrefill({String? overrideNote}) => FieldNotePrefill(
      noteId: voiceJobId ?? 'voice-draft',
      date: dateText,
      note: overrideNote ?? noteText,
      estimatedAmountCents: estimatedCents,
      photoPath: _photoPath,
      confirm: (save) async {
        final id = await save();
        if (voiceJobId != null) {
          await ref.read(voiceNoteQueueProvider.notifier).remove(voiceJobId);
        }
        return id;
      },
    );

    if (voice.suggestedIntent == 'operating_cost') {
      final saved = await showOperatingCostFormSheet(
        context,
        campaignId: widget.campaignId,
        fieldNotePrefill: makePrefill(),
      );
      if (saved == true && mounted) {
        Navigator.of(context).pop(true);
      }
      return;
    }
    if (voice.suggestedIntent == 'cash_movement') {
      String? partnerId;
      try {
        final producers = await ref
            .read(appDatabaseProvider)
            .select(ref.read(appDatabaseProvider).productores)
            .get();
        partnerId = VoicePrefillResolver.matchProducerId(
          voice.party,
          producers,
        );
      } catch (_) {
        partnerId = null;
      }
      if (!mounted) return;
      final saved = await showCashMovementFormSheet(
        context,
        campaignId: widget.campaignId,
        fieldNotePrefill: makePrefill(),
        initialPartnerId: partnerId,
      );
      if (saved == true && mounted) {
        Navigator.of(context).pop(true);
      }
      return;
    }
    if (voice.suggestedIntent == 'application') {
      String? plotId;
      Producto? matchedProduct;
      final quantityText = VoicePrefillResolver.extractQuantityNumber(
        voice.quantityHint,
      );
      try {
        final db = ref.read(appDatabaseProvider);
        final campana = await (db.select(
          db.campanas,
        )..where((t) => t.id.equals(widget.campaignId))).getSingleOrNull();
        if (campana != null) {
          final plotRows = await (db.select(
            db.campanaLotes,
          )..where((t) => t.campanaId.equals(widget.campaignId))).get();
          final producers = await db.select(db.productores).get();
          final producerById = <String, Productor>{
            for (final p in producers) p.id: p,
          };
          final campaignPlots = <PlotWithRelations>[
            for (final lote in plotRows)
              if (producerById[lote.productorId] != null)
                PlotWithRelations(
                  lote: lote,
                  campana: campana,
                  productor: producerById[lote.productorId]!,
                ),
          ];
          plotId = VoicePrefillResolver.matchPlotId(
            plotHint: voice.plotHint,
            partyHint: voice.party,
            plots: campaignPlots,
          );
        }
        final products = await db.select(db.productos).get();
        final aliases = await db.select(db.productoAlias).get();
        matchedProduct = VoicePrefillResolver.matchProduct(
          voice.productHint,
          products: products,
          aliases: aliases,
        );
      } catch (_) {
        // Keep partial/empty prefill when lookup fails.
      }
      if (!mounted) return;
      final createdId = await showApplicationForm(
        context,
        widget.campaignId,
        initialPlotId: plotId,
        initialDate: dateText,
        initialNotes: rawNoteText,
        initialProduct: matchedProduct,
        initialQuantityText: quantityText,
      );
      if (createdId != null && mounted) {
        if (voiceJobId != null) {
          await ref.read(voiceNoteQueueProvider.notifier).remove(voiceJobId);
        }
        if (mounted) Navigator.of(context).pop(true);
      }
      return;
    }
    if (voice.suggestedIntent == 'purchase') {
      final db = ref.read(appDatabaseProvider);
      final campaign = await (db.select(
        db.campanas,
      )..where((t) => t.id.equals(widget.campaignId))).getSingleOrNull();
      if (campaign == null || !mounted) return;
      String? supplierId;
      Producto? matchedProduct;
      final quantityText = VoicePrefillResolver.extractQuantityNumber(
        voice.quantityHint,
      );
      try {
        final suppliers = await db.select(db.proveedores).get();
        supplierId = VoicePrefillResolver.matchSupplierId(
          voice.party,
          suppliers,
        );
        final products = await db.select(db.productos).get();
        final aliases = await db.select(db.productoAlias).get();
        matchedProduct = VoicePrefillResolver.matchProduct(
          voice.productHint,
          products: products,
          aliases: aliases,
        );
      } catch (_) {
        // Keep partial/empty prefill when lookup fails.
      }
      if (!mounted) return;
      final saved = await showPurchaseFormSheet(
        context,
        campaign: campaign,
        fieldNotePrefill: makePrefill(overrideNote: rawNoteText),
        initialSupplierId: supplierId,
        initialProduct: matchedProduct,
        initialQuantityText: quantityText,
      );
      if (saved && mounted) {
        Navigator.of(context).pop(true);
      }
    }
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(source: source);
      if (picked == null || !mounted) return;
      final saved = await ref
          .read(fieldNotePhotoStoreProvider)
          .saveCompressed(picked.path);
      if (mounted) {
        setState(() => _photoPath = saved);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _errorMessage = mapDatabaseErrorMessage(error));
      }
    }
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    int? estimatedCents;
    final rawAmount = _amountController.text.trim();
    if (rawAmount.isNotEmpty) {
      estimatedCents = ScaledDecimal.tryParseLocale(
        rawAmount,
        scale: ScaledDecimal.centsScale,
        minValue: 1,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      if (estimatedCents == null) {
        setState(
          () => _errorMessage = 'El monto estimado no es válido (mayor a 0).',
        );
        return;
      }
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });
    try {
      await ref
          .read(fieldNotesRepositoryProvider)
          .createNote(
            campaignId: widget.campaignId,
            date: _dateController.text.trim(),
            note: _noteController.text.trim(),
            estimatedAmountCents: estimatedCents,
            photoPath: _photoPath,
          );
      final sourceJobId = widget.sourceVoiceJobId;
      if (sourceJobId != null) {
        await ref.read(voiceNoteQueueProvider.notifier).remove(sourceJobId);
      }
      if (mounted) {
        triggerSuccessHaptic();
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMessage = mapDatabaseErrorMessage(error);
        });
      }
    }
  }

  String _formatSeconds(int total) {
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String? _jumpActionLabel(VoiceExtraction voice) => switch (voice.suggestedIntent) {
    'operating_cost' => 'Abrir en Costos',
    'cash_movement' => 'Abrir en Caja',
    'application' => 'Abrir en Fumigada',
    'purchase' => 'Abrir en Compras',
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final voice = _voiceSuggestion;
    final jumpLabel = voice == null ? null : _jumpActionLabel(voice);
    final voiceAmountCents = voice?.amountCentsBob;

    return FormSheetScaffold(
      title: 'Apunte rápido (5 seg)',
      formKey: _formKey,
      saveLabel: 'Guardar apunte',
      isSaving: _isSaving || _isTranscribing,
      errorMessage: _errorMessage,
      onSave: _save,
      children: [
        if (_isRecording)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: semantic.dangerBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: semantic.dangerFg.withValues(alpha: 0.4)),
            ),
            child: Row(
              children: [
                Icon(Icons.fiber_manual_record, color: semantic.dangerFg, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${_formatSeconds(_recordSeconds)} / 01:00',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: semantic.dangerFg,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    backgroundColor: semantic.dangerFg,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _stopRecording,
                  icon: const Icon(Icons.stop_rounded, size: 18),
                  label: const Text('Detener'),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Cancelar grabación',
                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: _cancelRecording,
                  icon: Icon(Icons.close, color: semantic.dangerFg),
                ),
              ],
            ),
          )
        else if (_isTranscribing)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Transcribiendo nota de voz…',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ],
            ),
          )
        else
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: colorScheme.outlineVariant),
            ),
            child: Row(
              children: [
                SoftIconBox(
                  icon: Icons.mic_none_rounded,
                  color: colorScheme.primary,
                  size: 40,
                  iconSize: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Dicta un gasto, apunte o fumigada (funciona sin señal)',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: _isSaving ? null : _startRecording,
                  icon: const Icon(Icons.mic_none_rounded, size: 18),
                  label: const Text('Grabar voz'),
                ),
              ],
            ),
          ),
        if (voice != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: semantic.successBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: semantic.successFg.withValues(alpha: 0.35),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Sugerencia de voz',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: semantic.successFg,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Detectado: ${voice.intentLabel}'
                  '${voiceAmountCents != null ? ' · Bs ${ScaledDecimal.format(voiceAmountCents, scale: 2)}' : ''}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: semantic.successFg,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (jumpLabel != null) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      foregroundColor: semantic.successFg,
                      side: BorderSide(color: semantic.successFg),
                    ),
                    onPressed: _isSaving
                        ? null
                        : () => _openSuggestedDestination(voice),
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: Text(jumpLabel),
                  ),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        TextFormField(
          controller: _noteController,
          enabled: !_isSaving && !_isTranscribing,
          autofocus: false,
          maxLength: 300,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: '¿Qué pasó?',
            hintText: 'Ej. Le pagué Bs 350 al chofer del flete...',
          ),
          validator: (value) => value == null || value.trim().isEmpty
              ? 'Escribe una nota corta.'
              : null,
        ),
        const SizedBox(height: 12),
        FieldDecimalInput(
          controller: _amountController,
          enabled: !_isSaving && !_isTranscribing,
          showDecimalKey: true,
          decoration: const InputDecoration(
            labelText: 'Monto estimado en Bs (opcional)',
            prefixText: 'Bs ',
          ),
          validator: (value) {
            final text = value?.trim() ?? '';
            if (text.isEmpty) return null;
            final parsed = ScaledDecimal.tryParseLocale(
              text,
              scale: ScaledDecimal.centsScale,
              minValue: 1,
              maxValue: ScaledDecimal.maxCentsScale2,
            );
            return parsed == null ? 'Monto inválido.' : null;
          },
        ),
        const SizedBox(height: 12),
        FieldDateChips(
          controller: _dateController,
          label: 'Fecha',
          enabled: !_isSaving && !_isTranscribing,
          validator: (value) {
            final text = value?.trim() ?? '';
            if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)) {
              return 'Usa el formato AAAA-MM-DD.';
            }
            return null;
          },
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _isSaving || _isTranscribing
                  ? null
                  : () => _pickPhoto(ImageSource.camera),
              icon: const Icon(Icons.photo_camera_outlined),
              label: Text(_photoPath == null ? 'Tomar foto' : 'Cambiar foto'),
            ),
            OutlinedButton.icon(
              onPressed: _isSaving || _isTranscribing
                  ? null
                  : () => _pickPhoto(ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Galería'),
            ),
            if (_photoPath != null)
              TextButton.icon(
                onPressed: _isSaving || _isTranscribing
                    ? null
                    : () => setState(() => _photoPath = null),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Quitar foto'),
              ),
          ],
        ),
        if (_photoPath != null) ...[
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.file(
              File(_photoPath!),
              height: 96,
              width: double.infinity,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(
                height: 64,
                alignment: Alignment.center,
                color: colorScheme.surfaceContainerHigh,
                child: const Text('Foto adjunta lista para guardar.'),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
