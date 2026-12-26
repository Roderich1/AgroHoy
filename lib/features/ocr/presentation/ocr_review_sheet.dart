import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/status_badge.dart';
import '../../catalogo/data/catalogo_providers.dart';
import '../../compras/presentation/product_picker_sheet.dart';
import '../domain/invoice_scanner_models.dart';
import 'ocr_providers.dart';

/// Human-confirmed pre-fill output from [OcrReviewSheet].
@immutable
class OcrReviewedLine {
  const OcrReviewedLine({
    required this.rawProductName,
    this.product,
    required this.quantityText,
    required this.unitPriceText,
  });

  final String rawProductName;
  final Producto? product;
  final String quantityText;
  final String unitPriceText;
}

@immutable
class OcrReviewedPurchase {
  const OcrReviewedPurchase({
    this.supplierName,
    this.documentNumber,
    this.isoDate,
    this.currency,
    this.exchangeRateText,
    this.declaredTotalText,
    this.discountText,
    this.lines = const <OcrReviewedLine>[],
    this.isOfflineFallback = false,
  });

  final String? supplierName;
  final String? documentNumber;
  final String? isoDate;
  final String? currency;
  final String? exchangeRateText;
  final String? declaredTotalText;
  final String? discountText;
  final List<OcrReviewedLine> lines;
  final bool isOfflineFallback;
}

/// Opens the mandatory human review sheet for an OCR-scanned purchase note.
Future<OcrReviewedPurchase?> showOcrReviewSheet(
  BuildContext context, {
  required ScannedInvoiceDraft draft,
  required String photoName,
}) {
  return showModalBottomSheet<OcrReviewedPurchase>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => OcrReviewSheet(draft: draft, photoName: photoName),
  );
}

class OcrReviewSheet extends ConsumerStatefulWidget {
  const OcrReviewSheet({
    super.key,
    required this.draft,
    required this.photoName,
  });

  final ScannedInvoiceDraft draft;
  final String photoName;

  @override
  ConsumerState<OcrReviewSheet> createState() => _OcrReviewSheetState();
}

class _EditableReviewedLine {
  _EditableReviewedLine({
    required this.rawProductName,
    required this.qtyController,
    required this.priceController,
    this.matchedCandidate,
    this.selectedProduct,
  });

  final String rawProductName;
  final TextEditingController qtyController;
  final TextEditingController priceController;
  final ProductMatchCandidate? matchedCandidate;
  Producto? selectedProduct;

  void dispose() {
    qtyController.dispose();
    priceController.dispose();
  }
}

class _OcrReviewSheetState extends ConsumerState<OcrReviewSheet> {
  late final TextEditingController _numberController;
  late final TextEditingController _dateController;
  late final TextEditingController _declaredController;
  final List<_EditableReviewedLine> _lines = <_EditableReviewedLine>[];
  bool _initializedMatches = false;

  @override
  void initState() {
    super.initState();
    _numberController = TextEditingController(
      text: widget.draft.documentNumber ?? '',
    );
    _dateController = TextEditingController(text: widget.draft.isoDate ?? '');
    _declaredController = TextEditingController(
      text: widget.draft.declaredTotalCents == null
          ? ''
          : ScaledDecimal.format(
              widget.draft.declaredTotalCents!,
              scale: ScaledDecimal.centsScale,
            ),
    );
  }

