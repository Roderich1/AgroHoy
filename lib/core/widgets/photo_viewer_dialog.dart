import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

/// Opens a clean fullscreen photo viewer on a dark background with pinch/pan
/// zoom support (`0.8x` to `4.5x`) and an accessible `48×48` close control.
Future<void> showPhotoViewerDialog(
  BuildContext context, {
  required String filePath,
  String? title,
}) {
  return showDialog<void>(
    context: context,
    useSafeArea: false,
    barrierColor: Colors.black,
    builder: (dialogContext) => _PhotoViewerDialog(
      filePath: filePath,
      title: title,
    ),
  );
}

/// Opens a clean fullscreen photo viewer for in-memory JPEG pages on a dark
/// background with pinch/pan zoom (`0.8x` to `4.5x`), page switching, and an
/// accessible `48×48` close control.
Future<void> showMemoryPhotoViewerDialog(
  BuildContext context, {
  required List<Uint8List> pages,
  int initialIndex = 0,
  String? title,
}) {
  return showDialog<void>(
    context: context,
    useSafeArea: false,
    barrierColor: Colors.black,
    builder: (dialogContext) => _MemoryPhotoViewerDialog(
      pages: pages,
      initialIndex: initialIndex,
      title: title,
    ),
  );
}

class _MemoryPhotoViewerDialog extends StatefulWidget {
  const _MemoryPhotoViewerDialog({
    required this.pages,
    required this.initialIndex,
    this.title,
  });

  final List<Uint8List> pages;
  final int initialIndex;
  final String? title;

  @override
  State<_MemoryPhotoViewerDialog> createState() =>
      _MemoryPhotoViewerDialogState();
}

class _MemoryPhotoViewerDialogState extends State<_MemoryPhotoViewerDialog> {
  late final TransformationController _transformController;
  late int _index;

  @override
  void initState() {
    super.initState();
    _transformController = TransformationController();
    _index = widget.pages.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, widget.pages.length - 1);
  }

  @override
  void dispose() {
    _transformController.dispose();
    super.dispose();
  }

  void _goToPage(int nextIndex) {
    if (nextIndex < 0 || nextIndex >= widget.pages.length || nextIndex == _index) {
      return;
    }
    _transformController.value = Matrix4.identity();
    setState(() => _index = nextIndex);
  }

  @override
  Widget build(BuildContext context) {
    final trimmedTitle = widget.title?.trim();
    final displayTitle = (trimmedTitle != null && trimmedTitle.isNotEmpty)
        ? trimmedTitle
        : 'Comprobante escaneado';
    final theme = Theme.of(context);
    final hasPages = widget.pages.isNotEmpty;

    return Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Cerrar visor',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, color: Colors.white),
                  ),
                ],
              ),
            ),
            Expanded(
              child: hasPages
                  ? InteractiveViewer(
                      transformationController: _transformController,
                      minScale: 0.8,
                      maxScale: 4.5,
                      child: Center(
                        child: Image.memory(
                          widget.pages[_index],
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const _PhotoMissingView(),
                        ),
                      ),
                    )
                  : const Center(child: _PhotoMissingView()),
            ),
            if (widget.pages.length > 1)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      tooltip: 'Página anterior',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      color: Colors.white,
                      disabledColor: Colors.white38,
                      onPressed: _index > 0 ? () => _goToPage(_index - 1) : null,
                      icon: const Icon(Icons.chevron_left),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Página ${_index + 1} / ${widget.pages.length}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: 'Página siguiente',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      color: Colors.white,
                      disabledColor: Colors.white38,
                      onPressed: _index < widget.pages.length - 1
                          ? () => _goToPage(_index + 1)
                          : null,
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PhotoViewerDialog extends StatelessWidget {
  const _PhotoViewerDialog({
    required this.filePath,
    this.title,
  });

  final String filePath;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final trimmedTitle = title?.trim();
    final hasTitle = trimmedTitle != null && trimmedTitle.isNotEmpty;
    final theme = Theme.of(context);
    final file = File(filePath);
    final exists = file.existsSync();

    return Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: hasTitle
                        ? Text(
                            trimmedTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  IconButton(
                    tooltip: 'Cerrar visor',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, color: Colors.white),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: exists
                    ? InteractiveViewer(
                        minScale: 0.8,
                        maxScale: 4.5,
                        child: Image.file(
                          file,
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const _PhotoMissingView(),
                        ),
                      )
                    : const _PhotoMissingView(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PhotoMissingView extends StatelessWidget {
  const _PhotoMissingView();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.broken_image_outlined,
            size: 48,
            color: Colors.white70,
          ),
          const SizedBox(height: 12),
          Text(
            'No se pudo cargar la foto adjunta en este teléfono.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Colors.white70,
            ),
          ),
        ],
      ),
    );
  }
}
