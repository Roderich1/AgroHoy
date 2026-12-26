import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// Injectable directory provider used by [ThemeModeNotifier] so tests do not
/// require platform channels.
final themeModeSupportDirProvider = Provider<Future<Directory> Function()>((
  ref,
) {
  return getApplicationSupportDirectory;
});

/// Manages the user's [ThemeMode] preference (`system`, `light`, or `dark`)
/// with coalesced, best-effort offline persistence in `<supportDir>/theme_mode.txt`.
class ThemeModeNotifier extends Notifier<ThemeMode> {
  static const String _fileName = 'theme_mode.txt';
  bool _hasUserOverride = false;
  bool _isPersisting = false;
  ThemeMode? _queuedMode;
  Completer<void>? _drainCompleter;

  @visibleForTesting
  Future<void> get pendingPersistence =>
      _drainCompleter?.future ?? Future<void>.value();

  @override
  ThemeMode build() {
    _loadSavedPreference();
    return ThemeMode.system;
  }

  /// Cycles through `system -> light -> dark -> system`.
  Future<void> cycleThemeMode() {
    final next = switch (state) {
      ThemeMode.system => ThemeMode.light,
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.system,
    };
    return setThemeMode(next);
  }

  /// Applies [mode] immediately and queues best-effort persistence to disk.
  Future<void> setThemeMode(ThemeMode mode) {
    _hasUserOverride = true;
    state = mode;
    _queuedMode = mode;
    _drainCompleter ??= Completer<void>();
    if (!_isPersisting) {
      _drainQueue();
    }
    return _drainCompleter!.future;
  }

  Future<void> _drainQueue() async {
    _isPersisting = true;
    try {
      while (_queuedMode != null) {
        final mode = _queuedMode!;
        _queuedMode = null;
        try {
          final dir = await ref.read(themeModeSupportDirProvider)();
          if (!dir.existsSync()) {
            dir.createSync(recursive: true);
          }
          final file = File.fromUri(
            Uri.directory(dir.path).resolve(_fileName),
          );
          file.writeAsStringSync(serializeMode(mode), flush: true);
        } catch (_) {
          // Best-effort persistence only.
        }
      }
    } finally {
      _isPersisting = false;
      final done = _drainCompleter;
      _drainCompleter = null;
      done?.complete();
    }
  }

  Future<void> _loadSavedPreference() async {
    try {
      final dir = await ref.read(themeModeSupportDirProvider)();
      final file = File.fromUri(Uri.directory(dir.path).resolve(_fileName));
      if (!file.existsSync()) {
        return;
      }
      final raw = file.readAsStringSync();
      if (_hasUserOverride || !ref.mounted) {
        return;
      }
      state = parseMode(raw);
    } catch (_) {
      // Silent fallback to ThemeMode.system when path_provider is unavailable.
    }
  }

  static ThemeMode parseMode(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      case 'system':
      default:
        return ThemeMode.system;
    }
  }

  static String serializeMode(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return 'light';
      case ThemeMode.dark:
        return 'dark';
      case ThemeMode.system:
        return 'system';
    }
  }

  static String labelEs(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return 'Claro';
      case ThemeMode.dark:
        return 'Oscuro';
      case ThemeMode.system:
        return 'Sistema';
    }
  }
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);
