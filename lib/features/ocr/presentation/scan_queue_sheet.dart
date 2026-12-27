import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import '../../../core/platform/field_platform_bridge.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/widgets/photo_viewer_dialog.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/soft_icon_box.dart';
import '../../../core/widgets/status_badge.dart';
import '../../inventario/presentation/bodega_providers.dart'
    show formatKardexTimestamp;
import '../data/http_invoice_scanner_service.dart';
import '../data/scan_image_processor.dart';
import '../data/scan_queue_repository.dart';
import '../domain/scan_extraction.dart';
import 'scan_runtime.dart';

typedef ScanConfirmation = Future<String> Function(
  Future<String> Function() persist,
);

final class QueuedScanReview {
  const QueuedScanReview(this.extraction, this.pages, this.confirm);
  final ScanExtraction extraction;
  final List<Uint8List> pages;
  final ScanConfirmation confirm;
}

typedef OpenQueuedScan = Future<bool> Function(
  BuildContext context,
  QueuedScanReview review,
);

/// Opens the shared OCR/Gemini server connection dialog and persists any
/// user changes via [persistOcrConnection] or [clearOcrConnection].
Future<bool> showOcrConnectionDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final currentOrigin = ref.read(scanOriginProvider);
  final currentConnected = ref.read(scanSessionProvider) != null;
  final currentToken = ref.read(scanSessionProvider);
  final currentRemember = ref.read(ocrRememberTokenProvider);
  final testConnection = ref.read(ocrTestConnectionProvider);

  final result = await showDialog<_OcrConnectionAction>(
    context: context,
    builder: (_) => _OcrConnectionDialog(
      initialOrigin: currentOrigin,
      initialToken: currentRemember ? currentToken : null,
      initialRememberToken: currentRemember,
      isConnected: currentConnected,
      onTestConnection: testConnection,
    ),
  );
  if (result == null) return false;
  if (result.disconnect) {
    await clearOcrConnection(ref);
    return true;
  }
  await persistOcrConnection(
    ref,
    origin: result.origin!,
    token: result.token!,
    rememberToken: result.rememberToken,
  );
  return true;
}

Future<void> showScanQueueSheet(
  BuildContext context, {
  required String campaignId,
  required String kind,
  required OpenQueuedScan onReview,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) =>
        ScanQueueSheet(campaignId: campaignId, kind: kind, onReview: onReview),
  );
}

final class ScanQueueSheet extends ConsumerStatefulWidget {
  const ScanQueueSheet({
    super.key,
    required this.campaignId,
    required this.kind,
    required this.onReview,
    @visibleForTesting this.initialPages,
  });

  final String campaignId;
  final String kind;
  final OpenQueuedScan onReview;
  final List<ProcessedScanImage>? initialPages;

  @override
  ConsumerState<ScanQueueSheet> createState() => _ScanQueueSheetState();
}

final class _ScanQueueSheetState extends ConsumerState<ScanQueueSheet> {
  final _pages = <_CapturePage>[];
  final _processor = const ScanImageProcessor();
  final _picker = ImagePicker();
  late Stream<List<ScanJob>> _jobs;
  bool _busy = false;
  bool _showProgress = false;
  String? _message;
  bool _consent = false;
  bool _highPrecision = false;
  String? _activeJobId;
  String _thumbnailIdsKey = '';
  Map<String, Uint8List> _thumbnails = const <String, Uint8List>{};

  @override
  void initState() {
    super.initState();
    _jobs = ref.read(scanQueueProvider).watchJobs(widget.campaignId);
    final seedPages = widget.initialPages;
    if (seedPages != null) {
      for (final page in seedPages) {
        _pages.add(_CapturePage(page, page.sha256Hex));
      }
    }
  }

