import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/routing/app_router.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_mode_provider.dart';
import 'features/apuntes/presentation/voice_note_runtime.dart';
import 'features/conciliacion/presentation/home_widget_sync.dart';
import 'features/ocr/presentation/scan_runtime.dart';

void main() {
  runApp(const ProviderScope(child: AgroHoyApp()));
}

/// Root widget for the AgroHoy offline-first agricultural management app.
class AgroHoyApp extends ConsumerWidget {
  const AgroHoyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(scanRuntimeProvider);
    ref.watch(voiceNoteRuntimeProvider);
    ref.watch(homeWidgetSyncProvider);
    final router = ref.watch(routerProvider);
    final themeMode = ref.watch(themeModeProvider);
    return MaterialApp.router(
      title: 'AgroHoy',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      routerConfig: router,
    );
  }
}
