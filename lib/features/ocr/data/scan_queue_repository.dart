import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../domain/scan_extraction.dart';

export '../../../core/database/app_database.dart' show ScanJob, ScanPage;

abstract final class ScanJobStates {
  static const pending = 'PENDIENTE_RED';
  static const processing = 'PROCESANDO';
  static const review = 'LISTO_REVISION';
  static const confirmed = 'CONFIRMADO';
  static const error = 'ERROR';
}

final class ScanPageInput {
  ScanPageInput(Uint8List bytes, this.sha256Hex)
    : bytes = Uint8List.fromList(bytes);

  /// Normalized JPEG, not the original camera file.
  final Uint8List bytes;

  /// SHA-256 of the original camera file, kept through manual corrections.
  final String sha256Hex;
}

final class ScanClaim {
  const ScanClaim._(this.job, this.token);

  final ScanJob job;
  final String token;
}

final class ScanQueueException implements Exception {
  const ScanQueueException(this.code);

  /// A fixed code so diagnostics never need to log receipts or server text.
  final String code;

  @override
  String toString() => 'ScanQueueException($code)';
}

/// Private local queue. Uploads and financial writes are separate operations.
final class ScanQueueRepository {
  ScanQueueRepository(
    this._db, {
    DateTime Function()? clock,
    Duration leaseDuration = const Duration(minutes: 2),
  }) : _clock = clock ?? DateTime.now,
       _leaseDuration = leaseDuration {
    if (leaseDuration <= Duration.zero) {
      throw ArgumentError.value(leaseDuration, 'leaseDuration');
    }
  }

  static const maxPages = 10;
  static const maxPageBytes = 1000000;
  static const _maxResultBytes = 512 * 1024;

  static final _hex = RegExp(r'^[0-9a-f]{64}$');
  static const _publicErrorCodes = {
    'invalid_result',
    'invalid_response',
    'invalid_request',
    'invalid_extraction',
    'unauthorized',
    'authentication_required',
    'auth_required',
    'forbidden',
    'not_configured',
    'network',
    'unavailable',
    'server_error',
    'remote_error',
    'timeout',
    'rate_limited',
    'request_too_large',
    'too_large',
    'unexpected_status',
    'processing_failed',
  };

  final AppDatabase _db;
  final DateTime Function() _clock;
  final Duration _leaseDuration;

  int _now() => _clock().microsecondsSinceEpoch;

