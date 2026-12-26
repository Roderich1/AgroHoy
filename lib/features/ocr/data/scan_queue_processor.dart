import 'dart:convert';
import 'dart:typed_data';

import '../domain/scan_extraction.dart';
import 'http_invoice_scanner_service.dart';
import 'scan_queue_repository.dart';

typedef ExtractScan = Future<ScanExtraction> Function(
  String kind,
  List<Uint8List> pages,
);

/// Only updates extraction state. Inventory and cash are outside this worker.
final class ScanQueueProcessor {
  ScanQueueProcessor(
    this._queue, {
    required this.canRun,
    required this.extract,
    this.onUnauthorized,
  });

  final ScanQueueRepository _queue;
  final bool Function() canRun;
  final ExtractScan extract;
  final void Function()? onUnauthorized;
  bool _running = false;

  Future<void> drain() async {
    if (_running || !canRun()) return;
    _running = true;
    try {
      while (canRun()) {
        final claim = await _queue.claimNext();
        if (claim == null) return;
        try {
          if (!canRun()) {
            await _queue.defer(claim);
            return;
          }
          final pages = await _queue.getPages(claim.job.id);
          final extraction = await extract(claim.job.kind, [
            for (final page in pages) page.bytes,
          ]);
          await _queue.complete(claim, jsonEncode(extraction.toJson()));
        } on ScanTransportException catch (error) {
          if (error.retryable) {
            await _queue.defer(claim);
            return;
          }
          await _queue.fail(claim, error.code);
          if (error.code == 'unauthorized') {
            onUnauthorized?.call();
            return;
          }
        } catch (_) {
          await _queue.fail(claim, 'invalid_extraction');
        }
      }
    } finally {
      _running = false;
    }
  }
}
