import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../../core/widgets/form_sheet_scaffold.dart';
import '../../catalogo/domain/catalogo_models.dart';
import '../../compras/domain/purchase_draft.dart';
import '../data/conciliacion_repository.dart';

/// Maps physical count validation, closed-campaign, and database errors into
/// neutral Spanish messages.
String mapConciliacionErrorMessage(Object error) {
  if (error is StateError) {
    final msg = error.message.toLowerCase();
    if (msg.contains('closed campaign')) {
      return 'La campaña está cerrada y no admite nuevos conteos físicos.';
    }
    if (msg.contains('campaign not found')) {
      return 'No se encontró la campaña seleccionada.';
    }
    if (msg.contains('product not found')) {
      return 'El producto seleccionado ya no está disponible.';
    }
  }
  if (error is ArgumentError) {
    final name = error.name ?? '';
    if (name == 'date') {
      return 'Ingresa una fecha válida en formato AAAA-MM-DD.';
    }
    if (name == 'campaignId' || name == 'productId') {
      return 'Selecciona una campaña y un producto válidos.';
    }
  }
  if (error is RangeError) {
    final name = error.name ?? '';
    if (name == 'physicalQuantity') {
      return 'La cantidad física debe ser mayor o igual a 0.';
    }
    if (name == 'referenceUnitCost') {
      return 'El valor unitario de referencia debe ser mayor o igual a 0.';
    }
  }
  return mapDatabaseErrorMessage(error);
}

/// Opens the modal bottom sheet to record a physical count snapshot.
Future<bool> showPhysicalCountSheet(
  BuildContext context, {
  required String campaignId,
  required List<ProductoWithAliases> catalogItems,
  String? initialProductId,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => PhysicalCountSheet(
      campaignId: campaignId,
      catalogItems: catalogItems,
      initialProductId: initialProductId,
    ),
  );
  return result ?? false;
}

/// Modal form sheet for recording an explicit physical count and per-product
/// reference unit value without modifying stock layers or kardex.
class PhysicalCountSheet extends ConsumerStatefulWidget {
  const PhysicalCountSheet({
    super.key,
    required this.campaignId,
    required this.catalogItems,
    this.initialProductId,
  });

  final String campaignId;
  final List<ProductoWithAliases> catalogItems;
  final String? initialProductId;

  @override
  ConsumerState<PhysicalCountSheet> createState() => _PhysicalCountSheetState();
}

class _PhysicalCountSheetState extends ConsumerState<PhysicalCountSheet> {
  final _formKey = GlobalKey<FormState>();
  final _productSearchController = TextEditingController();
  final _physicalQtyController = TextEditingController();
  final _refUnitCostController = TextEditingController();
  late final TextEditingController _dateController;
  final _notesController = TextEditingController();

  String _productQuery = '';
  String? _selectedProductId;
  bool _isSaving = false;
  String? _errorMessage;

  List<ProductoWithAliases> get _selectableItems {
    final activeItems = widget.catalogItems
        .where(
          (item) =>
              item.producto.activo == 1 ||
              item.producto.id == widget.initialProductId,
        )
        .toList(growable: false);
    final base = activeItems.isNotEmpty ? activeItems : widget.catalogItems;
    final query = _productQuery.trim().toLowerCase();
    if (query.isEmpty) {
      return base;
    }
    return base
        .where((item) {
          if (item.producto.nombreCanonico.toLowerCase().contains(query)) {
            return true;
          }
          return item.aliases.any(
            (alias) => alias.alias.toLowerCase().contains(query),
          );
        })
        .toList(growable: false);
  }

  @override
  void initState() {
    super.initState();
    _dateController = TextEditingController(
      text: _formatIsoDate(DateTime.now()),
    );
    _physicalQtyController.addListener(_onPreviewChanged);
    _refUnitCostController.addListener(_onPreviewChanged);

    final available = _selectableItems;
    final requestedId = widget.initialProductId;
    if (requestedId != null &&
        available.any((entry) => entry.producto.id == requestedId)) {
      _selectedProductId = requestedId;
    } else if (available.isNotEmpty) {
      _selectedProductId = available.first.producto.id;
    }
  }