  @override
  void dispose() {
    _numberController.dispose();
    _dateController.dispose();
    _declaredController.dispose();
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  void _initLineMatchesIfNeeded(
    List<Producto> products,
    List<ProductoAlias> aliases,
  ) {
    if (_initializedMatches) {
      return;
    }
    _initializedMatches = true;
    final matcher = ref.read(productAliasMatcherProvider);
    for (final scanned in widget.draft.lines) {
      final best = matcher.bestMatch(
        scanned.rawProductName,
        products: products,
        aliases: aliases,
      );
      _lines.add(
        _EditableReviewedLine(
          rawProductName: scanned.rawProductName,
          matchedCandidate: best,
          selectedProduct: best?.product,
          qtyController: TextEditingController(
            text: scanned.quantityScale4 == null
                ? ''
                : ScaledDecimal.format(
                    scanned.quantityScale4!,
                    scale: ScaledDecimal.quantityScale,
                    trimTrailingZeros: true,
                  ),
          ),
          priceController: TextEditingController(
            text: scanned.unitPriceScale4 == null
                ? ''
                : ScaledDecimal.format(
                    scanned.unitPriceScale4!,
                    scale: ScaledDecimal.priceScale,
                    trimTrailingZeros: true,
                  ),
          ),
        ),
      );
    }
  }

  Future<void> _pickProduct(_EditableReviewedLine line) async {
    final picked = await showProductPickerSheet(
      context,
      selectedProductId: line.selectedProduct?.id,
    );
    if (picked != null && mounted) {
      setState(() {
        line.selectedProduct = picked;
      });
    }
  }

  void _confirm() {
    if (widget.draft.isOfflineFallback) {
      Navigator.of(context).pop(const OcrReviewedPurchase(isOfflineFallback: true));
      return;
    }
    final reviewedLines = _lines
        .map(
          (l) => OcrReviewedLine(
            rawProductName: l.rawProductName,
            product: l.selectedProduct,
            quantityText: l.qtyController.text.trim(),
            unitPriceText: l.priceController.text.trim(),
          ),
        )
        .toList(growable: false);

    Navigator.of(context).pop(
      OcrReviewedPurchase(
        supplierName: widget.draft.supplierOrBuyerName,
        documentNumber: _numberController.text.trim().isEmpty
            ? null
            : _numberController.text.trim(),
        isoDate: _dateController.text.trim().isEmpty
            ? null
            : _dateController.text.trim(),
        currency: widget.draft.currency,
        exchangeRateText: widget.draft.exchangeRateScale4 == null
            ? null
            : ScaledDecimal.format(
                widget.draft.exchangeRateScale4!,
                scale: ScaledDecimal.priceScale,
                trimTrailingZeros: true,
              ),
        declaredTotalText: _declaredController.text.trim().isEmpty
            ? null
            : _declaredController.text.trim(),
        discountText: widget.draft.discountCents == null
            ? null
            : ScaledDecimal.format(
                widget.draft.discountCents!,
                scale: ScaledDecimal.centsScale,
              ),
        lines: reviewedLines,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(catalogoStreamProvider('')).value;
    if (catalog != null) {
      final products = catalog.map((e) => e.producto).toList(growable: false);
      final aliases = catalog
          .expand((e) => e.aliases)
          .toList(growable: false);
      _initLineMatchesIfNeeded(products, aliases);
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.document_scanner_outlined, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Revisión de lectura OCR',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Foto: ${widget.photoName}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (widget.draft.isOfflineFallback) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  widget.draft.notice ??
                      'Sin conexión: la foto quedó adjunta para captura manual.',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _confirm,
                child: const Text('Continuar en modo manual'),
              ),
            ] else ...[
              const SizedBox(height: 12),
              Text(
                'Verifica los datos detectados antes de aplicarlos al formulario:',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _numberController,
                decoration: const InputDecoration(labelText: 'Nro. de nota'),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _dateController,
                      decoration: const InputDecoration(
                        labelText: 'Fecha (YYYY-MM-DD)',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _declaredController,
                      decoration: InputDecoration(
                        labelText: 'Total (${widget.draft.currency})',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                'Líneas detectadas (${_lines.length})',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              for (final line in _lines) ...[
                Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Texto OCR: "${line.rawProductName}"',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () => _pickProduct(line),
                              icon: const Icon(Icons.inventory_2_outlined, size: 18),
                              label: Text(
                                line.selectedProduct?.nombreCanonico ??
                                    'Seleccionar producto',
                              ),
                            ),
                            if (line.matchedCandidate != null)
                              StatusBadge(
                                label:
                                    'Match ${line.matchedCandidate!.score}%'
                                    '${line.matchedCandidate!.isAlias ? ' (alias)' : ''}',
                                backgroundColor: colorScheme.secondaryContainer,
                                foregroundColor:
                                    colorScheme.onSecondaryContainer,
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: line.qtyController,
                                decoration: const InputDecoration(
                                  labelText: 'Cantidad',
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextField(
                                controller: line.priceController,
                                decoration: const InputDecoration(
                                  labelText: 'Precio unit.',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Cancelar'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: _confirm,
                      child: const Text('Aplicar borrador'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
