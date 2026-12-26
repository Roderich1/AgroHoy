import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/widgets/status_badge.dart';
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
  });

  final String campaignId;
  final String kind;
  final OpenQueuedScan onReview;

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

  @override
  void initState() {
    super.initState();
    _jobs = ref.read(scanQueueProvider).watchJobs(widget.campaignId);
  }

  Future<void> _perform(
    Future<void> Function() action, {
    bool showProgress = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _showProgress = showProgress;
      _message = null;
    });
    try {
      await action();
    } on ScanQueueException catch (error) {
      if (mounted) {
        setState(
          () => _message = error.code == 'duplicate_page'
              ? 'El comprobante contiene una foto repetida.'
              : 'No se pudo completar la acción en la cola.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _message =
              'No se pudo abrir o procesar la foto. Comprueba su formato.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _capture(bool camera) => _perform(() async {
    final List<XFile> picked;
    if (camera) {
      final single = await _picker.pickImage(source: ImageSource.camera);
      picked = single == null ? [] : [single];
    } else {
      picked = await _picker.pickMultiImage();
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
  }, showProgress: true);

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

  Future<void> _enqueue() => _perform(() async {
    if (!_consent || _pages.isEmpty) return;
    await ref
        .read(scanQueueProvider)
        .enqueue(
          campaignId: widget.campaignId,
          kind: widget.kind,
          pages: [
            for (final page in _pages)
              ScanPageInput(page.image.bytes, page.digest),
          ],
        );
    if (!mounted) return;
    setState(() {
      _pages.clear();
      _consent = false;
      _message = 'Comprobante guardado en este teléfono.';
    });
    _kick();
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
    if (!mounted || result == null) return;
    if (result.disconnect) {
      await clearOcrConnection(ref);
    } else {
      await persistOcrConnection(
        ref,
        origin: result.origin!,
        token: result.token!,
        rememberToken: result.rememberToken,
      );
      if (mounted) _kick();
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
    final queue = ref.watch(scanQueueProvider);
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
                if (_message != null) Text(_message!),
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
                    if (origin != null)
                      Text('Servidor OCR: ${origin.host}'),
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
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _capture(true),
                      icon: const Icon(Icons.camera_alt_outlined),
                      label: const Text('Cámara'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _capture(false),
                      icon: const Icon(Icons.photo_library_outlined),
                      label: const Text('Añadir páginas'),
                    ),
                  ],
                ),
                for (var i = 0; i < _pages.length; i++)
                  ListTile(
                    leading: Image.memory(
                      _pages[i].image.bytes,
                      width: 46,
                      fit: BoxFit.contain,
                    ),
                    title: Text('Página ${i + 1}'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Girar 90°',
                          onPressed: _busy ? null : () => _rotate(i),
                          icon: const Icon(Icons.rotate_right),
                        ),
                        IconButton(
                          tooltip: 'Recortar y corregir perspectiva',
                          onPressed: _busy ? null : () => _crop(i),
                          icon: const Icon(Icons.crop),
                        ),
                        IconButton(
                          tooltip: 'Quitar página',
                          onPressed: _busy
                              ? null
                              : () => setState(() => _pages.removeAt(i)),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ),
                if (_pages.isNotEmpty) ...[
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
                  FilledButton(
                    onPressed: !_consent || _busy ? null : _enqueue,
                    child: const Text('Encolar comprobante'),
                  ),
                ],
                const SizedBox(height: 16),
                Text(
                  'Cola de esta campaña',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                StreamBuilder<List<ScanJob>>(
                  stream: _jobs,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return const Text('No se pudo leer la cola.');
                    }
                    if (!snapshot.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final jobs = snapshot.data!.where(
                      (job) => job.kind == widget.kind,
                    );
                    if (jobs.isEmpty) {
                      return const Text('No hay comprobantes encolados.');
                    }
                    return Column(
                      children: [
                        for (final job in jobs)
                          ListTile(
                            title: Text(_stateLabel(job.state)),
                            subtitle: Text(
                              'Escaneo ${job.id.split('-').first}',
                            ),
                            onTap:
                                !_busy &&
                                    (job.state == ScanJobStates.review ||
                                        job.state == ScanJobStates.confirmed)
                                ? () => _review(job)
                                : null,
                            trailing: job.state == ScanJobStates.confirmed
                                ? null
                                : Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (job.state == ScanJobStates.error)
                                        IconButton(
                                          tooltip: 'Reintentar',
                                          icon: const Icon(Icons.refresh),
                                          onPressed: _busy
                                              ? null
                                              : () => _perform(() async {
                                                  await queue.retry(job.id);
                                                  if (mounted) _kick();
                                                }),
                                        ),
                                      if (job.state != ScanJobStates.processing)
                                        IconButton(
                                          tooltip: 'Descartar',
                                          icon: const Icon(
                                            Icons.delete_outline,
                                          ),
                                          onPressed: _busy
                                              ? null
                                              : () => _perform(() async {
                                                  final confirmed =
                                                      await showDialog<bool>(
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
                                                                  Navigator.pop(
                                                                    dialog,
                                                                    false,
                                                                  ),
                                                              child: const Text(
                                                                'Cancelar',
                                                              ),
                                                            ),
                                                            FilledButton(
                                                              onPressed: () =>
                                                                  Navigator.pop(
                                                                    dialog,
                                                                    true,
                                                                  ),
                                                              child: const Text(
                                                                'Descartar',
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      );
                                                  if (confirmed == true) {
                                                    await queue.discard(job.id);
                                                  }
                                                }),
                                        ),
                                    ],
                                  ),
                          ),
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

  @override
  Widget build(BuildContext context) {
    if (widget.pages.isEmpty) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRect(
          child: SizedBox(
            height: 160,
            width: double.infinity,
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
        ),
        if (widget.pages.length > 1)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: 'Página anterior',
                onPressed: _index == 0 ? null : () => setState(() => _index--),
                icon: const Icon(Icons.chevron_left),
              ),
              Text('Página ${_index + 1} / ${widget.pages.length}'),
              IconButton(
                tooltip: 'Página siguiente',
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

final class _CropDialog extends StatefulWidget {
  const _CropDialog({required this.image});
  final ProcessedScanImage image;
  @override
  State<_CropDialog> createState() => _CropDialogState();
}

final class _CropDialogState extends State<_CropDialog> {
  final _corners = <Offset>[
    const Offset(.04, .04),
    const Offset(.96, .04),
    const Offset(.96, .96),
    const Offset(.04, .96),
  ];
  var _selected = 0;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Bordes del comprobante'),
    content: SizedBox(
      width: 300,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Arrastra cada esquina hasta el borde del papel.'),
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
                    return GestureDetector(
                      onPanStart: (e) {
                        final point = normal(e.localPosition);
                        for (var i = 0; i < _corners.length; i++) {
                          if ((_corners[i] - point).distance <
                              (_corners[_selected] - point).distance) {
                            _selected = i;
                          }
                        }
                      },
                      onPanUpdate: (e) => setState(
                        () => _corners[_selected] = normal(e.localPosition),
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.memory(widget.image.bytes, fit: BoxFit.fill),
                          CustomPaint(
                            painter: _CropGuide(
                              List.of(_corners),
                              guideColor: context.semanticColors.warningFg,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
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

final class _CropGuide extends CustomPainter {
  _CropGuide(this.points, {required this.guideColor});
  final List<Offset> points;
  final Color guideColor;
  @override
  void paint(Canvas canvas, Size size) {
    final scaled = [
      for (final p in points) Offset(p.dx * size.width, p.dy * size.height),
    ];
    final guide = Paint()
      ..color = guideColor
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    canvas.drawPath(Path()..addPolygon(scaled, true), guide);
    for (final p in scaled) {
      canvas.drawCircle(p, 8, guide);
    }
  }

  @override
  bool shouldRepaint(_CropGuide oldDelegate) => true;
}