  /// Call only after the operator explicitly authorizes sending these pages.
  /// Stores the exact bytes and consent in the same local transaction.
  Future<String> enqueue({
    required String campaignId,
    required String kind,
    required List<ScanPageInput> pages,
  }) async {
    if (campaignId.trim().isEmpty || !ScanExtraction.kinds.contains(kind)) {
      throw const ScanQueueException('invalid_document');
    }
    if (pages.isEmpty || pages.length > maxPages) {
      throw const ScanQueueException('invalid_page_count');
    }
    final id = AppDatabase.newId();
    final hashes = <String>{};
    final rows = <ScanPagesCompanion>[];
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      final bytes = page.bytes;
      if (bytes.length < 4 ||
          bytes.length > maxPageBytes ||
          bytes[0] != 0xff ||
          bytes[1] != 0xd8 ||
          bytes[bytes.length - 2] != 0xff ||
          bytes.last != 0xd9) {
        throw const ScanQueueException('invalid_page');
      }
      if (page.sha256Hex.length != 64 || !_hex.hasMatch(page.sha256Hex)) {
        throw const ScanQueueException('invalid_hash');
      }
      if (!hashes.add(page.sha256Hex)) {
        throw const ScanQueueException('duplicate_page');
      }
      rows.add(
        ScanPagesCompanion.insert(
          jobId: id,
          pageIndex: i,
          bytes: Uint8List.fromList(bytes),
          sha256Hex: page.sha256Hex,
        ),
      );
    }
    final now = _now();
    return _db.transaction(() async {
      await _db
          .into(_db.scanJobs)
          .insert(
            ScanJobsCompanion.insert(
              id: id,
              campaignId: campaignId,
              kind: kind,
              state: ScanJobStates.pending,
              uploadConsentedAt: now,
              createdAt: now,
              updatedAt: now,
              availableAt: now,
            ),
          );
      await _db.batch((batch) => batch.insertAll(_db.scanPages, rows));
      return id;
    });
  }

  Stream<List<ScanJob>> watchJobs(String campaignId) =>
      (_db.select(_db.scanJobs)
            ..where((row) => row.campaignId.equals(campaignId))
            ..orderBy([
              (row) => OrderingTerm.desc(row.createdAt),
              (row) => OrderingTerm.desc(row.id),
            ]))
          .watch();

  Future<ScanJob?> getJob(String id) => (_db.select(
    _db.scanJobs,
  )..where((row) => row.id.equals(id))).getSingleOrNull();

  Future<List<ScanPage>> getPages(String jobId) =>
      (_db.select(_db.scanPages)
            ..where((row) => row.jobId.equals(jobId))
            ..orderBy([(row) => OrderingTerm.asc(row.pageIndex)]))
          .get();

  /// Loads page-0 JPEG thumbnails for [jobIds] in a single query.
  Future<Map<String, Uint8List>> getFirstPageThumbnails(
    Iterable<String> jobIds,
  ) async {
    final uniqueIds = jobIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList(growable: false);
    if (uniqueIds.isEmpty) {
      return const <String, Uint8List>{};
    }
    final rows =
        await (_db.select(_db.scanPages)..where(
              (row) => row.pageIndex.equals(0) & row.jobId.isIn(uniqueIds),
            ))
            .get();
    return <String, Uint8List>{
      for (final row in rows) row.jobId: row.bytes,
    };
  }

  /// Removes only `CONFIRMADO` jobs for [campaignId] (and [kind] when given),
  /// cascading deletion of their `scan_pages` rows.
  Future<int> purgeConfirmedHistory({
    required String campaignId,
    String? kind,
  }) {
    return (_db.delete(_db.scanJobs)..where((row) {
          final base =
              row.campaignId.equals(campaignId) &
              row.state.equals(ScanJobStates.confirmed);
          if (kind == null) {
            return base;
          }
          return base & row.kind.equals(kind);
        }))
        .go();
  }

  /// A single conditional UPDATE claims the oldest eligible job. An active
  /// lease prevents another foreground worker from starting a second upload.
  Future<ScanClaim?> claimNext() => _db.transaction(() async {
    final now = _now();
    final token = AppDatabase.newId();
    final affected = await _db.customUpdate(
      '''
      UPDATE scan_jobs
      SET state = 'PROCESANDO', lease_token = ?, lease_until = ?,
          attempts = attempts + 1, updated_at = ?
      WHERE id = (
        SELECT id FROM scan_jobs
        WHERE (state = 'PENDIENTE_RED' AND available_at <= ?)
           OR (state = 'PROCESANDO' AND lease_until <= ?)
        ORDER BY created_at, id
        LIMIT 1
      )
      AND NOT EXISTS (
        SELECT 1 FROM scan_jobs WHERE state = 'PROCESANDO' AND lease_until > ?
      )
      ''',
      variables: [
        Variable(token),
        Variable(now + _leaseDuration.inMicroseconds),
        Variable(now),
        Variable(now),
        Variable(now),
        Variable(now),
      ],
      updates: {_db.scanJobs},
    );
    if (affected == 0) return null;
    final job = await (_db.select(
      _db.scanJobs,
    )..where((row) => row.leaseToken.equals(token))).getSingle();
    return ScanClaim._(job, token);
  });

  Future<bool> complete(ScanClaim claim, String resultJson) async {
    if (resultJson.length > _maxResultBytes ||
        utf8.encode(resultJson).length > _maxResultBytes) {
      throw const ScanQueueException('invalid_result');
    }
    Object? payload;
    try {
      payload = jsonDecode(resultJson);
    } on FormatException {
      throw const ScanQueueException('invalid_result');
    }
    if (payload is! Map<String, dynamic> || payload.isEmpty) {
      throw const ScanQueueException('invalid_result');
    }
    final now = _now();
    return _finishLease(
      claim,
      ScanJobsCompanion(
        state: const Value(ScanJobStates.review),
        resultJson: Value(resultJson),
        leaseToken: const Value(null),
        leaseUntil: const Value(null),
        updatedAt: Value(now),
      ),
      now,
    );
  }

  Future<bool> defer(
    ScanClaim claim, {
    Duration retryAfter = const Duration(seconds: 15),
  }) {
    if (retryAfter < Duration.zero) {
      throw ArgumentError.value(retryAfter, 'retryAfter');
    }
    final now = _now();
    return _finishLease(
      claim,
      ScanJobsCompanion(
        state: const Value(ScanJobStates.pending),
        leaseToken: const Value(null),
        leaseUntil: const Value(null),
        availableAt: Value(now + retryAfter.inMicroseconds),
        updatedAt: Value(now),
      ),
      now,
    );
  }

  /// Clears backoff on `PENDIENTE_RED` jobs when connectivity returns so the
  /// worker can retry immediately instead of waiting for `available_at`.
  Future<int> releasePendingBackoff() {
    final now = _now();
    return (_db.update(_db.scanJobs)
          ..where(
            (row) =>
                row.state.equals(ScanJobStates.pending) &
                row.availableAt.isBiggerThanValue(now),
          ))
        .write(
          ScanJobsCompanion(
            availableAt: Value(now),
            updatedAt: Value(now),
          ),
        );
  }

  Future<bool> fail(ScanClaim claim, String code) {
    final now = _now();
    return _finishLease(
      claim,
      ScanJobsCompanion(
        state: const Value(ScanJobStates.error),
        errorCode: Value(
          _publicErrorCodes.contains(code) ? code : 'processing_failed',
        ),
        leaseToken: const Value(null),
        leaseUntil: const Value(null),
        updatedAt: Value(now),
      ),
      now,
    );
  }

  Future<bool> _finishLease(
    ScanClaim claim,
    ScanJobsCompanion fields,
    int now,
  ) async =>
      await (_db.update(_db.scanJobs)..where(
            (row) =>
                row.id.equals(claim.job.id) &
                row.state.equals(ScanJobStates.processing) &
                row.leaseToken.equals(claim.token) &
                row.leaseUntil.isBiggerThanValue(now),
          ))
          .write(fields) ==
      1;

  Future<bool> retry(String id) async {
    final now = _now();
    return await (_db.update(_db.scanJobs)..where(
              (row) =>
                  row.id.equals(id) &
                  row.state.isIn([ScanJobStates.pending, ScanJobStates.error]),
            ))
            .write(
              ScanJobsCompanion(
                state: const Value(ScanJobStates.pending),
                errorCode: const Value(null),
                availableAt: Value(now),
                updatedAt: Value(now),
              ),
            ) ==
        1;
  }

  Future<bool> discard(String id) async {
    final now = _now();
    return await (_db.delete(_db.scanJobs)..where(
              (row) =>
                  row.id.equals(id) &
                  (row.state.isIn([
                        ScanJobStates.pending,
                        ScanJobStates.error,
                        ScanJobStates.review,
                      ]) |
                      (row.state.equals(ScanJobStates.processing) &
                          row.leaseUntil.isSmallerOrEqualValue(now))),
            ))
            .go() ==
        1;
  }

  /// The callback must use this repository's AppDatabase instance and only
  /// perform database writes. Existing repository transactions become nested
  /// savepoints. Neither the record nor the confirmation can commit alone.
  Future<String> confirm(
    String id,
    Future<String> Function() save,
  ) => _db.transaction(() async {
    // Obtain the write lock before invoking any user-supplied save code.
    final reserved =
        await (_db.update(_db.scanJobs)..where(
              (row) =>
                  row.id.equals(id) & row.state.equals(ScanJobStates.review),
            ))
            .write(ScanJobsCompanion(updatedAt: Value(_now())));
    if (reserved != 1) {
      throw const ScanQueueException('not_ready_for_review');
    }
    final job = (await getJob(id))!;
    final recordId = await save();
    final matches = switch (job.kind) {
      'purchase' =>
        (await (_db.select(_db.notasCompra)..where(
                  (row) =>
                      row.id.equals(recordId) &
                      row.campanaId.equals(job.campaignId),
                ))
                .getSingleOrNull()) !=
            null,
      'grain' =>
        (await (_db.select(_db.liquidacionesVenta)..where(
                  (row) =>
                      row.id.equals(recordId) &
                      row.campanaId.equals(job.campaignId),
                ))
                .getSingleOrNull()) !=
            null,
      'quick_expense' =>
        (await (_db.select(_db.costosOperativos)..where(
                  (row) =>
                      row.id.equals(recordId) &
                      row.campanaId.equals(job.campaignId),
                ))
                .getSingleOrNull()) !=
            null ||
        (await (_db.select(_db.cajaMovimientos)..where(
                  (row) =>
                      row.id.equals(recordId) &
                      row.campanaId.equals(job.campaignId),
                ))
                .getSingleOrNull()) !=
            null,
      _ => false,
    };
    if (!matches) throw const ScanQueueException('invalid_record');
    final confirmed =
        await (_db.update(_db.scanJobs)..where(
              (row) =>
                  row.id.equals(id) & row.state.equals(ScanJobStates.review),
            ))
            .write(
              ScanJobsCompanion(
                state: const Value(ScanJobStates.confirmed),
                recordId: Value(recordId),
                updatedAt: Value(_now()),
              ),
            );
    if (confirmed != 1) {
      throw const ScanQueueException('not_ready_for_review');
    }
    return recordId;
  });
}
