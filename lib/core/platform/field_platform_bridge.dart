import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Thrown when the native ML Kit document scanner cannot run on the current
/// device or platform (for example missing Play Services or non-Android host).
final class DocumentScannerUnavailableException implements Exception {
  const DocumentScannerUnavailableException([
    this.message = 'Document scanner unavailable.',
  ]);

  final String message;

  @override
  String toString() => 'DocumentScannerUnavailableException($message)';
}

/// Metadata returned when a native voice recording stops cleanly.
final class RecordedVoiceClip {
  const RecordedVoiceClip({required this.path, required this.durationMs});

  final String path;
  final int durationMs;
}

/// Thrown when microphone recording is unavailable on the current platform or
/// hardware.
final class VoiceRecorderUnavailableException implements Exception {
  const VoiceRecorderUnavailableException([
    this.message = 'Voice recorder unavailable.',
  ]);

  final String message;

  @override
  String toString() => 'VoiceRecorderUnavailableException($message)';
}

/// Thrown when the user denied the Android `RECORD_AUDIO` permission.
final class VoicePermissionDeniedException implements Exception {
  const VoicePermissionDeniedException([
    this.message = 'Microphone permission denied.',
  ]);

  final String message;

  @override
  String toString() => 'VoicePermissionDeniedException($message)';
}

/// Normalizes a phone string into international digits suitable for
/// `https://wa.me/<digits>`. Prepends Bolivia's country code (`591`) for
/// 8-digit local mobile numbers starting with `6` or `7`.
/// Returns `null` when fewer than 7 digits remain.
String? normalizeBolivianWhatsAppPhone(String raw) {
  var digits = raw.replaceAll(RegExp(r'\D'), '');
  if (digits.isEmpty) return null;
  if (digits.length == 8 &&
      (digits.startsWith('6') || digits.startsWith('7'))) {
    digits = '591$digits';
  }
  if (digits.length < 7) return null;
  return digits;
}

/// Immutable snapshot rendered by the native Android 4x2 home widget.
final class HomeWidgetSnapshot {
  const HomeWidgetSnapshot({
    required this.campaignName,
    required this.cashText,
    required this.pendingSummary,
    required this.updatedLabel,
  });

  final String campaignName;
  final String cashText;
  final String pendingSummary;
  final String updatedLabel;

  /// Compares semantic content excluding [updatedLabel] to avoid redundant
  /// widget redraws when only the clock minute changes.
  bool sameContentAs(HomeWidgetSnapshot other) =>
      campaignName == other.campaignName &&
      cashText == other.cashText &&
      pendingSummary == other.pendingSummary;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HomeWidgetSnapshot &&
          campaignName == other.campaignName &&
          cashText == other.cashText &&
          pendingSummary == other.pendingSummary &&
          updatedLabel == other.updatedLabel;

  @override
  int get hashCode =>
      Object.hash(campaignName, cashText, pendingSummary, updatedLabel);
}

bool _notificationPermissionAsked = false;

/// Best-effort single prompt per app session on Android 13+.
Future<bool> requestNotificationPermissionOnceIfAndroid(
  FieldPlatformBridge bridge,
) async {
  if (_notificationPermissionAsked ||
      defaultTargetPlatform != TargetPlatform.android) {
    return false;
  }
  _notificationPermissionAsked = true;
  try {
    return await bridge.requestNotificationPermission();
  } catch (_) {
    return false;
  }
}

@visibleForTesting
void resetNotificationPermissionPromptForTest() {
  _notificationPermissionAsked = false;
}

/// Testable abstraction over the `dev.agrohoy.agrohoy/field_platform` native
/// Android bridge (Share Target, App Shortcuts, reactive network, ML Kit, voice,
/// phone dialer, WhatsApp links, local notifications, and home widget).
abstract interface class FieldPlatformBridge {
  Stream<List<String>> get onSharedImages;
  Stream<String> get onShortcutAction;
  Stream<void> get onNetworkAvailable;

