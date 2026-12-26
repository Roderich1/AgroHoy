import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' as sq;

import '../../../core/database/app_database.dart';
import '../domain/export_models.dart';

/// Offline `.zip` backup and integrity-checked restore service covering the
/// local SQLite database (`agrohoy.sqlite`) plus `purchase_photos/` and
/// `sale_photos/`.
class LocalBackupService {
  LocalBackupService({Future<Directory> Function()? supportDirectoryProvider})
    : _supportDirectoryProvider =
          supportDirectoryProvider ?? getApplicationSupportDirectory;

  static const String databaseFileName = 'agrohoy.sqlite';
  static const String manifestFileName = 'manifest.json';
  static const String backupFormatId = 'agrohoy-backup-v1';
  static const List<String> _requiredTables = <String>[
    'campanas',
    'productores',
    'productos',
    'lotes_stock',
  ];
  static const List<String> _photoBuckets = <String>[
    'purchase_photos',
    'sale_photos',
    'field_note_photos',
  ];

  final Future<Directory> Function() _supportDirectoryProvider;

  /// Exports a consistent SQLite snapshot (via `VACUUM INTO`) together with
  /// all local receipt photos into a `.zip` archive.
  Future<BackupExportResult> createBackupZip({
    required AppDatabase db,
    Directory? outputDirectory,
    File? targetZipFile,
    DateTime? nowUtc,
  }) async {
    final supportDir = await _supportDirectoryProvider();
    await supportDir.create(recursive: true);

    final timestamp = (nowUtc ?? DateTime.now()).toUtc();
    final createdAtIso = timestamp.toIso8601String();
    final stamp =
        '${timestamp.year.toString().padLeft(4, '0')}'
        '${timestamp.month.toString().padLeft(2, '0')}'
        '${timestamp.day.toString().padLeft(2, '0')}_'
        '${timestamp.hour.toString().padLeft(2, '0')}'
        '${timestamp.minute.toString().padLeft(2, '0')}'
        '${timestamp.second.toString().padLeft(2, '0')}';

    final backupsDir =
        outputDirectory ??
        Directory.fromUri(Uri.directory(supportDir.path).resolve('backups/'));
    await backupsDir.create(recursive: true);

    final finalZipFile =
        targetZipFile ??
        File.fromUri(backupsDir.uri.resolve('agrohoy_backup_$stamp.zip'));

    final tempDir = await Directory.systemTemp.createTemp('agrohoy_bk_export_');
    try {
      final snapshotDbFile = File.fromUri(
        tempDir.uri.resolve(databaseFileName),
      );
      final escapedSqlPath = snapshotDbFile.path.replaceAll("'", "''");
      await db.customStatement("VACUUM INTO '$escapedSqlPath'");

      final dbBytes = await snapshotDbFile.readAsBytes();
      final archive = Archive();
      archive.addFile(ArchiveFile(databaseFileName, dbBytes.length, dbBytes));

      var photoCount = 0;
      for (final bucket in _photoBuckets) {
        final photoDir = Directory.fromUri(
          Uri.directory(supportDir.path).resolve('$bucket/'),
        );
        if (!await photoDir.exists()) {
          continue;
        }
        final entities = await photoDir.list(followLinks: false).toList();
        for (final entity in entities) {
          if (entity is! File) {
            continue;
          }
          final fileName = _baseName(entity.path);
          if (fileName.isEmpty) {
            continue;
          }
          final bytes = await entity.readAsBytes();
          archive.addFile(
            ArchiveFile('photos/$bucket/$fileName', bytes.length, bytes),
          );
          photoCount++;
        }
      }

      final manifestJson = jsonEncode(<String, Object?>{
        'format': backupFormatId,
        'schemaVersion': db.schemaVersion,
        'createdAtUtc': createdAtIso,
        'databaseFile': databaseFileName,
        'photoCount': photoCount,
      });
      final manifestBytes = utf8.encode(manifestJson);
      archive.addFile(
        ArchiveFile(manifestFileName, manifestBytes.length, manifestBytes),
      );

      final zipBytes = ZipEncoder().encode(archive);
      if (zipBytes == null) {
        throw StateError('No se pudo comprimir el respaldo local (.zip).');
      }

      final tmpZip = File('${finalZipFile.path}.tmp');
      await tmpZip.writeAsBytes(zipBytes, flush: true);
      if (await finalZipFile.exists()) {
        await finalZipFile.delete();
      }
      await tmpZip.rename(finalZipFile.path);

      return BackupExportResult(
        zipPath: finalZipFile.path,
        schemaVersion: db.schemaVersion,
        databaseBytes: dbBytes.length,
        photoCount: photoCount,
        createdAtUtc: createdAtIso,
      );
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  }

  /// Validates structure, SQLite `PRAGMA integrity_check`, schema version,
  /// required core tables, and foreign keys without mutating local data.
  Future<BackupValidationResult> validateBackupZip(
    File zipFile, {
    int maxSupportedSchemaVersion = AppDatabase.currentSchemaVersion,
  }) async {
    if (!await zipFile.exists()) {
      return const BackupValidationResult(
        isValid: false,
        errorMessage: 'El archivo de respaldo no existe.',
      );
    }

    Archive archive;
    try {
      final zipBytes = await zipFile.readAsBytes();
      archive = ZipDecoder().decodeBytes(zipBytes);
    } catch (error) {
      return BackupValidationResult(
        isValid: false,
        errorMessage: 'Archivo ZIP corrupto o inválido: $error',
      );
    }

    ArchiveFile? dbEntry;
    ArchiveFile? manifestEntry;
    var photoCount = 0;

    for (final entry in archive.files) {
      final name = entry.name.replaceAll('\\', '/');
      if (name.startsWith('/') ||
          name.contains('../') ||
          name == '..' ||
          RegExp(r'^[a-zA-Z]:').hasMatch(name)) {
        return BackupValidationResult(
          isValid: false,
          errorMessage: 'Ruta insegura dentro del respaldo: $name',
        );
      }
      if (!entry.isFile) {
        continue;
      }
      if (name == databaseFileName) {
        dbEntry = entry;
      } else if (name == manifestFileName) {
        manifestEntry = entry;
      } else if (name.startsWith('photos/')) {
        photoCount++;
      }
    }

    if (dbEntry == null) {
      return const BackupValidationResult(
        isValid: false,
        errorMessage:
            'El respaldo no contiene la base de datos agrohoy.sqlite.',
      );
    }

    String? createdAtUtc;
    if (manifestEntry != null) {
      try {
        final decoded = jsonDecode(
          utf8.decode(manifestEntry.content as List<int>),
        );
        if (decoded is Map<String, dynamic>) {
          createdAtUtc = decoded['createdAtUtc'] as String?;
        }
      } catch (_) {
        // Manifest metadata is informational; SQLite checks below are authoritative.
      }
    }

    final tempDir = await Directory.systemTemp.createTemp('agrohoy_bk_check_');
    sq.Database? rawDb;
    try {
      final tempDbFile = File.fromUri(tempDir.uri.resolve(databaseFileName));
      await tempDbFile.writeAsBytes(dbEntry.content as List<int>, flush: true);

      rawDb = sq.sqlite3.open(tempDbFile.path, mode: sq.OpenMode.readOnly);

      final integrityResult = rawDb.select('PRAGMA integrity_check');
      final integrityStatus = integrityResult.isNotEmpty
          ? integrityResult.first.values.first?.toString()
          : null;
      if (integrityStatus == null || integrityStatus.toLowerCase() != 'ok') {
        return BackupValidationResult(
          isValid: false,
          integrityStatus: integrityStatus,
          errorMessage:
              'La base del respaldo falló PRAGMA integrity_check: $integrityStatus',
        );
      }

      final versionResult = rawDb.select('PRAGMA user_version');
      final userVersion = versionResult.isNotEmpty
          ? (versionResult.first.values.first as int?) ?? 0
          : 0;
      if (userVersion < 1 || userVersion > maxSupportedSchemaVersion) {
        return BackupValidationResult(
          isValid: false,
          schemaVersion: userVersion,
          integrityStatus: integrityStatus,
          errorMessage:
              'Versión de esquema no compatible en respaldo (v$userVersion; '
              'máximo soportado v$maxSupportedSchemaVersion).',
        );
      }

      final tableRows = rawDb.select(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final existingTables = tableRows
          .map((row) => row['name']?.toString() ?? '')
          .toSet();
      for (final requiredTable in [
        ..._requiredTables,
        if (userVersion >= 6) ...AppDatabase.phase11TableNames,
        if (userVersion >= 7) 'arrastres_saldos_socios',
        if (userVersion >= 8) 'apuntes_campo',
        if (userVersion >= 12) 'campana_etapas',
      ]) {
        if (!existingTables.contains(requiredTable)) {
          return BackupValidationResult(
            isValid: false,
            schemaVersion: userVersion,
            integrityStatus: integrityStatus,
            errorMessage:
                'Falta la tabla obligatoria "$requiredTable" en el respaldo.',
          );
        }
      }

      if (userVersion >= 7) {
        const requiredV7Columns = {
          'caja_movimientos': {'origen_tabla', 'origen_id'},
          'costos_operativos': {
            'modo_registro',
            'unidad',
            'moneda',
            'tipo_cambio',
            'precio_unitario_orig',
            'estado_cobro',
            'tercero_nombre',
          },
        };
        for (final entry in requiredV7Columns.entries) {
          final columns = rawDb
              .select('PRAGMA table_info(${entry.key})')
              .map((row) => row['name'])
              .toSet();
          if (!columns.containsAll(entry.value)) {
            return BackupValidationResult(
              isValid: false,
              schemaVersion: userVersion,
              integrityStatus: integrityStatus,
              errorMessage:
                  'El esquema financiero v7 de "${entry.key}" está incompleto.',
            );
          }
        }
      }

      if (userVersion >= 9) {
        const requiredV9Columns = {
          'caja_movimientos': {'motivo_anulacion', 'anulado_at'},
          'compensaciones_socios': {'motivo_anulacion', 'anulado_at'},
        };
        for (final entry in requiredV9Columns.entries) {
          final columns = rawDb
              .select('PRAGMA table_info(${entry.key})')
              .map((row) => row['name'])
              .toSet();
          if (!columns.containsAll(entry.value)) {
            return BackupValidationResult(
              isValid: false,
              schemaVersion: userVersion,
              integrityStatus: integrityStatus,
              errorMessage:
                  'El esquema de anulación v9 de "${entry.key}" está incompleto.',
            );
          }
        }
      }

      if (userVersion >= 10) {
        final itemColumns = rawDb
            .select('PRAGMA table_info(nota_compra_items)')
            .map((row) => row['name'])
            .toSet();
        if (!itemColumns.contains('moneda')) {
          return BackupValidationResult(
            isValid: false,
            schemaVersion: userVersion,
            integrityStatus: integrityStatus,
            errorMessage:
                'El esquema de moneda por línea v10 de "nota_compra_items" está incompleto.',
          );
        }
      }

      if (userVersion >= 11) {
        final noteColumns = rawDb
            .select('PRAGMA table_info(notas_compra)')
            .map((row) => row['name'])
            .toSet();
        if (!noteColumns.containsAll({'motivo_anulacion', 'anulado_at'})) {
          return BackupValidationResult(
            isValid: false,
            schemaVersion: userVersion,
            integrityStatus: integrityStatus,
            errorMessage:
                'El esquema de anulación v11 de "notas_compra" está incompleto.',
          );
        }
      }

      if (userVersion >= 12) {
        const requiredV12Columns = {
          'campana_etapas': {
            'id',
            'campana_id',
            'orden',
            'nombre',
            'es_siembra',
            'sync_status',
            'updated_at',
            'created_at',
          },
          'siembra_tratamiento_items': {'modo_calculo', 'dosis_tn_semilla'},
        };
        for (final entry in requiredV12Columns.entries) {
          final columns = rawDb
              .select('PRAGMA table_info(${entry.key})')
              .map((row) => row['name'])
              .toSet();
          if (!columns.containsAll(entry.value)) {
            return BackupValidationResult(
              isValid: false,
              schemaVersion: userVersion,
              integrityStatus: integrityStatus,
              errorMessage:
                  'El esquema v12 de "${entry.key}" está incompleto.',
            );
          }
        }
      }

      final fkViolations = rawDb.select('PRAGMA foreign_key_check');
      if (fkViolations.isNotEmpty) {
        return BackupValidationResult(
          isValid: false,
          schemaVersion: userVersion,
          integrityStatus: integrityStatus,
          errorMessage:
              'Se detectaron ${fkViolations.length} inconsistencia(s) de claves foráneas en el respaldo.',
        );
      }

      return BackupValidationResult(
        isValid: true,
        schemaVersion: userVersion,
        integrityStatus: integrityStatus,
        photoCount: photoCount,
        createdAtUtc: createdAtUtc,
      );
    } catch (error) {
      return BackupValidationResult(
        isValid: false,
        errorMessage: 'No se pudo verificar la base de respaldo: $error',
      );
    } finally {
      rawDb?.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  }

  /// Validates [zipFile] strictly before closing the active database and
  /// replacing local SQLite + receipt photo folders.
  Future<BackupRestoreResult> restoreFromBackupZip({
    required File zipFile,
    required Future<void> Function() closeActiveDatabase,
    Future<void> Function()? onRestored,
    int maxSupportedSchemaVersion = AppDatabase.currentSchemaVersion,
  }) async {
    final validation = await validateBackupZip(
      zipFile,
      maxSupportedSchemaVersion: maxSupportedSchemaVersion,
    );
    if (!validation.isValid) {
      throw BackupValidationException(
        validation.errorMessage ?? 'El archivo de respaldo no es válido.',
      );
    }

    final archive = ZipDecoder().decodeBytes(await zipFile.readAsBytes());
    ArchiveFile? dbEntry;
    final photoEntries =
        <({String bucket, String fileName, List<int> bytes})>[];
    for (final entry in archive.files) {
      if (!entry.isFile) {
        continue;
      }
      final name = entry.name.replaceAll('\\', '/');
      if (name == databaseFileName) {
        dbEntry = entry;
      } else {
        for (final bucket in _photoBuckets) {
          final prefix = 'photos/$bucket/';
          if (name.startsWith(prefix)) {
            final fileName = name.substring(prefix.length);
            if (fileName.isNotEmpty && !fileName.contains('/')) {
              photoEntries.add((
                bucket: bucket,
                fileName: fileName,
                bytes: entry.content as List<int>,
              ));
            }
          }
        }
      }
    }
    if (dbEntry == null) {
      throw const BackupValidationException(
        'Falta agrohoy.sqlite en el respaldo.',
      );
    }

    await closeActiveDatabase();

    final supportDir = await _supportDirectoryProvider();
    await supportDir.create(recursive: true);
    final supportUri = Uri.directory(supportDir.path);
    final targetDbFile = File.fromUri(supportUri.resolve(databaseFileName));

    for (final suffix in const <String>['-wal', '-shm', '-journal']) {
      final sidecar = File('${targetDbFile.path}$suffix');
      if (await sidecar.exists()) {
        await sidecar.delete();
      }
    }

    final tmpDbFile = File('${targetDbFile.path}.restore_tmp');
    await tmpDbFile.writeAsBytes(dbEntry.content as List<int>, flush: true);
    if (await targetDbFile.exists()) {
      await targetDbFile.delete();
    }
    await tmpDbFile.rename(targetDbFile.path);

    for (final bucket in _photoBuckets) {
      final bucketDir = Directory.fromUri(supportUri.resolve('$bucket/'));
      if (await bucketDir.exists()) {
        await bucketDir.delete(recursive: true);
      }
      await bucketDir.create(recursive: true);
    }

    for (final photo in photoEntries) {
      final bucketDir = Directory.fromUri(
        supportUri.resolve('${photo.bucket}/'),
      );
      final targetPhoto = File.fromUri(bucketDir.uri.resolve(photo.fileName));
      _assertWithinDirectory(targetPhoto, bucketDir);
      await targetPhoto.writeAsBytes(photo.bytes, flush: true);
    }

    // Rebase stored receipt photo paths to the current support directory so
    // cross-device restores keep local image previews working.
    final liveDb = sq.sqlite3.open(targetDbFile.path);
    try {
      _rebasePhotoColumn(
        liveDb,
        table: 'notas_compra',
        column: 'foto_url',
        bucketDir: Directory.fromUri(supportUri.resolve('purchase_photos/')),
        bucketName: 'purchase_photos',
      );
      _rebasePhotoColumn(
        liveDb,
        table: 'liquidaciones_venta',
        column: 'foto_boleta_url',
        bucketDir: Directory.fromUri(supportUri.resolve('sale_photos/')),
        bucketName: 'sale_photos',
      );
      _rebasePhotoColumn(
        liveDb,
        table: 'apuntes_campo',
        column: 'foto_url',
        bucketDir: Directory.fromUri(supportUri.resolve('field_note_photos/')),
        bucketName: 'field_note_photos',
      );
      _clearLocalSyncMetadata(liveDb);
    } finally {
      liveDb.close();
    }

    await onRestored?.call();

    return BackupRestoreResult(
      schemaVersion: validation.schemaVersion!,
      restoredPhotoCount: photoEntries.length,
    );
  }

  /// Lists `.zip` backups stored inside `<supportDir>/backups/` newest first.
  Future<List<File>> listLocalBackups() async {
    final supportDir = await _supportDirectoryProvider();
    final backupsDir = Directory.fromUri(
      Uri.directory(supportDir.path).resolve('backups/'),
    );
    if (!await backupsDir.exists()) {
      return const <File>[];
    }
    final files = <File>[];
    await for (final entity in backupsDir.list(followLinks: false)) {
      if (entity is File && entity.path.toLowerCase().endsWith('.zip')) {
        files.add(entity);
      }
    }
    files.sort((a, b) => b.path.compareTo(a.path));
    return List<File>.unmodifiable(files);
  }

  /// Clears device-bound sync metadata after restoring a backup onto a
  /// device so cursors, bindings, and remote photo caches start clean.
  void _clearLocalSyncMetadata(sq.Database db) {
    final existingTables = db
        .select("SELECT name FROM sqlite_master WHERE type = 'table'")
        .map((row) => row['name']?.toString() ?? '')
        .toSet();
    for (final table in const <String>[
      'sync_cursors',
      'sync_tombstones',
      'sync_photo_uploads',
      'sync_scope_bindings',
      'sync_record_revisions',
      'sync_conflict_log',
      'sync_photo_cache',
    ]) {
      if (existingTables.contains(table)) {
        db.execute('DELETE FROM $table');
      }
    }
    if (existingTables.contains('sync_apply_guard')) {
      db.execute('UPDATE sync_apply_guard SET active = 0 WHERE id = 1');
    }
  }

  void _rebasePhotoColumn(
    sq.Database db, {
    required String table,
    required String column,
    required Directory bucketDir,
    required String bucketName,
  }) {
    final tableExists = db.select(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
      [table],
    );
    if (tableExists.isEmpty) {
      return;
    }

    final rows = db.select(
      'SELECT id, $column FROM $table WHERE $column IS NOT NULL',
    );
    for (final row in rows) {
      final id = row['id']?.toString();
      final rawPath = row[column]?.toString();
      if (id == null || rawPath == null || rawPath.trim().isEmpty) {
        continue;
      }
      final normalized = rawPath.replaceAll('\\', '/');
      final marker = '/$bucketName/';
      final idx = normalized.lastIndexOf(marker);
      final fileName = idx >= 0
          ? normalized.substring(idx + marker.length)
          : _baseName(rawPath);
      if (fileName.isEmpty || fileName.contains('/')) {
        continue;
      }
      final rebased = File.fromUri(bucketDir.uri.resolve(fileName));
      if (rebased.existsSync()) {
        db.execute('UPDATE $table SET $column = ? WHERE id = ?', [
          rebased.path,
          id,
        ]);
      }
    }
  }

  static String _baseName(String path) {
    final segments = path.split(RegExp(r'[/\\]'));
    return segments.isEmpty ? '' : segments.last.trim();
  }

  static void _assertWithinDirectory(File file, Directory directory) {
    final fileSegments = file.absolute.uri.pathSegments
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    final dirSegments = Uri.directory(directory.absolute.path).pathSegments
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    if (fileSegments.length <= dirSegments.length) {
      throw const BackupValidationException(
        'La ruta de foto excede el directorio permitido.',
      );
    }
    for (var i = 0; i < dirSegments.length; i++) {
      if (fileSegments[i] != dirSegments[i]) {
        throw const BackupValidationException(
          'La ruta de foto excede el directorio permitido.',
        );
      }
    }
  }
}