  @override
  void dispose() {
    _physicalQtyController.removeListener(_onPreviewChanged);
    _refUnitCostController.removeListener(_onPreviewChanged);
    _productSearchController.dispose();
    _physicalQtyController.dispose();
    _refUnitCostController.dispose();
    _dateController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _onPreviewChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  static String _formatIsoDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  void _onProductSearchChanged(String value) {
    setState(() {
      _productQuery = value;
      final filtered = _selectableItems;
      if (filtered.isEmpty) {
        _selectedProductId = null;
      } else if (!filtered.any((e) => e.producto.id == _selectedProductId)) {
        _selectedProductId = filtered.first.producto.id;
      }
    });
  }

  int? _parsePhysicalQuantity(String? value) {
    return ScaledDecimal.tryParseLocale(
      value ?? '',
      scale: ScaledDecimal.quantityScale,
      minValue: 0,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
  }

  int? _parseReferenceUnitCost(String? value) {
    return ScaledDecimal.tryParseLocale(
      value ?? '',
      scale: ScaledDecimal.priceScale,
      minValue: 0,
      maxValue: ScaledDecimal.maxPriceScale4,
    );
  }

  String? _validateIsoDate(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return 'Ingresa la fecha (AAAA-MM-DD).';
    }
    try {
      normalizeCanonicalIsoDate(trimmed);
      return null;
    } on ArgumentError {
      return 'Usa una fecha válida en formato AAAA-MM-DD.';
    }
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final productId = _selectedProductId;
    if (productId == null) {
      setState(() {
        _errorMessage = 'Selecciona un producto del catálogo.';
      });
      return;
    }
    final physicalQtyScale4 = _parsePhysicalQuantity(
      _physicalQtyController.text,
    );
    if (physicalQtyScale4 == null) {
      setState(() {
        _errorMessage =
            'Ingresa una cantidad física válida >= 0 (máx. 4 decimales).';
      });
      return;
    }
    final refUnitCostScale4 = _parseReferenceUnitCost(
      _refUnitCostController.text,
    );
    if (refUnitCostScale4 == null) {
      setState(() {
        _errorMessage =
            'Ingresa un valor unitario de referencia >= 0 (máx. 4 decimales).';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final normalizedDate = normalizeCanonicalIsoDate(_dateController.text);
      final repository = ConciliacionRepository(ref.read(appDatabaseProvider));
      await repository.recordPhysicalCount(
        campaignId: widget.campaignId,
        productId: productId,
        date: normalizedDate,
        physicalQuantity: physicalQtyScale4,
        referenceUnitCost: refUnitCostScale4,
        notes: _notesController.text,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMessage = mapConciliacionErrorMessage(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final filteredProducts = _selectableItems;
    Producto? selectedProduct;
    for (final entry in filteredProducts) {
      if (entry.producto.id == _selectedProductId) {
        selectedProduct = entry.producto;
        break;
      }
    }

    final parsedQty = _parsePhysicalQuantity(_physicalQtyController.text);
    final parsedPrice = _parseReferenceUnitCost(_refUnitCostController.text);
    final previewCents = parsedQty != null && parsedPrice != null
        ? ScaledDecimal.centsFromQuantityAndUnitCost(
            quantityScale4: parsedQty,
            unitCostScale4: parsedPrice,
          )
        : null;

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return FormSheetScaffold(
      title: 'Registrar conteo',
      formKey: _formKey,
      isSaving: _isSaving,
      errorMessage: _errorMessage,
      onSave: _save,
      children: [
        TextField(
          controller: _productSearchController,
          decoration: InputDecoration(
            labelText: 'Buscar producto',
            hintText: 'Nombre canónico o alias...',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _productQuery.isNotEmpty
                ? IconButton(
                    tooltip: 'Limpiar búsqueda',
                    onPressed: () {
                      _productSearchController.clear();
                      _onProductSearchChanged('');
                    },
                    icon: const Icon(Icons.clear),
                  )
                : null,
          ),
          onChanged: _onProductSearchChanged,
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          key: ValueKey<String?>(_selectedProductId),
          initialValue: _selectedProductId,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: 'Producto *',
            helperText: filteredProducts.isEmpty
                ? 'Sin productos que coincidan con la búsqueda.'
                : null,
          ),
          items: filteredProducts
              .map(
                (entry) => DropdownMenuItem<String>(
                  value: entry.producto.id,
                  child: Text(
                    '${entry.producto.nombreCanonico} (${entry.producto.unidad})',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(growable: false),
          onChanged: (value) => setState(() => _selectedProductId = value),
          validator: (value) =>
              value == null ? 'Selecciona un producto.' : null,
        ),
        const SizedBox(height: 16),
        TextFormField(
          controller: _physicalQtyController,
          decoration: InputDecoration(
            labelText: 'Cantidad física *',
            hintText: 'Ej. 12,50 o 0',
            suffixText: selectedProduct?.unidad,
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          validator: (value) {
            if ((value?.trim() ?? '').isEmpty) {
              return 'Ingresa la cantidad física.';
            }
            if (_parsePhysicalQuantity(value) == null) {
              return 'Cantidad inválida (>= 0, máx. 4 decimales).';
            }
            return null;
          },
        ),
        const SizedBox(height: 16),
        TextFormField(
          controller: _refUnitCostController,
          decoration: const InputDecoration(
            labelText: 'Valor unitario ref. (Bs) *',
            hintText: 'Ej. 80,00 o 0',
            prefixText: 'Bs ',
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          validator: (value) {
            if ((value?.trim() ?? '').isEmpty) {
              return 'Ingresa el valor unitario de referencia.';
            }
            if (_parseReferenceUnitCost(value) == null) {
              return 'Valor inválido (>= 0, máx. 4 decimales).';
            }
            return null;
          },
        ),
        if (previewCents != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colorScheme.outlineVariant),
            ),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Text(
                  'Valoración física estimada',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  'Bs ${ScaledDecimal.format(previewCents, scale: ScaledDecimal.centsScale)}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colorScheme.primary,
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        FieldDateChips(
          controller: _dateController,
          label: 'Fecha de conteo *',
          enabled: !_isSaving,
          validator: _validateIsoDate,
        ),
        const SizedBox(height: 16),
        TextFormField(
          controller: _notesController,
          decoration: const InputDecoration(
            labelText: 'Observaciones (opcional)',
            hintText: 'Ej. Envases abiertos en depósito',
          ),
          maxLines: 2,
        ),
      ],
    );
  }
}