  Future<List<String>> consumeInitialSharedImages();
  Future<String?> consumeInitialShortcutAction();
  Future<List<String>> scanDocument({int maxPages = 10});

  Future<void> startVoiceRecording();
  Future<RecordedVoiceClip?> stopVoiceRecording();
  Future<void> cancelVoiceRecording();

  Future<bool> dialPhone(String phone);
  Future<bool> openWhatsApp(String phone, {String? message});

  Future<bool> requestNotificationPermission();
  Future<bool> showLocalNotification({
    required int id,
    required String title,
    required String body,
    String? action,
  });
  Future<bool> updateHomeWidget(HomeWidgetSnapshot snapshot);

  void dispose();
}

/// Production [FieldPlatformBridge] backed by a Flutter [MethodChannel].
final class MethodChannelFieldPlatformBridge implements FieldPlatformBridge {
  MethodChannelFieldPlatformBridge({
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel(channelName) {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  static const String channelName = 'dev.agrohoy.agrohoy/field_platform';

  final MethodChannel _channel;
  final _sharedImagesController = StreamController<List<String>>.broadcast();
  final _shortcutController = StreamController<String>.broadcast();
  final _networkController = StreamController<void>.broadcast();
  bool _disposed = false;

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (_disposed) return null;
    switch (call.method) {
      case 'onSharedImages':
        final raw = call.arguments;
        if (raw is List) {
          final paths = raw
              .whereType<String>()
              .map((p) => p.trim())
              .where((p) => p.isNotEmpty)
              .toList(growable: false);
          if (paths.isNotEmpty && !_sharedImagesController.isClosed) {
            _sharedImagesController.add(paths);
          }
        }
        return null;
      case 'onShortcutAction':
        final action = call.arguments;
        if (action is String &&
            action.trim().isNotEmpty &&
            !_shortcutController.isClosed) {
          _shortcutController.add(action.trim());
        }
        return null;
      case 'onNetworkAvailable':
        if (!_networkController.isClosed) {
          _networkController.add(null);
        }
        return null;
      default:
        return null;
    }
  }

  @override
  Stream<List<String>> get onSharedImages => _sharedImagesController.stream;

  @override
  Stream<String> get onShortcutAction => _shortcutController.stream;

  @override
  Stream<void> get onNetworkAvailable => _networkController.stream;

  @override
  Future<List<String>> consumeInitialSharedImages() async {
    try {
      final result = await _channel.invokeMethod<List<Object?>>(
        'consumeInitialSharedImages',
      );
      if (result == null) return const <String>[];
      return result
          .whereType<String>()
          .map((p) => p.trim())
          .where((p) => p.isNotEmpty)
          .toList(growable: false);
    } on MissingPluginException {
      return const <String>[];
    } on PlatformException {
      return const <String>[];
    }
  }

  @override
  Future<String?> consumeInitialShortcutAction() async {
    try {
      final result = await _channel.invokeMethod<String>(
        'consumeInitialShortcutAction',
      );
      final trimmed = result?.trim();
      return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<List<String>> scanDocument({int maxPages = 10}) async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      throw const DocumentScannerUnavailableException(
        'ML Kit document scanner is only supported on Android.',
      );
    }
    try {
      final result = await _channel.invokeMethod<List<Object?>>(
        'scanDocument',
        <String, Object?>{'maxPages': maxPages.clamp(1, 10)},
      );
      if (result == null) return const <String>[];
      return result
          .whereType<String>()
          .map((p) => p.trim())
          .where((p) => p.isNotEmpty)
          .toList(growable: false);
    } on MissingPluginException {
      throw const DocumentScannerUnavailableException();
    } on PlatformException catch (error) {
      if (error.code == 'SCANNER_UNAVAILABLE') {
        throw DocumentScannerUnavailableException(
          error.message ?? 'Document scanner unavailable.',
        );
      }
      if (error.code == 'SCANNER_BUSY') {
        return const <String>[];
      }
      throw DocumentScannerUnavailableException(
        error.message ?? 'Document scanner failed.',
      );
    }
  }

  @override
  Future<void> startVoiceRecording() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      throw const VoiceRecorderUnavailableException(
        'Native voice recording is only supported on Android.',
      );
    }
    try {
      await _channel.invokeMethod<bool>('startVoiceRecording');
    } on MissingPluginException {
      throw const VoiceRecorderUnavailableException();
    } on PlatformException catch (error) {
      if (error.code == 'VOICE_PERMISSION_DENIED') {
        throw VoicePermissionDeniedException(
          error.message ?? 'Microphone permission denied.',
        );
      }
      if (error.code == 'VOICE_BUSY') {
        return;
      }
      throw VoiceRecorderUnavailableException(
        error.message ?? 'Voice recorder unavailable.',
      );
    }
  }

