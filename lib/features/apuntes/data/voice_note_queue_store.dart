import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/database/app_database.dart';
import '../domain/voice_extraction.dart';

/// Injectable support directory provider for [VoiceNoteQueueStore] tests.
final voiceNotesSupportDirProvider = Provider<Future<Directory> Function()>((
  ref,
) {
  return getApplicationSupportDirectory;
});

abstract final class QueuedVoiceNoteState {
  static const pending = 'pending';
  static const processing = 'processing';
  static const ready = 'ready';
  static const error = 'error';
}

/// Persisted offline voice note clip waiting for transcription or review.
final class QueuedVoiceNote {
  const QueuedVoiceNote({
    required this.id,
    required this.campaignId,
    required this.audioPath,
    required this.durationMs,
    required this.createdAtMicros,
    required this.state,
    this.extraction,
    this.errorCode,
  });

  final String id;
  final String campaignId;
  final String audioPath;
  final int durationMs;
  final int createdAtMicros;
  final String state;
  final VoiceExtraction? extraction;
  final String? errorCode;

  QueuedVoiceNote copyWith({
    String? state,
    VoiceExtraction? extraction,
    bool clearExtraction = false,
    String? errorCode,
    bool clearError = false,
  }) {
    return QueuedVoiceNote(
      id: id,
      campaignId: campaignId,
      audioPath: audioPath,
      durationMs: durationMs,
      createdAtMicros: createdAtMicros,
      state: state ?? this.state,
      extraction: clearExtraction ? null : (extraction ?? this.extraction),
      errorCode: clearError ? null : (errorCode ?? this.errorCode),
    );
  }

  factory QueuedVoiceNote.fromJson(Map<String, Object?> json) {
    final id = json['id'];
    final campaignId = json['campaignId'];
    final audioPath = json['audioPath'];
    final durationMs = json['durationMs'];
    final createdAtMicros = json['createdAtMicros'];
    final state = json['state'];
    if (id is! String ||
        campaignId is! String ||
        audioPath is! String ||
        durationMs is! int ||
        createdAtMicros is! int ||
        state is! String) {
      throw const FormatException('Invalid queued voice note.');
    }
    final rawExtraction = json['extraction'];
    final extraction = rawExtraction is Map<String, Object?>
        ? VoiceExtraction.fromJson(rawExtraction)
        : null;
    final rawError = json['errorCode'];
    return QueuedVoiceNote(
      id: id,
      campaignId: campaignId,
      audioPath: audioPath,
      durationMs: durationMs,
      createdAtMicros: createdAtMicros,
      state: state,
      extraction: extraction,
      errorCode: rawError is String && rawError.trim().isNotEmpty
          ? rawError.trim()
          : null,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'campaignId': campaignId,
    'audioPath': audioPath,
    'durationMs': durationMs,
    'createdAtMicros': createdAtMicros,
    'state': state,
    if (extraction != null) 'extraction': extraction!.toJson(),
    if (errorCode != null) 'errorCode': errorCode,
  };
}

/// Private local queue stored in `<supportDir>/voice_notes/` — intentionally
/// outside Drift `v12`, cloud sync, and `.zip` backups.
final class VoiceNoteQueueStore {
  VoiceNoteQueueStore({
    Future<Directory> Function()? supportDirectoryProvider,
    int Function()? nowMicros,
  }) : _supportDirectoryProvider =
           supportDirectoryProvider ?? getApplicationSupportDirectory,
       _nowMicros =
           nowMicros ?? (() => DateTime.now().toUtc().microsecondsSinceEpoch);

  static const String directoryName = 'voice_notes';
  static const String queueFileName = 'queue.json';

  final Future<Directory> Function() _supportDirectoryProvider;
  final int Function() _nowMicros;

  Future<Directory> _resolveDir() async {
    final support = await _supportDirectoryProvider();
    final dir = Directory.fromUri(
      Uri.directory(support.path).resolve('$directoryName/'),
    );
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
  }

  Future<File> _resolveQueueFile() async {
    final dir = await _resolveDir();
    return File.fromUri(dir.uri.resolve(queueFileName));
  }