  Future<void> _perform(
    Future<void> Function() action, {
    bool showProgress = false,
    bool preserveMessageOnError = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _showProgress = showProgress;
      if (!preserveMessageOnError) {
        _message = null;
      }
    });
    try {
      await action();
    } on ScanQueueException catch (error) {
      if (mounted && !preserveMessageOnError) {
        setState(
          () => _message = error.code == 'duplicate_page'
              ? 'El comprobante contiene una foto repetida.'
              : 'No se pudo completar la acción en la cola.',
        );
      }
    } catch (_) {
      if (mounted && !preserveMessageOnError) {
        setState(
          () => _message =
              'No se pudo abrir o procesar la foto. Comprueba su formato.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scanDocument() async {
    if (_busy) return;
    final remaining = ScanQueueRepository.maxPages - _pages.length;
    if (remaining <= 0) {
      setState(() => _message = 'Se alcanzó el límite de páginas.');
      return;
    }

    var fallbackToCamera = false;
    await _perform(() async {
      try {
        final paths = await ref.read(documentScannerProvider)(
          maxPages: remaining,
        );
        if (!mounted || paths.isEmpty) return;
        final processor = ref.read(scanPhotoFileProcessorProvider);
        for (final path in paths) {
          if (!mounted) return;
          if (_pages.length >= ScanQueueRepository.maxPages) {
            setState(() => _message = 'Se alcanzó el límite de páginas.');
            break;
          }
          final prepared = await processor(path);
          if (!mounted) return;
          if (_pages.any((page) => page.digest == prepared.sha256Hex)) {
            setState(() => _message = 'La foto repetida no se añadió.');
          } else {
            setState(
              () => _pages.add(_CapturePage(prepared, prepared.sha256Hex)),
            );
          }
          if (path.contains('scanned_docs')) {
            try {
              final temp = File(path);
              if (await temp.exists()) {
                await temp.delete();
              }
            } catch (_) {
              // Best-effort temp cleanup.
            }
          }
        }
      } on DocumentScannerUnavailableException {
        fallbackToCamera = true;
      }
    }, showProgress: true);

    if (fallbackToCamera && mounted) {
      setState(
        () => _message =
            'Escáner automático no disponible en este equipo; abriendo cámara normal.',
      );
      await _capture(true, preserveMessageOnError: true);
    }
  }

  Future<void> _capture(
    bool camera, {
    bool preserveMessageOnError = false,
  }) => _perform(
    () async {
    final List<XFile> picked;
    if (camera) {
      final single = await _picker.pickImage(
        source: ImageSource.camera,
        maxWidth: 2400,
        maxHeight: 2400,
        imageQuality: 92,
      );
      picked = single == null ? [] : [single];
    } else {
      picked = await _picker.pickMultiImage(
        maxWidth: 2400,
        maxHeight: 2400,
        imageQuality: 92,
      );
    }
    for (final image in picked) {
      if (!mounted) return;
      if (_pages.length >= ScanQueueRepository.maxPages) {
        setState(() => _message = 'Se alcanzó el límite de páginas.');
        break;
      }
      if (await image.length() > 25 * 1024 * 1024) {
        setState(() => _message = 'Una foto es demasiado grande.');
        continue;
      }
      final prepared = await _processor.process(await image.readAsBytes());
      if (!mounted) return;
      if (_pages.any((page) => page.digest == prepared.sha256Hex)) {
        setState(() => _message = 'La foto repetida no se añadió.');
      } else {
        setState(() => _pages.add(_CapturePage(prepared, prepared.sha256Hex)));
      }
    }
  }, showProgress: true, preserveMessageOnError: preserveMessageOnError);

  Future<void> _rotate(int index) => _perform(() async {
    final page = _pages[index];
    final rotated = await _processor.process(page.image.bytes, quarterTurns: 1);
    if (mounted) {
      setState(() => _pages[index] = _CapturePage(rotated, page.digest));
    }
  }, showProgress: true);

  Future<void> _crop(int index) => _perform(() async {
    final page = _pages[index];
    final crop = await showDialog<ScanCrop>(
      context: context,
      builder: (_) => _CropDialog(image: page.image),
    );
    if (crop == null || !mounted) return;
    final adjusted = await _processor.process(page.image.bytes, crop: crop);
    if (mounted) {
      setState(() => _pages[index] = _CapturePage(adjusted, page.digest));
    }
  });

  void _movePage(int from, int to) {
    if (from < 0 ||
        to < 0 ||
        from >= _pages.length ||
        to >= _pages.length ||
        from == to) {
      return;
    }
    setState(() {
      final moved = _pages.removeAt(from);
      _pages.insert(to, moved);
    });
  }

  Future<void> _retryHighPrecision(
    ScanQueueRepository queue,
    String jobId,
  ) => _perform(() async {
    ref.read(highPrecisionScanJobsProvider.notifier).mark(jobId);
    await queue.retry(jobId);
    if (mounted) _kick();
  });

  Future<void> _editFailedJobPhotos(
    ScanQueueRepository queue,
    String jobId,
  ) => _perform(() async {
    final storedPages = await queue.getPages(jobId);
    if (!mounted) return;
    for (final page in storedPages) {
      if (_pages.length >= ScanQueueRepository.maxPages) {
        break;
      }
      if (_pages.any((existing) => existing.digest == page.sha256Hex)) {
        continue;
      }
      var width = 1000;
      var height = 1000;
      try {
        final info = img.findDecoderForData(page.bytes)?.startDecode(page.bytes);
        if (info != null && info.width > 0 && info.height > 0) {
          width = info.width;
          height = info.height;
        }
      } catch (_) {
        // Keep safe fallback dimensions when header probe fails.
      }
      _pages.add(
        _CapturePage(
          ProcessedScanImage(
            bytes: page.bytes,
            width: width,
            height: height,
            sha256Hex: page.sha256Hex,
          ),
          page.sha256Hex,
        ),
      );
    }
    await queue.discard(jobId);
    ref.read(highPrecisionScanJobsProvider.notifier).clear(jobId);
    if (!mounted) return;
    setState(() {
      _message =
          'Fotos cargadas arriba. Rótalas, recórtalas o agrega una toma más nítida.';
    });
  });

  Future<void> _enqueue({
    required Uri? origin,
    required bool isConnected,
    required bool hostConsented,
  }) => _perform(() async {
    if ((!_consent && !hostConsented) || _pages.isEmpty) return;
    final useHighPrecision = _highPrecision;
    final jobId = await ref
        .read(scanQueueProvider)
        .enqueue(
          campaignId: widget.campaignId,
          kind: widget.kind,
          pages: [
            for (final page in _pages)
              ScanPageInput(page.image.bytes, page.digest),
          ],
        );
    if (useHighPrecision) {
      ref.read(highPrecisionScanJobsProvider.notifier).mark(jobId);
    }
    if (origin != null && !hostConsented) {
      await rememberOcrHostConsent(ref, origin.host);
    }
    unawaited(
      requestNotificationPermissionOnceIfAndroid(
        ref.read(fieldPlatformBridgeProvider),
      ),
    );
    if (!mounted) return;
    setState(() {
      _pages.clear();
      _consent = false;
      _highPrecision = false;
      _activeJobId = isConnected ? jobId : null;
      _message = isConnected
          ? null
          : 'Comprobante guardado en cola offline.';
    });
    _kick();
  });

  void _ensureThumbnailsLoaded(List<ScanJob> jobs) {
    final ids = jobs.map((j) => j.id).toList(growable: false)..sort();
    final key = ids.join('|');
    if (key == _thumbnailIdsKey) return;
    _thumbnailIdsKey = key;
    if (ids.isEmpty) {
      if (_thumbnails.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _thumbnails = const <String, Uint8List>{});
        });
      }
      return;
    }
    final queue = ref.read(scanQueueProvider);
    unawaited(
      queue.getFirstPageThumbnails(ids).then((loaded) {
        if (!mounted || _thumbnailIdsKey != key) return;
        setState(() => _thumbnails = loaded);
      }).catchError((Object _) {
        // Fallback silently to SoftIconBox on thumbnail load failure.
      }),
    );
  }

  Future<void> _purgeConfirmed() => _perform(() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('¿Limpiar historial confirmado?'),
        content: const Text(
          'Se eliminarán solo los escaneos ya confirmados y sus copias en la cola. Las compras, ventas o gastos registrados no se modifican.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Limpiar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final removed = await ref
        .read(scanQueueProvider)
        .purgeConfirmedHistory(
          campaignId: widget.campaignId,
          kind: widget.kind,
        );
    if (!mounted) return;
    setState(() {
      if (removed > 0) {
        _message = removed == 1
            ? 'Se limpió 1 registro confirmado.'
            : 'Se limpiaron $removed registros confirmados.';
      }
    });
  });

  void _kick() {
    final worker = ref.read(scanRuntimeProvider);
    if (worker != null) {
      unawaited(
        worker.drain().catchError((Object _) {
          // The foreground runner can reclaim an interrupted job.
        }),
      );
    }
  }

  Future<void> _configureConnection() async {
    final updated = await showOcrConnectionDialog(context, ref);
    if (updated && mounted && ref.read(scanSessionProvider) != null) {
      _kick();
    }
  }

  Future<void> _review(ScanJob job) => _perform(() async {
    final queue = ref.read(scanQueueProvider);
    final pages = [for (final page in await queue.getPages(job.id)) page.bytes];
    if (!mounted) return;
    if (job.state == ScanJobStates.confirmed) {
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Comprobante confirmado'),
          content: ScanPhotoViewer(pages: pages),
        ),
      );
      return;
    }
    final json = jsonDecode(job.resultJson!);
    if (json is! Map<String, Object?>) {
      throw const FormatException('Invalid extraction');
    }
    await widget.onReview(
      context,
      QueuedScanReview(
        ScanExtraction.fromJson(json),
        pages,
        (action) => queue.confirm(job.id, action),
      ),
    );
  });

  @override
  Widget build(BuildContext context) {
    final origin = ref.watch(scanOriginProvider);
    final connected = ref.watch(scanSessionProvider) != null;
    final isConnected = origin != null && connected;
    final consentedHosts = ref.watch(ocrConsentedHostsProvider);
    final hostConsented =
        origin != null && consentedHosts.contains(origin.host.toLowerCase());
    final canSubmitPages = (_consent || hostConsented) && !_busy;
    final queue = ref.watch(scanQueueProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.88,
      child: Column(
        children: [
          ListTile(
            title: const Text('Escaneo de comprobantes'),
            trailing: IconButton(
              tooltip: 'Cerrar',
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close),
            ),
          ),
          if (_busy && _showProgress) const LinearProgressIndicator(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_message != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(_message!),
                  ),
                  const SizedBox(height: 10),
                ],
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    StatusBadge(
                      label: isConnected
                          ? 'Conectado'
                          : 'Solo offline (en cola)',
                      backgroundColor: isConnected
                          ? semantic.successBg
                          : semantic.neutralBg,
                      foregroundColor: isConnected
                          ? semantic.successFg
                          : semantic.neutralFg,
                    ),
                    if (origin != null) Text('Servidor OCR: ${origin.host}'),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: _busy ? null : _configureConnection,
                      icon: const Icon(Icons.settings_outlined),
                      label: const Text('Configurar conexión OCR'),
                    ),
                    if (isConnected)
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: _busy
                            ? null
                            : () => unawaited(clearOcrConnection(ref)),
                        child: const Text('Desconectar'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: _busy ? null : _scanDocument,
                      icon: const Icon(Icons.document_scanner_outlined),
                      label: const Text('Escanear documento'),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: _busy ? null : () => _capture(true),
                      icon: const Icon(Icons.camera_alt_outlined),
                      label: const Text('Cámara'),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: _busy ? null : () => _capture(false),
                      icon: const Icon(Icons.photo_library_outlined),
                      label: const Text('Añadir páginas'),
                    ),
                  ],
                ),
                for (var i = 0; i < _pages.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Tooltip(
                              message: 'Ampliar página',
                              child: InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: _busy
                                    ? null
                                    : () => showMemoryPhotoViewerDialog(
                                          context,
                                          pages: [
                                            for (final p in _pages)
                                              p.image.bytes,
                                          ],
                                          initialIndex: i,
                                          title: 'Vista previa',
                                        ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.memory(
                                    _pages[i].image.bytes,
                                    width: 46,
                                    height: 46,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Página ${i + 1}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Girar 90°',
                              constraints: const BoxConstraints(
                                minWidth: 48,
                                minHeight: 48,
                              ),
                              onPressed: _busy ? null : () => _rotate(i),
                              icon: const Icon(Icons.rotate_right),
                            ),
                            IconButton(
                              tooltip: 'Recortar y corregir perspectiva',
                              constraints: const BoxConstraints(
                                minWidth: 48,
                                minHeight: 48,
                              ),
                              onPressed: _busy ? null : () => _crop(i),
                              icon: const Icon(Icons.crop),
                            ),
                            IconButton(
                              tooltip: 'Quitar página',
                              constraints: const BoxConstraints(
                                minWidth: 48,
                                minHeight: 48,
                              ),
                              onPressed: _busy
                                  ? null
                                  : () => setState(() => _pages.removeAt(i)),
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                        if (_pages.length > 1)
                          Wrap(
                            alignment: WrapAlignment.end,
                            spacing: 2,
                            runSpacing: 2,
                            children: [
                              IconButton(
                                tooltip: 'Subir página',
                                constraints: const BoxConstraints(
                                  minWidth: 48,
                                  minHeight: 48,
                                ),
                                onPressed: _busy || i == 0
                                    ? null
                                    : () => _movePage(i, i - 1),
                                icon: const Icon(Icons.arrow_upward),
                              ),
                              IconButton(
                                tooltip: 'Bajar página',
                                constraints: const BoxConstraints(
                                  minWidth: 48,
                                  minHeight: 48,
                                ),
                                onPressed: _busy || i == _pages.length - 1
                                    ? null
                                    : () => _movePage(i, i + 1),
                                icon: const Icon(Icons.arrow_downward),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                if (_pages.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilterChip(
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      selected: _highPrecision,
                      onSelected: _busy
                          ? null
                          : (v) => setState(() => _highPrecision = v),
                      avatar: const Icon(Icons.auto_awesome_outlined, size: 18),
                      label: const Text(
                        'Alta precisión (notas tachadas o borrosas)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  if (hostConsented)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: semantic.successBg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.verified_user_outlined,
                            size: 18,
                            color: semantic.successFg,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Envío autorizado para ${origin.host}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: semantic.successFg,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    CheckboxListTile(
                      value: _consent,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        origin == null
                            ? 'Preparar para enviar al servidor OCR cuando esté configurado y haya sesión.'
                            : 'Autorizar el envío de estas páginas a ${origin.host} al recuperar la conexión.',
                      ),
                      onChanged: _busy
                          ? null
                          : (v) => setState(() => _consent = v ?? false),
                    ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                    onPressed: !canSubmitPages
                        ? null
                        : () => _enqueue(
                            origin: origin,
                            isConnected: isConnected,
                            hostConsented: hostConsented,
                          ),
                    icon: Icon(
                      isConnected
                          ? Icons.send_outlined
                          : Icons.cloud_queue_outlined,
                    ),
                    label: Text(
                      isConnected
                          ? 'Enviar a escanear'
                          : 'Guardar en cola offline',
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                StreamBuilder<List<ScanJob>>(
                  stream: _jobs,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return const Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SectionHeader(title: 'Cola de esta campaña'),
                          SizedBox(height: 8),
                          Text('No se pudo leer la cola.'),
                        ],
                      );
                    }
                    if (!snapshot.hasData) {
                      return const Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SectionHeader(title: 'Cola de esta campaña'),
                          SizedBox(height: 12),
                          Center(child: CircularProgressIndicator()),
                        ],
                      );
                    }
                    final jobs = snapshot.data!
                        .where((job) => job.kind == widget.kind)
                        .toList(growable: false);
                    _ensureThumbnailsLoaded(jobs);
                    final confirmedCount = jobs
                        .where((job) => job.state == ScanJobStates.confirmed)
                        .length;
                    final activeJob = _activeJobId == null
                        ? null
                        : jobs
                              .where((job) => job.id == _activeJobId)
                              .firstOrNull;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (activeJob != null) ...[
                          _buildActiveJobBanner(activeJob, queue),
                          const SizedBox(height: 12),
                        ],
                        SectionHeader(
                          title: 'Cola de esta campaña',
                          trailing: confirmedCount > 0
                              ? TextButton(
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(48, 48),
                                  ),
                                  onPressed: _busy ? null : _purgeConfirmed,
                                  child: const Text('Limpiar confirmados'),
                                )
                              : null,
                        ),
                        const SizedBox(height: 8),
                        if (jobs.isEmpty)
                          Text(
                            'No hay comprobantes encolados.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          )
                        else
                          for (final job in jobs) ...[
                            _buildJobCard(job, queue),
                            const SizedBox(height: 8),
                          ],
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActiveJobBanner(ScanJob job, ScanQueueRepository queue) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    if (job.state == ScanJobStates.pending ||
        job.state == ScanJobStates.processing) {
      return Card(
        color: colorScheme.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.document_scanner_outlined,
                    size: 20,
                    color: colorScheme.onPrimaryContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Leyendo comprobante con Gemini…',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const LinearProgressIndicator(),
            ],
          ),
        ),
      );
    }

    if (job.state == ScanJobStates.review) {
      final summary = _summarizeJob(job);
      return Card(
        color: semantic.successBg,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.check_circle_outline,
                    size: 20,
                    color: semantic.successFg,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Comprobante listo',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: semantic.successFg,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                summary,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: semantic.successFg,
                ),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: _busy ? null : () => _review(job),
                icon: const Icon(Icons.visibility_outlined),
                label: const Text('Revisar ahora'),
              ),
            ],
          ),
        ),
      );
    }

    if (job.state == ScanJobStates.error) {
      return Card(
        color: semantic.dangerBg,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _humanErrorMessage(job.errorCode),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: semantic.dangerFg,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: semantic.dangerFg,
                ),
                onPressed: _busy
                    ? null
                    : () => _perform(() async {
                        await queue.retry(job.id);
                        if (mounted) _kick();
                      }),
                icon: const Icon(Icons.refresh),
                label: const Text('Reintentar'),
              ),
            ],
          ),
        ),
      );
    }

    return const SizedBox.shrink();
  }

  Widget _buildJobCard(ScanJob job, ScanQueueRepository queue) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final thumbBytes = _thumbnails[job.id];
    final (badgeBg, badgeFg) = switch (job.state) {
      ScanJobStates.review => (semantic.successBg, semantic.successFg),
      ScanJobStates.error => (semantic.dangerBg, semantic.dangerFg),
      ScanJobStates.processing => (
        colorScheme.primaryContainer,
        colorScheme.onPrimaryContainer,
      ),
      ScanJobStates.confirmed => (semantic.neutralBg, semantic.neutralFg),
      _ => (semantic.warningBg, semantic.warningFg),
    };
    final summaryText = job.state == ScanJobStates.error
        ? _humanErrorMessage(job.errorCode)
        : _summarizeJob(job);
    final canOpen =
        !_busy &&
        (job.state == ScanJobStates.review ||
            job.state == ScanJobStates.confirmed);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: canOpen ? () => _review(job) : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (thumbBytes != null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.memory(
                        thumbBytes,
                        width: 48,
                        height: 48,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => SoftIconBox(
                          icon: _kindIcon(job.kind),
                          color: badgeFg,
                          size: 48,
                          iconSize: 22,
                          borderRadius: 10,
                        ),
                      ),
                    )
                  else
                    SoftIconBox(
                      icon: _kindIcon(job.kind),
                      color: badgeFg,
                      size: 48,
                      iconSize: 22,
                      borderRadius: 10,
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        StatusBadge(
                          label: _stateLabel(job.state),
                          backgroundColor: badgeBg,
                          foregroundColor: badgeFg,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          summaryText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: job.state == ScanJobStates.error
                                ? semantic.dangerFg
                                : colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          formatKardexTimestamp(job.createdAt),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (job.state == ScanJobStates.confirmed)
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Icon(
                        Icons.check_circle_outline,
                        color: semantic.successFg,
                        size: 22,
                      ),
                    )
                  else
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (job.state == ScanJobStates.review)
                          Icon(
                            Icons.chevron_right,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        if (job.state != ScanJobStates.processing)
                          IconButton(
                            tooltip: 'Descartar',
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            icon: const Icon(Icons.delete_outline),
                            onPressed: _busy
                                ? null
                                : () => _perform(() async {
                                    final confirmed = await showDialog<bool>(
                                      context: context,
                                      builder: (dialog) => AlertDialog(
                                        title: const Text(
                                          'Descartar escaneo local',
                                        ),
                                        content: const Text(
                                          'Se eliminarán estas páginas y el borrador, sin crear un comprobante.',
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(dialog, false),
                                            child: const Text('Cancelar'),
                                          ),
                                          FilledButton(
                                            onPressed: () =>
                                                Navigator.pop(dialog, true),
                                            child: const Text('Descartar'),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (confirmed == true) {
                                      await queue.discard(job.id);
                                      ref
                                          .read(
                                            highPrecisionScanJobsProvider
                                                .notifier,
                                          )
                                          .clear(job.id);
                                    }
                                  }),
                          ),
                      ],
                    ),
                ],
              ),
              if (job.state == ScanJobStates.error) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    Tooltip(
                      message: 'Reintentar',
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: _busy
                            ? null
                            : () => _perform(() async {
                                ref
                                    .read(
                                      highPrecisionScanJobsProvider.notifier,
                                    )
                                    .clear(job.id);
                                await queue.retry(job.id);
                                if (mounted) _kick();
                              }),
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('Reintentar'),
                      ),
                    ),
                    Tooltip(
                      message: 'Reintentar con alta precisión',
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: _busy
                            ? null
                            : () => _retryHighPrecision(queue, job.id),
                        icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                        label: const Text('Alta precisión'),
                      ),
                    ),
                    Tooltip(
                      message: 'Editar fotos y reintentar',
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: _busy
                            ? null
                            : () => _editFailedJobPhotos(queue, job.id),
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: const Text('Editar fotos'),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  IconData _kindIcon(String kind) => switch (kind) {
    'grain' => Icons.agriculture_outlined,
    'quick_expense' => Icons.payments_outlined,
    _ => Icons.receipt_long_outlined,
  };

  String _kindLabel(String kind) => switch (kind) {
    'grain' => 'Liquidación de grano',
    'quick_expense' => 'Gasto rápido',
    _ => 'Nota de compra',
  };

  String _humanErrorMessage(String? errorCode) => switch (errorCode) {
    'unauthorized' ||
    'authentication_required' ||
    'auth_required' ||
    'forbidden' =>
      'Token inválido o sesión expirada. Revisa la conexión OCR.',
    'network' => 'Sin conexión con el servidor OCR.',
    'timeout' => 'El servidor tardó demasiado. Intenta nuevamente.',
    'rate_limited' =>
      'Límite temporal alcanzado. Espera un minuto y reintenta.',
    'request_too_large' ||
    'too_large' => 'Las fotos superan el tamaño permitido.',
    'invalid_extraction' || 'invalid_response' || 'invalid_result' =>
      'No se pudo leer con claridad. Reintenta o toma una foto más nítida.',
    'unavailable' || 'server_error' || 'remote_error' =>
      'El servidor OCR no respondió. Intenta nuevamente.',
    _ => 'No se pudo completar el escaneo.',
  };

  String _summarizeJob(ScanJob job) {
    final raw = job.resultJson;
    if (raw == null || raw.trim().isEmpty) {
      return _kindLabel(job.kind);
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) {
        return _kindLabel(job.kind);
      }
      final rawHeader = decoded['header'];
      final header = rawHeader is Map ? rawHeader : const <String, Object?>{};
      final rawLines = decoded['lines'];
      final lineCount = rawLines is List ? rawLines.length : 0;
      String? str(Object? v) {
        if (v is! String) return null;
        final t = v.trim();
        return t.isEmpty ? null : t;
      }

      String? money(Object? totalRaw, Object? currencyRaw) {
        final amount = str(totalRaw);
        if (amount == null) return null;
        final currency = str(currencyRaw)?.toUpperCase();
        final prefix = currency == 'USD' ? r'$us ' : 'Bs ';
        return '$prefix$amount';
      }

      final parts = <String>[];
      switch (job.kind) {
        case 'grain':
          if (str(header['industry']) case final industry?) {
            parts.add(industry);
          }
          if (lineCount > 0) {
            parts.add(lineCount == 1 ? '1 viaje' : '$lineCount viajes');
          }
          if (money(header['total'], 'BOB') case final total?) {
            parts.add(total);
          }
        case 'quick_expense':
          if (str(header['supplier']) case final supplier?) {
            parts.add(supplier);
          }
          if (money(header['total'], header['currency']) case final total?) {
            parts.add(total);
          }
          if (str(header['notes']) case final notes?) {
            parts.add(notes);
          }
        default:
          if (str(header['supplier']) case final supplier?) {
            parts.add(supplier);
          }
          if (str(header['number']) case final number?) {
            parts.add('Nota $number');
          }
          if (money(header['total'], header['currency']) case final total?) {
            parts.add(total);
          }
          if (lineCount > 0) {
            parts.add(lineCount == 1 ? '1 ítem' : '$lineCount ítems');
          }
      }
      return parts.isEmpty ? _kindLabel(job.kind) : parts.join(' · ');
    } catch (_) {
      return _kindLabel(job.kind);
    }
  }

  String _stateLabel(String state) => switch (state) {
    ScanJobStates.pending => 'Pendiente de conexión',
    ScanJobStates.processing => 'Procesando',
    ScanJobStates.review => 'Listo para revisar',
    ScanJobStates.confirmed => 'Confirmado',
    _ => 'Error de escaneo',
  };
}