  @override
  Future<RecordedVoiceClip?> stopVoiceRecording() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      throw const VoiceRecorderUnavailableException();
    }
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'stopVoiceRecording',
      );
      if (result == null) return null;
      final path = result['path'];
      final duration = result['durationMs'];
      if (path is! String || path.trim().isEmpty) return null;
      final durationMs = duration is int ? duration : 0;
      return RecordedVoiceClip(path: path.trim(), durationMs: durationMs);
    } on MissingPluginException {
      throw const VoiceRecorderUnavailableException();
    } on PlatformException catch (error) {
      if (error.code == 'VOICE_TOO_SHORT') {
        return null;
      }
      if (error.code == 'VOICE_PERMISSION_DENIED') {
        throw VoicePermissionDeniedException(
          error.message ?? 'Microphone permission denied.',
        );
      }
      throw VoiceRecorderUnavailableException(
        error.message ?? 'Voice recorder unavailable.',
      );
    }
  }

  @override
  Future<void> cancelVoiceRecording() async {
    try {
      await _channel.invokeMethod<bool>('cancelVoiceRecording');
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  @override
  Future<bool> dialPhone(String phone) async {
    final trimmed = phone.trim();
    if (trimmed.isEmpty) return false;
    try {
      final result = await _channel.invokeMethod<bool>(
        'dialPhone',
        <String, Object?>{'phone': trimmed},
      );
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<bool> openWhatsApp(String phone, {String? message}) async {
    final normalized = normalizeBolivianWhatsAppPhone(phone);
    if (normalized == null) return false;
    try {
      final result = await _channel.invokeMethod<bool>(
        'openWhatsApp',
        <String, Object?>{
          'phone': normalized,
          if (message != null && message.trim().isNotEmpty)
            'message': message.trim(),
        },
      );
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<bool> requestNotificationPermission() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      final result = await _channel.invokeMethod<bool>(
        'requestNotificationPermission',
      );
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<bool> showLocalNotification({
    required int id,
    required String title,
    required String body,
    String? action,
  }) async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      final result = await _channel.invokeMethod<bool>(
        'showLocalNotification',
        <String, Object?>{
          'id': id,
          'title': title.trim(),
          'body': body.trim(),
          if (action != null && action.trim().isNotEmpty)
            'action': action.trim(),
        },
      );
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<bool> updateHomeWidget(HomeWidgetSnapshot snapshot) async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      final result = await _channel.invokeMethod<bool>(
        'updateHomeWidget',
        <String, Object?>{
          'campaignName': snapshot.campaignName,
          'cashText': snapshot.cashText,
          'pendingSummary': snapshot.pendingSummary,
          'updatedLabel': snapshot.updatedLabel,
        },
      );
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _channel.setMethodCallHandler(null);
    unawaited(_sharedImagesController.close());
    unawaited(_shortcutController.close());
    unawaited(_networkController.close());
  }
}

/// Global provider for the native field platform bridge.
final fieldPlatformBridgeProvider = Provider<FieldPlatformBridge>((ref) {
  final bridge = MethodChannelFieldPlatformBridge();
  ref.onDispose(bridge.dispose);
  return bridge;
});
