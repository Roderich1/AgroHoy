import 'dart:convert';
import 'dart:typed_data';

import '../domain/scan_extraction.dart';
import 'http_invoice_scanner_service.dart';
import 'scan_queue_repository.dart';

typedef ExtractScan = Future<ScanExtraction> Function(
  String kind,
  List<Uint8List> pages,
);

typedef ExtractScanWithHints = Future<ScanExtraction> Function(
  String kind,
  List<Uint8List> pages,
  ScanExtractionHints? hints,
);

typedef ExtractScanWithOptions = Future<ScanExtraction> Function(
  String kind,
  List<Uint8List> pages, {
  ScanExtractionHints? hints,
  bool highPrecision,
});

typedef ScanHintsLoader = Future<ScanExtractionHints?> Function(
  String campaignId,
  String kind,
);

/// Only updates extraction state. Inventory and cash are outside this worker.
final class ScanQueueProcessor {
  ScanQueueProcessor(
    this._queue, {
    required this.canRun,
    this.extract,
    this.extractWithHints,
    this.extractWithOptions,
    this.loadHints,
    this.isHighPrecisionJob,
    this.onJobFinished,
    this.onUnauthorized,
    this.onJobCompleted,
  }) : assert(
         extract != null || extractWithHints != null || extractWithOptions != null,
         'Provide either extract, extractWithHints, or extractWithOptions.',
       );

  final ScanQueueRepository _queue;
  final bool Function() canRun;
  final ExtractScan? extract;
  final ExtractScanWithHints? extractWithHints;
  final ExtractScanWithOptions? extractWithOptions;
  final ScanHintsLoader? loadHints;
  final bool Function(String jobId)? isHighPrecisionJob;
  final void Function(String jobId)? onJobFinished;
  final void Function()? onUnauthorized;
  final void Function(
    String campaignId,
    String kind,
    ScanExtraction extraction,
  )? onJobCompleted;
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
          final pageBytes = [for (final page in pages) page.bytes];
          ScanExtractionHints? hints;
          final hintsLoader = loadHints;
          if (hintsLoader != null) {
            try {
              hints = await hintsLoader(claim.job.campaignId, claim.job.kind);
            } catch (_) {
              hints = null;
            }
          }
          final highPrecision = isHighPrecisionJob?.call(claim.job.id) ?? false;
          final extraction = extractWithOptions != null
              ? await extractWithOptions!(
                  claim.job.kind,
                  pageBytes,
                  hints: hints,
                  highPrecision: highPrecision,
                )
              : extractWithHints != null
              ? await extractWithHints!(claim.job.kind, pageBytes, hints)
              : await extract!(claim.job.kind, pageBytes);
          final completed = await _queue.complete(
            claim,
            jsonEncode(extraction.toJson()),
          );
          if (completed) {
            onJobFinished?.call(claim.job.id);
            onJobCompleted?.call(claim.job.campaignId, claim.job.kind, extraction);
          }
        } on ScanTransportException catch (error) {
          if (error.retryable) {
            await _queue.defer(claim);
            return;
          }
          await _queue.fail(claim, error.code);
          onJobFinished?.call(claim.job.id);
          if (error.code == 'unauthorized') {
            onUnauthorized?.call();
            return;
          }
        } catch (_) {
          await _queue.fail(claim, 'invalid_extraction');
          onJobFinished?.call(claim.job.id);
        }
      }
    } finally {
      _running = false;
    }
  }
}