final class _CapturePage {
  const _CapturePage(this.image, this.digest);
  final ProcessedScanImage image;
  final String digest;
}

final class _OcrConnectionAction {
  const _OcrConnectionAction.connect(
    this.origin,
    this.token, {
    required this.rememberToken,
  }) : disconnect = false;
  const _OcrConnectionAction.disconnect()
    : origin = null,
      token = null,
      rememberToken = false,
      disconnect = true;

  final Uri? origin;
  final String? token;
  final bool rememberToken;
  final bool disconnect;
}

final class _OcrConnectionDialog extends StatefulWidget {
  const _OcrConnectionDialog({
    required this.initialOrigin,
    required this.isConnected,
    required this.onTestConnection,
    this.initialToken,
    this.initialRememberToken = false,
  });

  final Uri? initialOrigin;
  final String? initialToken;
  final bool initialRememberToken;
  final bool isConnected;
  final Future<OcrHealthStatus> Function(Uri origin, String token)
  onTestConnection;

  @override
  State<_OcrConnectionDialog> createState() => _OcrConnectionDialogState();
}

final class _OcrConnectionDialogState extends State<_OcrConnectionDialog> {
  late final TextEditingController _originController;
  late final TextEditingController _tokenController;
  late bool _rememberToken;
  bool _testing = false;
  String? _error;
  String? _statusMessage;
  bool _statusIsSuccess = false;

