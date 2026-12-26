import 'dart:io';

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
