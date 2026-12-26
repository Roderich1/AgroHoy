import 'invoice_scanner_models.dart';

/// Decoupled OCR boundary for `notas_compra` and `liquidaciones_venta`.
///
/// Implementations that call a remote endpoint must only run when online,
/// authenticate via runtime configuration/session (never hardcoded keys in the
/// APK), and always feed a human review screen rather than writing directly.
abstract class InvoiceScannerService {
  Future<bool> isAvailable();

  Future<ScannedInvoiceDraft> scanDocument({
    required String photoPath,
    required InvoiceScanDocumentKind kind,
  });
}

/// Default offline scanner: never fails or blocks capture, returning an empty
/// draft marked [ScannedInvoiceDraft.isOfflineFallback] so the user can fill
/// fields manually with the photo attached.
class OfflineInvoiceScannerService implements InvoiceScannerService {
  const OfflineInvoiceScannerService();

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<ScannedInvoiceDraft> scanDocument({
    required String photoPath,
    required InvoiceScanDocumentKind kind,
  }) async {
    return ScannedInvoiceDraft(
      kind: kind,
      isOfflineFallback: true,
      notice:
          'Sin conexión o servicio OCR no configurado: la foto quedó adjunta para captura manual.',
    );
  }
}