  List<QueuedVoiceNote> _readAllSync(File file) {
    if (!file.existsSync()) return <QueuedVoiceNote>[];
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! List) return <QueuedVoiceNote>[];
      final items = <QueuedVoiceNote>[];
      for (final raw in decoded) {
        if (raw is Map<String, Object?>) {
          try {
            items.add(QueuedVoiceNote.fromJson(raw));
          } catch (_) {
            // Skip malformed entry without breaking the rest of the queue.
          }
        }
      }
      return items;
    } catch (_) {
      return <QueuedVoiceNote>[];
    }
  }

  void _writeAllSync(File file, List<QueuedVoiceNote> items) {
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    final tmp = File('${file.path}.tmp');
    tmp.writeAsStringSync(
      jsonEncode([for (final item in items) item.toJson()]),
      flush: true,
    );
    if (file.existsSync()) {
      file.deleteSync();
    }
    tmp.renameSync(file.path);
  }

  Future<List<QueuedVoiceNote>> list({String? campaignId}) async {
    final file = await _resolveQueueFile();
    final items = _readAllSync(file);
    final filtered = campaignId == null
        ? items
        : items.where((item) => item.campaignId == campaignId).toList();
    filtered.sort((a, b) => b.createdAtMicros.compareTo(a.createdAtMicros));
    return List<QueuedVoiceNote>.unmodifiable(filtered);
  }

  Future<QueuedVoiceNote> enqueue({
    required String campaignId,
    required String sourceAudioPath,
    required int durationMs,
  }) async {
    final dir = await _resolveDir();
    final id = AppDatabase.newId();
    final source = File(sourceAudioPath);
    if (!source.existsSync()) {
      throw StateError('No se encontró el audio grabado.');
    }
    final bytes = source.readAsBytesSync();
    final target = File.fromUri(dir.uri.resolve('$id.m4a'));
    target.writeAsBytesSync(bytes, flush: true);

    if (sourceAudioPath.contains('voice_recordings')) {
      try {
        source.deleteSync();
      } catch (_) {
        // Best-effort cache cleanup.
      }
    }

    final item = QueuedVoiceNote(
      id: id,
      campaignId: campaignId,
      audioPath: target.path,
      durationMs: durationMs,
      createdAtMicros: _nowMicros(),
      state: QueuedVoiceNoteState.pending,
    );

    final queueFile = File.fromUri(dir.uri.resolve(queueFileName));
    final items = _readAllSync(queueFile)..add(item);
    _writeAllSync(queueFile, items);
    return item;
  }

  Future<void> _updateItem(
    String id,
    QueuedVoiceNote Function(QueuedVoiceNote current) transform,
  ) async {
    final file = await _resolveQueueFile();
    final items = _readAllSync(file);
    var changed = false;
    for (var i = 0; i < items.length; i++) {
      if (items[i].id == id) {
        items[i] = transform(items[i]);
        changed = true;
        break;
      }
    }
    if (changed) {
      _writeAllSync(file, items);
    }
  }

  Future<void> markProcessing(String id) => _updateItem(
    id,
    (item) => item.copyWith(
      state: QueuedVoiceNoteState.processing,
      clearError: true,
    ),
  );

  Future<void> markReady(String id, VoiceExtraction extraction) => _updateItem(
    id,
    (item) => item.copyWith(
      state: QueuedVoiceNoteState.ready,
      extraction: extraction,
      clearError: true,
    ),
  );

  Future<void> markPending(String id) => _updateItem(
    id,
    (item) => item.copyWith(
      state: QueuedVoiceNoteState.pending,
      clearError: true,
    ),
  );

  Future<void> markError(String id, String code) => _updateItem(
    id,
    (item) => item.copyWith(
      state: QueuedVoiceNoteState.error,
      errorCode: code,
    ),
  );

  Future<void> retry(String id) => _updateItem(
    id,
    (item) => item.copyWith(
      state: QueuedVoiceNoteState.pending,
      clearError: true,
      clearExtraction: true,
    ),
  );

  Future<void> remove(String id) async {
    final file = await _resolveQueueFile();
    final items = _readAllSync(file);
    QueuedVoiceNote? removed;
    final remaining = <QueuedVoiceNote>[];
    for (final item in items) {
      if (item.id == id) {
        removed = item;
      } else {
        remaining.add(item);
      }
    }
    _writeAllSync(file, remaining);
    final audioPath = removed?.audioPath;
    if (audioPath != null && audioPath.isNotEmpty) {
      try {
        final audioFile = File(audioPath);
        if (audioFile.existsSync()) {
          audioFile.deleteSync();
        }
      } catch (_) {
        // Best-effort cleanup.
      }
    }
  }
}