  @override
  void initState() {
    super.initState();
    _originController = TextEditingController(
      text: widget.initialOrigin?.toString() ?? '',
    );
    _tokenController = TextEditingController(text: widget.initialToken ?? '');
    _rememberToken = widget.initialRememberToken;
  }

  @override
  void dispose() {
    _originController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  ({Uri origin, String token})? _validateInputs() {
    final rawOrigin = _originController.text.trim();
    final parsedOrigin = rawOrigin.isEmpty
        ? widget.initialOrigin
        : parseOcrOriginUri(rawOrigin);
    if (parsedOrigin == null) {
      setState(() {
        _statusMessage = null;
        _error =
            'Ingresa una URL HTTPS válida sin ruta ni parámetros (ej. https://ocr.ejemplo.com).';
      });
      return null;
    }
    final token = _tokenController.text.trim();
    if (token.isEmpty) {
      setState(() {
        _statusMessage = null;
        _error = 'Ingresa el token de sesión del servidor OCR.';
      });
      return null;
    }
    return (origin: parsedOrigin, token: token);
  }

  String _providerLabel(String provider) => switch (provider.toLowerCase()) {
    'gemini' => 'Gemini',
    'openai' => 'OpenAI',
    _ => provider,
  };

  String _mapHealthError(ScanTransportException error) => switch (error.code) {
    'unauthorized' || 'authentication_required' => 'Token inválido',
    'network' => 'Sin conexión con el servidor',
    'timeout' => 'Tiempo de espera agotado',
    'unavailable' || 'rate_limited' => 'Servidor no disponible',
    _ => 'Respuesta inválida del servidor',
  };

  Future<void> _testConnection() async {
    final inputs = _validateInputs();
    if (inputs == null) return;
    setState(() {
      _testing = true;
      _error = null;
      _statusMessage = null;
    });
    try {
      final status = await widget.onTestConnection(inputs.origin, inputs.token);
      if (!mounted) return;
      setState(() {
        _testing = false;
        _statusIsSuccess = true;
        _statusMessage =
            'Conectado · ${_providerLabel(status.provider)} (${status.model})';
      });
    } on ScanTransportException catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _statusIsSuccess = false;
        _statusMessage = _mapHealthError(e);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _statusIsSuccess = false;
        _statusMessage = 'Respuesta inválida del servidor';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final semantic = context.semanticColors;
    return AlertDialog(
      title: const Text('Configurar conexión OCR'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'La URL se guarda localmente. El token solo se guarda en almacenamiento privado si activas la opción; nunca entra en respaldos ni nube.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _originController,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'URL HTTPS del servidor OCR',
                hintText: 'https://ocr.ejemplo.com',
                helperText: 'Opcional: reemplaza AGROHOY_OCR_ORIGIN en sesión.',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _tokenController,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: 'Token de operador del servidor OCR',
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _rememberToken,
              onChanged: _testing
                  ? null
                  : (value) => setState(() => _rememberToken = value),
              title: const Text('Recordar token en este teléfono'),
              subtitle: const Text(
                'Solo en almacenamiento privado local; nunca en respaldos ni nube',
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: _testing ? null : _testConnection,
              icon: _testing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.wifi_tethering_outlined),
              label: const Text('Probar conexión'),
            ),
            if (_statusMessage != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: _statusIsSuccess
                      ? semantic.successBg
                      : semantic.dangerBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _statusMessage!,
                  style: TextStyle(
                    color: _statusIsSuccess
                        ? semantic.successFg
                        : semantic.dangerFg,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _testing ? null : () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        if (widget.isConnected)
          TextButton(
            onPressed: _testing
                ? null
                : () => Navigator.pop(
                    context,
                    const _OcrConnectionAction.disconnect(),
                  ),
            child: const Text('Desconectar'),
          ),
        FilledButton(
          onPressed: _testing
              ? null
              : () {
                  final inputs = _validateInputs();
                  if (inputs == null) return;
                  Navigator.pop(
                    context,
                    _OcrConnectionAction.connect(
                      inputs.origin,
                      inputs.token,
                      rememberToken: _rememberToken,
                    ),
                  );
                },
          child: const Text('Guardar y conectar'),
        ),
      ],
    );
  }
}

final class ScanPhotoViewer extends StatefulWidget {
  const ScanPhotoViewer({super.key, required this.pages});
  final List<Uint8List> pages;
  @override
  State<ScanPhotoViewer> createState() => _ScanPhotoViewerState();
}

final class _ScanPhotoViewerState extends State<ScanPhotoViewer> {
  var _index = 0;

  void _openFullscreen() {
    showMemoryPhotoViewerDialog(
      context,
      pages: widget.pages,
      initialIndex: _index,
      title: 'Comprobante escaneado',
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.pages.isEmpty) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: 220,
            width: double.infinity,
            child: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _openFullscreen,
                  child: InteractiveViewer(
                    key: ValueKey(_index),
                    maxScale: 5,
                    child: Image.memory(
                      widget.pages[_index],
                      fit: BoxFit.contain,
                      semanticLabel: 'Foto del comprobante',
                    ),
                  ),
                ),
                Positioned(
                  top: 6,
                  right: 6,
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      color: Colors.black54,
                      shape: BoxShape.circle,
                    ),
                    child: IconButton(
                      tooltip: 'Ver foto en pantalla completa',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      onPressed: _openFullscreen,
                      icon: const Icon(
                        Icons.fullscreen_rounded,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (widget.pages.length > 1)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: 'Página anterior',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: _index == 0 ? null : () => setState(() => _index--),
                icon: const Icon(Icons.chevron_left),
              ),
              Text('Página ${_index + 1} / ${widget.pages.length}'),
              IconButton(
                tooltip: 'Página siguiente',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: _index == widget.pages.length - 1
                    ? null
                    : () => setState(() => _index++),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
      ],
    );
  }
}

/// Opens the receipt corner-crop dialog. Exposed for widget testing.
@visibleForTesting
Future<ScanCrop?> showScanCropDialog(
  BuildContext context, {
  required ProcessedScanImage image,
}) {
  return showDialog<ScanCrop>(
    context: context,
    builder: (_) => _CropDialog(image: image),
  );
}

final class _CropDialog extends StatefulWidget {
  const _CropDialog({required this.image});
  final ProcessedScanImage image;
  @override
  State<_CropDialog> createState() => _CropDialogState();
}

final class _CropDialogState extends State<_CropDialog> {
  static const _defaultCorners = <Offset>[
    Offset(.05, .05),
    Offset(.95, .05),
    Offset(.95, .95),
    Offset(.05, .95),
  ];

  final _corners = <Offset>[..._defaultCorners];
  var _selected = 0;

  void _resetCorners() {
    setState(() {
      for (var i = 0; i < _defaultCorners.length; i++) {
        _corners[i] = _defaultCorners[i];
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final handleAccent = Theme.of(context).colorScheme.primary;
    return AlertDialog(
      title: const Text('Bordes del comprobante'),
      content: SizedBox(
        width: 300,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Arrastra cada esquina hasta el borde del papel.'),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 300),
                child: AspectRatio(
                  aspectRatio: widget.image.width / widget.image.height,
                  child: LayoutBuilder(
                    builder: (context, sizes) {
                      Offset normal(Offset p) => Offset(
                        (p.dx / sizes.maxWidth).clamp(0.0, 1.0),
                        (p.dy / sizes.maxHeight).clamp(0.0, 1.0),
                      );
                      void pickCorner(Offset localPosition) {
                        final point = normal(localPosition);
                        for (var i = 0; i < _corners.length; i++) {
                          if ((_corners[i] - point).distance <
                              (_corners[_selected] - point).distance) {
                            _selected = i;
                          }
                        }
                      }

                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          GestureDetector(
                            onPanStart: (e) => pickCorner(e.localPosition),
                            onPanUpdate: (e) => setState(
                              () =>
                                  _corners[_selected] = normal(e.localPosition),
                            ),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Image.memory(
                                  widget.image.bytes,
                                  fit: BoxFit.fill,
                                ),
                                CustomPaint(
                                  painter: _CropGuide(
                                    List.of(_corners),
                                    guideColor:
                                        context.semanticColors.warningFg,
                                    accentColor: handleAccent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          for (var i = 0; i < _corners.length; i++)
                            Positioned(
                              left: (_corners[i].dx * sizes.maxWidth - 24)
                                  .clamp(-12.0, sizes.maxWidth - 36.0),
                              top: (_corners[i].dy * sizes.maxHeight - 24)
                                  .clamp(-12.0, sizes.maxHeight - 36.0),
                              child: Semantics(
                                label: 'Esquina ${i + 1}',
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onPanStart: (_) => _selected = i,
                                  onPanUpdate: (e) => setState(() {
                                    final next =
                                        _corners[i] +
                                        Offset(
                                          e.delta.dx / sizes.maxWidth,
                                          e.delta.dy / sizes.maxHeight,
                                        );
                                    _corners[i] = Offset(
                                      next.dx.clamp(0.0, 1.0),
                                      next.dy.clamp(0.0, 1.0),
                                    );
                                  }),
                                  child: const SizedBox(width: 48, height: 48),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: _resetCorners,
                  icon: const Icon(Icons.restart_alt, size: 18),
                  label: const Text('Restablecer bordes'),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () {
            math.Point<double> point(int i) =>
                math.Point(_corners[i].dx, _corners[i].dy);
            Navigator.pop(
              context,
              ScanCrop(
                topLeft: point(0),
                topRight: point(1),
                bottomRight: point(2),
                bottomLeft: point(3),
              ),
            );
          },
          child: const Text('Aplicar recorte'),
        ),
      ],
    );
  }
}

final class _CropGuide extends CustomPainter {
  _CropGuide(
    this.points, {
    required this.guideColor,
    required this.accentColor,
  });
  final List<Offset> points;
  final Color guideColor;
  final Color accentColor;
  @override
  void paint(Canvas canvas, Size size) {
    final scaled = [
      for (final p in points) Offset(p.dx * size.width, p.dy * size.height),
    ];
    final borderShadow = Paint()
      ..color = Colors.black54
      ..strokeWidth = 4
      ..style = PaintingStyle.stroke;
    final guide = Paint()
      ..color = guideColor
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final polygon = Path()..addPolygon(scaled, true);
    canvas.drawPath(polygon, borderShadow);
    canvas.drawPath(polygon, guide);

    final outerDark = Paint()
      ..color = Colors.black87
      ..style = PaintingStyle.fill;
    final whiteRing = Paint()
      ..color = Colors.white
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final innerCore = Paint()
      ..color = accentColor
      ..style = PaintingStyle.fill;
    for (final p in scaled) {
      canvas.drawCircle(p, 11, outerDark);
      canvas.drawCircle(p, 9, whiteRing);
      canvas.drawCircle(p, 6, innerCore);
    }
  }

  @override
  bool shouldRepaint(_CropGuide oldDelegate) => true;
}
